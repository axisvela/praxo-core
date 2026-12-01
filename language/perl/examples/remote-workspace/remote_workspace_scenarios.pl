#!/usr/bin/env perl
use strict;
use warnings;
use HTTP::Tiny;
use JSON::PP;
use MIME::Base64 qw(decode_base64 encode_base64);
use Time::HiRes qw(sleep time);

my $JSON = JSON::PP->new->utf8(1);
my @TERMINAL = qw(succeeded failed canceled outcome_unknown);

package RemoteError;

use overload '""' => sub {
    my ($self) = @_;
    return 'remote workspace: ' . $self->{code} . ': ' . $self->{message};
}, fallback => 1;

sub new {
    my ($class, $code, $message) = @_;
    return bless { code => $code, message => $message }, $class;
}

sub code { return $_[0]->{code}; }
sub message { return $_[0]->{message}; }

package Config;

sub new {
    my ($class, $endpoint) = @_;
    return bless {
        endpoint        => $endpoint,
        session_mode    => 'create',
        session_id      => '',
        ttl             => 60,
        cleanup         => 'destroy',
        files           => 'read-write',
        execute         => 1,
        network         => 'deny',
        command_timeout => 30,
        max_output      => 1 << 20,
    }, $class;
}

sub validate {
    my ($self) = @_;
    my $endpoint = $self->{endpoint};
    if ($endpoint =~ /\@/ || $endpoint =~ /[?#]/) {
        die RemoteError->new('INVALID_ARGUMENT', 'endpoint must not embed credentials, query, or fragment');
    }
    $endpoint =~ m{^(https?)://([^/]+)} or die RemoteError->new('INVALID_ARGUMENT', 'endpoint is not a valid URL');
    my ($scheme, $authority) = ($1, $2);
    my $host = $authority;
    $host =~ s/:\d+$//;
    die RemoteError->new('INVALID_ARGUMENT', 'endpoint host is required') if $host eq '';
    if ($scheme eq 'http' && $host ne 'localhost' && $host ne '::1' && $host !~ /^127\./) {
        die RemoteError->new('INVALID_ARGUMENT', 'plain http is limited to loopback');
    }
    die RemoteError->new('INVALID_ARGUMENT', 'unsupported session mode')
        unless $self->{session_mode} eq 'create' || $self->{session_mode} eq 'attach';
    die RemoteError->new('INVALID_ARGUMENT', 'attach mode requires a session id')
        if $self->{session_mode} eq 'attach' && $self->{session_id} eq '';
    die RemoteError->new('INVALID_ARGUMENT', 'unsupported files mode')
        unless $self->{files} eq 'read' || $self->{files} eq 'read-write';
    die RemoteError->new('INVALID_ARGUMENT', 'only network deny is supported')
        unless $self->{network} eq 'deny';
}

package Client;

sub url_escape {
    my ($value) = @_;
    $value =~ s/([^A-Za-z0-9\-._~])/sprintf('%%%02X', ord($1))/ge;
    return $value;
}

sub new {
    my ($class, $base, $token) = @_;
    $base =~ s{/+$}{};
    return bless {
        base  => $base,
        token => $token,
        http  => HTTP::Tiny->new(timeout => 10, max_redirect => 0, verify_SSL => 0),
    }, $class;
}

sub open {
    my ($self, $config, $idempotency_key) = @_;
    $config->validate;
    if ($config->{session_mode} eq 'attach') {
        my $attached = $self->request('POST', '/sessions/' . url_escape($config->{session_id}) . '/attach');
        return $attached->{id};
    }
    my @capabilities = ('files.read');
    push @capabilities, 'files.write' if $config->{files} eq 'read-write';
    push @capabilities, 'commands.execute' if $config->{execute};
    my $created = $self->create_session({
        idempotencyKey => $idempotency_key,
        ttlMs          => int($config->{ttl} * 1000),
        capabilities   => \@capabilities,
    });
    return $created->{id};
}

sub create_session {
    my ($self, $body) = @_;
    my $key = $body->{idempotencyKey} // '';
    die RemoteError->new('INVALID_ARGUMENT', 'idempotency key is required') if $key eq '';
    return $self->request('POST', '/sessions', undef, $body, $key);
}

sub submit_command {
    my ($self, $session_id, $body) = @_;
    my $key = $body->{idempotencyKey} // '';
    die RemoteError->new('INVALID_ARGUMENT', 'idempotency key is required') if $key eq '';
    return $self->request('POST', '/sessions/' . url_escape($session_id) . '/operations', undef, $body, $key);
}

sub get_operation {
    my ($self, $id) = @_;
    return $self->request('GET', '/operations/' . url_escape($id));
}

sub cancel {
    my ($self, $id, $key) = @_;
    return $self->request('POST', '/operations/' . url_escape($id) . '/cancel', undef, undef, $key);
}

sub close_session {
    my ($self, $id, $key) = @_;
    return $self->request('POST', '/sessions/' . url_escape($id) . '/close', undef, undef, $key);
}

sub read_file {
    my ($self, $session_id, $path) = @_;
    my $payload = $self->request(
        'GET',
        '/sessions/' . url_escape($session_id) . '/files',
        { path => $path },
    );
    return (MIME::Base64::decode_base64($payload->{contentBase64} // ''), $payload);
}

sub write_file {
    my ($self, $session_id, $path, $data) = @_;
    return $self->request(
        'PUT',
        '/sessions/' . url_escape($session_id) . '/files',
        { path => $path },
        { contentBase64 => MIME::Base64::encode_base64($data, '') },
    );
}

sub delete_file {
    my ($self, $session_id, $path) = @_;
    return $self->request(
        'DELETE',
        '/sessions/' . url_escape($session_id) . '/files',
        { path => $path },
    );
}

sub list_entries {
    my ($self, $session_id, $path) = @_;
    my $payload = $self->request(
        'GET',
        '/sessions/' . url_escape($session_id) . '/entries',
        { path => $path },
    );
    return $payload->{entries} // [];
}

sub run {
    my ($self, $session_id, $argv) = @_;
    die RemoteError->new('INVALID_ARGUMENT', 'argv is required') unless @$argv;
    my $operation = $self->submit_command($session_id, {
        idempotencyKey => operation_key('run'),
        argv           => $argv,
        timeoutMs      => 30000,
        maxOutputBytes => 1 << 20,
    });
    my $deadline = time + 35;
    while (!grep { $_ eq ($operation->{state} // '') } @TERMINAL) {
        if (time > $deadline) {
            eval { $self->cancel($operation->{id}, operation_key('cancel')) };
            die RemoteError->new('OUTCOME_UNKNOWN', 'command did not finish');
        }
        sleep 0.01;
        $operation = $self->get_operation($operation->{id});
    }
    if (($operation->{state} // '') ne 'succeeded') {
        my $code = $operation->{error}->{code} // 'UNAVAILABLE';
        die RemoteError->new($code, 'operation ended ' . ($operation->{state} // ''));
    }
    return $operation;
}

sub request {
    my ($self, $method, $path, $query, $body, $key) = @_;
    my $url = $self->{base} . '/workspace/v1' . $path;
    if ($query && %$query) {
        my @pairs;
        for my $name (sort keys %$query) {
            push @pairs, url_escape($name) . '=' . url_escape($query->{$name} // '');
        }
        $url .= '?' . join('&', @pairs);
    }
    my %headers = ('Authorization' => 'Bearer ' . $self->{token});
    $headers{'Idempotency-Key'} = $key if defined $key;
    my %arguments = (headers => \%headers);
    if (defined $body) {
        $headers{'Content-Type'} = 'application/json';
        $arguments{content} = $JSON->encode($body);
    }
    my $response = eval { $self->{http}->request($method, $url, \%arguments) };
    die RemoteError->new('UNAVAILABLE', $@ || 'request failed') unless $response;
    my $status = $response->{status};
    die http_error($status, $response->{content} // '') if $status >= 300;
    my $text = $response->{content} // '';
    return {} if $text eq '';
    my $decoded = eval { $JSON->decode($text) };
    die RemoteError->new('UNAVAILABLE', 'invalid response') if $@;
    return $decoded;
}

sub http_error {
    my ($status, $body) = @_;
    my $payload = eval { $JSON->decode($body) };
    if (ref($payload) eq 'HASH' && ref($payload->{error}) eq 'HASH') {
        return RemoteError->new(
            $payload->{error}->{code} // 'UNAVAILABLE',
            $payload->{error}->{message} // '',
        );
    }
    my %codes = (
        400 => 'INVALID_ARGUMENT', 401 => 'UNAUTHENTICATED', 403 => 'PERMISSION_DENIED',
        404 => 'NOT_FOUND', 409 => 'CONFLICT', 422 => 'CAPABILITY_UNSUPPORTED',
        429 => 'RESOURCE_EXHAUSTED', 503 => 'UNAVAILABLE', 504 => 'DEADLINE_EXCEEDED',
    );
    return RemoteError->new($codes{$status} // 'UNAVAILABLE', 'unexpected status ' . $status);
}

sub operation_key {
    my ($prefix) = @_;
    return sprintf('%s-%d-%d-%d', $prefix, $$, int(time * 1_000_000), int(rand(1_000_000)));
}

package main;

sub expect_error {
    my ($code, $action) = @_;
    eval { $action->(); 1 } or do {
        my $error = $@;
        if (ref($error) && $error->isa('RemoteError') && $error->code eq $code) {
            return;
        }
        die $error;
    };
    die "expected error $code";
}

sub run_step {
    my ($scenario_id, $step, $client, $session) = @_;
    my $operation = $step->{op};
    my $expected_error = $step->{errorCode};
    if ($operation eq 'write') {
        my $data = MIME::Base64::decode_base64($step->{contentBase64} // '');
        if ($expected_error) {
            expect_error($expected_error, sub { $client->write_file($session, $step->{path}, $data) });
        } else {
            $client->write_file($session, $step->{path}, $data);
        }
    } elsif ($operation eq 'read') {
        if ($expected_error) {
            expect_error($expected_error, sub { $client->read_file($session, $step->{path}) });
        } else {
            my ($actual) = $client->read_file($session, $step->{path});
            my $expected = MIME::Base64::decode_base64($step->{contentBase64} // '');
            die "file content differs" unless $actual eq $expected;
        }
    } elsif ($operation eq 'list') {
        my @paths = map { $_->{path} } @{ $client->list_entries($session, $step->{path} // '') };
        my @expected = @{ $step->{paths} // [] };
        die "paths differ" unless join("\0", @paths) eq join("\0", @expected);
    } elsif ($operation eq 'delete') {
        $client->delete_file($session, $step->{path});
    } elsif ($operation eq 'run') {
        my $result = $client->run($session, $step->{argv});
        die "state differs" unless ($result->{state} // '') eq ($step->{state} // 'succeeded');
        if (exists $step->{exitCode} && ($result->{exitCode} // -1) != $step->{exitCode}) {
            die "exit code differs";
        }
        if (exists $step->{stdout} && ($result->{stdout} // '') ne $step->{stdout}) {
            die "stdout differs";
        }
    } elsif ($operation eq 'idempotent') {
        my $body = { idempotencyKey => $scenario_id . '-key', argv => $step->{argv} };
        my $first = $client->submit_command($session, $body);
        my $second = $client->submit_command($session, $body);
        die "idempotent operation id changed" unless ($first->{id} // '') eq ($second->{id} // '');
    } else {
        die "unknown scenario operation $operation";
    }
}

my ($base, $token, $scenario_file) = @ARGV;
die "usage: remote_workspace_scenarios.pl <baseUrl> <token> <scenarios.json>\n" unless defined $scenario_file;
open my $handle, '<', $scenario_file or die "cannot read scenarios: $!";
local $/;
my $fixture = $JSON->decode(<$handle>);
close $handle;
my $client = Client->new($base, $token);
my $config = Config->new($base);
$config->validate;
my $session = $client->open($config, 'scenario-session');
my $failures = 0;
eval {
    for my $scenario (@{ $fixture->{scenarios} // [] }) {
        my $id = $scenario->{id} // '';
        my $ok = eval {
            run_step($id, $_, $client, $session) for @{ $scenario->{steps} // [] };
            1;
        };
        if ($ok) {
            print "PASS $id\n";
        } else {
            $failures++;
            my $error = $@;
            my $message = ref($error) ? ($error->message // "$error") : $error;
            $message =~ s/\s+$//;
            print "FAIL $id: $message\n";
        }
    }
};
eval { $client->close_session($session, 'scenario-close') };
exit($failures == 0 ? 0 : 1);
