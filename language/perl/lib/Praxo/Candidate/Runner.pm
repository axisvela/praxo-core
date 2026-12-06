package Praxo::Candidate::Runner;

use strict;
use warnings;
use Scalar::Util qw(blessed);
use Praxo::Agent ();
use Praxo::Models ();
use Praxo::Errors ();
use Praxo::Json ();
use Praxo::Candidate::Options ();
use Praxo::Candidate::Errors ();

my $run_sequence = 0;

sub new {
    my ($class, $options) = @_;
    return bless { options => $options }, $class;
}

sub run {
    my ($self, $session, $prompt) = @_;
    my $effective = Praxo::Candidate::Boundary::call('run.validate', sub {
        return _snapshot($self->{options});
    });
    return _execute($effective, $session, $prompt);
}

sub _snapshot {
    my ($source) = @_;
    Praxo::Errors::praxo_error('AGENT_INVALID_OPTIONS', 'candidate options required')
        unless blessed($source) && $source->isa('Praxo::Candidate::Options');
    Praxo::Errors::praxo_error('AGENT_MODEL_REQUIRED', 'model required')
        unless defined $source->{model};
    for my $flag (qw(allow_no_policy allow_all_tools)) {
        my $value = $source->{$flag};
        Praxo::Errors::praxo_error('AGENT_INVALID_OPTIONS', 'opt-out must be boolean')
            unless defined($value) && !ref($value) && ($value eq '0' || $value eq '1');
    }
    if (!defined($source->{policy})
        && (!$source->{allow_no_policy} || $source->{require_policy})) {
        Praxo::Errors::praxo_error('AGENT_POLICY_REQUIRED', 'policy required');
    }
    my $scope = $source->{allowed_tools};
    if (!defined($scope)
        && (!$source->{allow_all_tools} || $source->{require_tool_scope})) {
        Praxo::Errors::praxo_error('AGENT_TOOL_SCOPE_REQUIRED', 'scope required');
    }
    if ($source->{allow_all_tools} && defined($scope)) {
        Praxo::Errors::praxo_error('AGENT_INVALID_OPTIONS',
            'scope conflicts with all-tools opt-out');
    }
    if (defined $scope) {
        my $valid = ref($scope) eq 'ARRAY'
            && !grep { !defined($_) || ref($_) || $_ eq '' } @$scope;
        Praxo::Errors::praxo_error('AGENT_INVALID_OPTIONS',
            'scope must contain tool names') unless $valid;
    }
    my $registry = $source->{tools};
    my @names;
    if (defined $scope) {
        @names = @{ _copy($scope) };
    } elsif ($registry) {
        @names = sort keys %{ $registry->{tools} // {} };
    }
    my %effective = %$source;
    $effective{system_prompt} = _copy($source->{system_prompt});
    $effective{tool_choice} = _copy($source->{tool_choice});
    $effective{interrupt_on} = _copy($source->{interrupt_on});
    $effective{allowed_tools} = \@names;
    $effective{allow_no_policy} = $source->{allow_no_policy} ? 1 : 0;
    $effective{allow_all_tools} = $source->{allow_all_tools} ? 1 : 0;
    my $context = $source->{context};
    if (blessed($context)
        && $context->isa('Praxo::Runtime::ContextBudget')) {
        $effective{context} = bless {
            maxTokens => $context->{maxTokens},
            keepRecent => $context->{keepRecent},
        }, ref($context);
    }
    if ($registry) {
        my $all = $registry->{tools} // {};
        my %tools;
        for my $name (@names) {
            $tools{$name} = $all->{$name} if exists $all->{$name};
        }
        my %allowed = map { $_ => 1 } @names;
        my @specs = grep { $allowed{ $_->{name} } } @{ $registry->specs };
        $effective{tools} = Praxo::Candidate::RegistrySnapshot->new(\%tools, \@specs);
    } else {
        $effective{tools} = Praxo::Candidate::RegistrySnapshot->new({}, []);
    }
    return bless \%effective, 'Praxo::Candidate::Options';
}

sub _execute {
    my ($options, $session, $prompt) = @_;
    my $max_steps = ($options->{max_steps} // 0) > 0 ? $options->{max_steps} : 8;
    my $run_id = 'run-' . time() . '-' . (++$run_sequence);
    my @messages = @{ $session->{messages} // [] };
    if (length($options->{system_prompt} // '')) {
        unshift @messages, Praxo::Models::message_text(
            Praxo::Models::SYSTEM, $options->{system_prompt},
        );
    }
    push @messages, Praxo::Models::message_text(Praxo::Models::USER, $prompt // '');
    my $usage = Praxo::Models::usage();
    my $step = 0;
    my $result;
    my $completed = 0;
    my $ok = eval {
        _emit($options, 'run.started', $session->{id}, $run_id);
        for $step (1 .. $max_steps) {
            _authorize($options, Praxo::Models::action(
                kind => 'model.generate', session_id => $session->{id},
            ));
            if ($options->{context}) {
                my ($compacted, $context_ok) = $options->{context}->compact(\@messages);
                Praxo::Errors::praxo_error('AGENT_CONTEXT_BUDGET', 'context budget')
                    unless $context_ok;
                @messages = @$compacted;
            }
            my $request = Praxo::Models::request(
                messages => \@messages,
                tools => $options->{tools} ? $options->{tools}->specs() : [],
                tool_choice => $options->{tool_choice},
            );
            my $response = _generate($options, $request);
            $usage = Praxo::Models::usage_plus($usage, $response->{usage} // {});
            my $total = ($usage->{inputTokens} // 0) + ($usage->{outputTokens} // 0);
            Praxo::Errors::praxo_error('AGENT_MAX_TOKENS', 'token budget')
                if ($options->{max_tokens} // 0) > 0 && $total > $options->{max_tokens};
            my $message = $response->{message};
            push @messages, $message;
            my $calls = $message->{toolCalls} // [];
            if (!@$calls) {
                $completed = 1;
                _emit($options, 'run.completed', $session->{id}, $run_id);
                $result = Praxo::Models::run_result(
                    run_id => $run_id,
                    output => $message->{content} // '',
                    steps => $step,
                    usage => $usage,
                );
                last;
            }
            for my $call (@$calls) {
                push @messages, _invoke_tool($options, $call, $run_id, $session->{id});
            }
        }
        Praxo::Errors::praxo_error('AGENT_MAX_STEPS', 'maximum steps') if !$result;
        1;
    };
    if (!$ok) {
        my $error = $@;
        my $classified = Praxo::Candidate::Boundary::classify($error, 'run.execute');
        if (!$completed) {
            eval {
                _emit($options, 'run.failed', $session->{id}, $run_id,
                    $classified->projection);
            };
        }
        die $classified;
    }
    return $result;
}

sub _generate {
    my ($options, $request) = @_;
    my $model = $options->{model};
    if (defined $options->{on_delta}) {
        return Praxo::Candidate::Boundary::call('model.stream', sub {
            Praxo::Errors::praxo_error('MODEL_OPERATION_UNSUPPORTED',
                'streaming unsupported')
                unless $model->can('generate_stream');
            my $handler = $options->{on_delta};
            my $wrapped = sub {
                my ($delta) = @_;
                Praxo::Candidate::Boundary::call('stream.deliver', sub {
                    $handler->($delta);
                });
            };
            return _validate_response($model->generate_stream($request, $wrapped));
        });
    }
    return Praxo::Candidate::Boundary::call('model.generate', sub {
        return _validate_response($model->generate($request));
    });
}

sub _validate_response {
    my ($response) = @_;
    Praxo::Errors::praxo_error('MODEL_RESPONSE', 'invalid model response')
        unless ref($response) eq 'HASH' && ref($response->{message}) eq 'HASH';
    return $response;
}

sub _authorize {
    my ($options, $action) = @_;
    my $policy = $options->{policy};
    return unless $policy;
    Praxo::Candidate::Boundary::call('policy.authorize', sub {
        my $decision = $policy->($action);
        Praxo::Errors::praxo_error('AGENT_POLICY_FAILED',
            'policy produced no decision') unless ref($decision) eq 'HASH';
        Praxo::Errors::praxo_error('AGENT_POLICY_DENIED',
            'policy denied the action') unless $decision->{allowed};
        return $decision;
    });
}

sub _invoke_tool {
    my ($options, $call, $run_id, $session_id) = @_;
    my $original_name = $call->{name};
    my $original_arguments = _deep_copy($call->{arguments} // {});
    _authorize_scope($options, $original_name);
    _authorize_tool($options, $original_name, $original_arguments, $session_id);
    my ($skip, $result) = _apply_interrupt($options, $call, $run_id, $session_id);
    if ($skip) {
        return Praxo::Models::message_tool(
            Praxo::Json::stringify($result // ''),
            $call->{id} // '',
        );
    }
    _authorize_scope($options, $call->{name});
    if ($call->{name} ne $original_name
        || !Praxo::Json::equals($call->{arguments} // {}, $original_arguments)) {
        _authorize_tool($options, $call->{name}, $call->{arguments}, $session_id);
    }
    my $tool = Praxo::Candidate::Boundary::call('tool.resolve', sub {
        Praxo::Errors::praxo_error('TOOL_NOT_FOUND', 'tool is not registered')
            unless $options->{tools};
        return $options->{tools}->get($call->{name});
    });
    _emit($options, 'tool.call', $session_id, $run_id, {
        name => $call->{name},
        arguments => _deep_copy($call->{arguments} // {}),
    });
    my $value = Praxo::Candidate::Boundary::call('tool.invoke', sub {
        return $tool->invoke($call->{arguments} // {});
    });
    return Praxo::Candidate::Boundary::call('tool.result', sub {
        return Praxo::Models::message_tool(
            Praxo::Json::stringify($value),
            $call->{id} // '',
        );
    });
}

sub _authorize_scope {
    my ($options, $name) = @_;
    Praxo::Candidate::Boundary::call('tool.authorize', sub {
        Praxo::Errors::praxo_error('AGENT_TOOL_NOT_ALLOWED', 'tool not allowed')
            unless _tool_allowed($options, $name);
    });
}

sub _authorize_tool {
    my ($options, $name, $arguments, $session_id) = @_;
    _authorize($options, Praxo::Models::action(
        kind => 'tool.invoke',
        session_id => $session_id,
        tool_name => $name,
        arguments => $arguments,
    ));
}

sub _apply_interrupt {
    my ($options, $call, $run_id, $session_id) = @_;
    return Praxo::Candidate::Boundary::call('approval.decide', sub {
        return (0, undef) unless _interrupt_on($options, $call->{name});
        my $handler = $options->{on_interrupt_decision};
        my $approval = $options->{on_interrupt};
        Praxo::Errors::praxo_error('AGENT_INTERRUPT_UNHANDLED',
            'agent: approval handler not configured: ' . $call->{name})
            unless $handler || $approval;
        _emit($options, 'tool.interrupt', $session_id, $run_id, {
            name => $call->{name},
            arguments => _deep_copy($call->{arguments} // {}),
        });
        my $interrupt = Praxo::Models::interrupt(
            run_id => $run_id,
            session_id => $session_id,
            call => $call,
        );
        if ($handler) {
            my $decision = Praxo::Candidate::Boundary::call('hook.invoke', sub {
                return $handler->($interrupt);
            });
            Praxo::Errors::praxo_error('AGENT_INTERRUPT_DECISION_INVALID',
                'agent: invalid interrupt decision')
                unless ref($decision) eq 'HASH';
            my $action = $decision->{action} // '';
            if ($action eq Praxo::Models::INTERRUPT_APPROVE()) {
                return (0, undef);
            }
            if ($action eq Praxo::Models::INTERRUPT_EDIT()) {
                Praxo::Errors::praxo_error('AGENT_INTERRUPT_DECISION_INVALID',
                    'agent: edit requires arguments')
                    unless defined $decision->{arguments};
                $call->{arguments} = _deep_copy($decision->{arguments});
                return (0, undef);
            }
            if ($action eq Praxo::Models::INTERRUPT_REJECT()) {
                Praxo::Errors::praxo_error('AGENT_APPROVAL_DENIED',
                    'agent: tool call denied by approval: ' . $call->{name}
                        . ': ' . ($decision->{reason} // ''));
            }
            if ($action eq Praxo::Models::INTERRUPT_RESPOND()) {
                return (1, $decision->{response} // '');
            }
            Praxo::Errors::praxo_error('AGENT_INTERRUPT_DECISION_INVALID',
                'agent: invalid interrupt decision: ' . $action);
        }
        my $approved = Praxo::Candidate::Boundary::call('hook.invoke', sub {
            return $approval->($interrupt);
        });
        Praxo::Errors::praxo_error('AGENT_APPROVAL_DENIED',
            'agent: tool call denied by approval: ' . $call->{name})
            unless $approved;
        return (0, undef);
    });
}

sub _tool_allowed {
    my ($options, $name) = @_;
    my $allowed = $options->{allowed_tools};
    return 0 unless ref($allowed) eq 'ARRAY';
    return scalar grep { defined($_) && $_ eq $name } @$allowed;
}

sub _interrupt_on {
    my ($options, $name) = @_;
    my $on = $options->{interrupt_on};
    return 0 unless defined $on;
    return exists $on->{$name} ? 1 : 0 if ref($on) eq 'HASH';
    return scalar grep { $_ eq $name } @$on if ref($on) eq 'ARRAY';
    return $on eq $name ? 1 : 0 unless ref($on);
    return 0;
}

sub _emit {
    my ($options, $type, $session_id, $run_id, $data) = @_;
    return unless $options->{events};
    Praxo::Candidate::Boundary::call('sink.emit', sub {
        $options->{events}->emit(Praxo::Models::event(
            type => $type,
            session_id => $session_id,
            run_id => $run_id,
            data => $data,
        ));
    });
}

sub _deep_copy {
    my ($value) = @_;
    return undef unless defined $value;
    return Praxo::Json::parse(Praxo::Json::stringify($value));
}

sub _copy {
    my ($value) = @_;
    return undef unless defined $value;
    return '' . $value if !ref($value);
    if (ref($value) eq 'ARRAY') {
        return [ map { _copy($_) } @$value ];
    }
    if (ref($value) eq 'HASH') {
        return { map { $_ => _copy($value->{$_}) } keys %$value };
    }
    return $value;
}

package Praxo::Candidate::RegistrySnapshot;

use strict;
use warnings;
use Praxo::Errors ();

sub new {
    my ($class, $tools, $specs) = @_;
    return bless { tools => $tools, specs => $specs }, $class;
}

sub get {
    my ($self, $name) = @_;
    Praxo::Errors::praxo_error('TOOL_NOT_FOUND', 'tool is not registered')
        unless exists $self->{tools}{$name};
    return $self->{tools}{$name};
}

sub specs { $_[0]->{specs} }

1;
