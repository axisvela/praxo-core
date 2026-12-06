function candidate_tests()
guarded_calls = 0;
function response = guarded(request)
    guarded_calls = guarded_calls + 1;
    response = struct('content', 'done');
end

expect_throw(@() praxo.candidate_run(praxo.candidate_options(@guarded), 'go'), ...
    'AGENT_POLICY_REQUIRED', 'run.validate');
assert(guarded_calls == 0, 'missing policy must reject before model');

options = praxo.candidate_options(@guarded, 'allowNoPolicy', true);
expect_throw(@() praxo.candidate_run(options, 'go'), ...
    'AGENT_TOOL_SCOPE_REQUIRED', 'run.validate');
assert(guarded_calls == 0, 'omitted scope must reject before model');

options = praxo.candidate_options(@guarded, 'allowAllTools', true);
expect_throw(@() praxo.candidate_run(options, 'go'), ...
    'AGENT_POLICY_REQUIRED', 'run.validate');
assert(guarded_calls == 0, 'all-tools opt-out must not bypass policy');

options = praxo.candidate_options(@guarded, 'allowNoPolicy', true, ...
    'allowAllTools', true, 'requireToolScope', true);
expect_throw(@() praxo.candidate_run(options, 'go'), ...
    'AGENT_TOOL_SCOPE_REQUIRED', 'run.validate');

options = praxo.candidate_options(@guarded, 'allowNoPolicy', true, ...
    'requirePolicy', true, 'scope', {});
expect_throw(@() praxo.candidate_run(options, 'go'), ...
    'AGENT_POLICY_REQUIRED', 'run.validate');

invoked = 0;
function value = count_echo(~)
    invoked = invoked + 1;
    value = praxo.json_make_bool(true);
end
echo = echo_tool(@count_echo);

options = praxo.candidate_options(@guarded, 'allowNoPolicy', true, 'scope', {});
result = praxo.candidate_run(options, 'go');
assert(isempty(result.errorCode) && strcmp(result.output, 'done'));

[model, read_tools] = tool_model('echo', 'done');
options = praxo.candidate_options(model, 'allowNoPolicy', true, 'scope', {}, ...
    'tools', {echo});
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_TOOL_NOT_ALLOWED'));
assert(strcmp(result.failure.operation, 'tool.authorize'));
assert(invoked == 0, 'empty scope must permit zero tools');
assert(isempty(read_tools()), 'empty scope must advertise no tools');

options = praxo.candidate_options(@guarded, 'allowNoPolicy', true, 'scope', {}, ...
    'requireToolScope', true, 'tools', {echo});
result = praxo.candidate_run(options, 'go');
assert(isempty(result.errorCode) && strcmp(result.output, 'done'));

invoked = 0;
[model, read_tools] = tool_model('later', 'done');
options = praxo.candidate_options(model, 'policy', @allow_policy, ...
    'allowAllTools', true, 'tools', {echo});
later = struct('name', 'later', 'description', 'Later', 'invoke', @count_echo);
options.tools = {echo, later};
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_TOOL_NOT_ALLOWED'));
assert(invoked == 0, 'assembly snapshot must exclude later registration');
names = cellfun(@(spec) spec.name, read_tools(), 'UniformOutput', false);
assert(numel(names) == 1 && strcmp(names{1}, 'echo'));

invoked = 0;
[model, read_tools] = tool_model('later', 'done');
options = praxo.candidate_options(model, 'policy', @allow_policy, ...
    'allowAllTools', true, 'tools', {echo, later});
result = praxo.candidate_run(options, 'go');
assert(isempty(result.errorCode) && strcmp(result.output, 'done'));
assert(invoked == 1, 'new assembly must see registration');

invoked = 0;
[model, ~] = tool_model('later', 'done');
options = praxo.candidate_options(model, 'policy', @allow_policy, 'tools', {echo});
options = praxo.candidate_all_registered_tools(options);
options.tools = {echo, later};
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_TOOL_NOT_ALLOWED'));
assert(invoked == 0);

invoked = 0;
[model, read_tools] = tool_model('later', 'done');
options = praxo.candidate_options(model, 'policy', @allow_policy, ...
    'allowAllTools', true, 'tools', {});
options.tools = {later};
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_TOOL_NOT_ALLOWED'));
assert(invoked == 0, 'empty assembly snapshot must not expand at run');
assert(isempty(read_tools()), 'empty snapshot must advertise no tools');

base_options = praxo.candidate_options(@guarded, 'policy', @allow_policy, 'scope', {});
runner = praxo.candidate_runner(base_options);
result = runner('go');
assert(isempty(result.errorCode) && strcmp(result.output, 'done'));
result = runner('again');
assert(isempty(result.errorCode) && strcmp(result.output, 'done'));
missing_options = base_options;
missing_options.policy = [];
broken_runner = praxo.candidate_runner(missing_options);
expect_throw(@() broken_runner('go'), 'AGENT_POLICY_REQUIRED', 'run.validate');
toggle = true;
function value = provide()
    if toggle
        value = base_options;
    else
        value = missing_options;
    end
end
provider_runner = praxo.candidate_runner(@provide);
result = provider_runner('go');
assert(isempty(result.errorCode));
toggle = false;
expect_throw(@() provider_runner('go'), 'AGENT_POLICY_REQUIRED', 'run.validate');

frozen = struct();
function decision = mutate_policy(~)
    frozen.options.policy = [];
    frozen.options.scope = {};
    frozen.options.model = @(request) error('test:replace', 'replaced');
    decision = struct('allowed', true, 'reason', 'ok');
end
invoked = 0;
[model, ~] = tool_model('echo', 'done');
frozen.options = praxo.candidate_options(model, 'policy', @mutate_policy, ...
    'scope', {'echo'}, 'tools', {echo});
result = praxo.candidate_run(frozen.options, 'go');
assert(isempty(result.errorCode) && strcmp(result.output, 'done'));
assert(invoked == 1, 'frozen configuration must survive source mutation');
expect_throw(@() praxo.candidate_run(frozen.options, 'go'), ...
    'AGENT_POLICY_REQUIRED', 'run.validate');

invoked = 0;
options = praxo.candidate_options(model, 'policy', @deny_policy, ...
    'allowAllTools', true, 'tools', {echo});
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_POLICY_DENIED'));
assert(strcmp(result.failure.category, 'governance'));
assert(strcmp(result.failure.operation, 'policy.authorize'));
assert(invoked == 0, 'policy denial must block all-tools mode');

options = praxo.candidate_options(@guarded, 'allowNoPolicy', true, ...
    'allowAllTools', true, 'requireToolScope', true);
expect_throw(@() praxo.candidate_run(options, 'go'), ...
    'AGENT_TOOL_SCOPE_REQUIRED', 'run.validate');

[model, read_tools] = tool_model('echo', 'done');
options = praxo.candidate_options(model, 'policy', @allow_policy, ...
    'scope', {'echo'}, 'tools', {echo}, 'toolSelection', {'other'});
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_TOOL_NOT_SELECTED'));
assert(invoked == 0, 'selector must block all-tools mode');

options = praxo.candidate_options(@failing_model, 'allowNoPolicy', true, 'scope', {});
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_MODEL_FAILED'));
assert(strcmp(result.failure.category, 'model'));
assert(strcmp(result.failure.operation, 'model.generate'));
assert(strcmp(result.failure.cause.message, 'credential=do-not-export'));

options = praxo.candidate_options(@guarded, 'policy', @failing_model, 'scope', {});
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_POLICY_FAILED'));
assert(strcmp(result.failure.operation, 'policy.authorize'));
assert(strcmp(result.failure.cause.message, 'credential=do-not-export'));

[model, ~] = tool_model('echo', 'done');
broken = echo_tool(@failing_model);
options = praxo.candidate_options(model, 'policy', @allow_policy, ...
    'scope', {'echo'}, 'tools', {broken});
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'TOOL_INVOCATION_FAILED'));
assert(strcmp(result.failure.operation, 'tool.invoke'));
assert(strcmp(result.failure.cause.message, 'credential=do-not-export'));

[model, ~] = tool_model('echo', 'done');
bad_result = echo_tool(@(arguments) 42);
options = praxo.candidate_options(model, 'policy', @allow_policy, ...
    'scope', {'echo'}, 'tools', {bad_result});
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'TOOL_RESULT'));
assert(strcmp(result.failure.operation, 'tool.result'));

function response = stream_delivers(~, callback)
    callback('delta');
    response = struct('content', 'streamed');
end
options = praxo.candidate_options(@guarded, 'allowNoPolicy', true, 'scope', {}, ...
    'onDelta', @failing_model, 'streamingModel', @stream_delivers);
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'STREAM_DELIVERY_FAILED'));
assert(strcmp(result.failure.operation, 'stream.deliver'));
assert(strcmp(result.failure.cause.message, 'credential=do-not-export'));

options = praxo.candidate_options(@guarded, 'allowNoPolicy', true, 'scope', {}, ...
    'onDelta', @(delta) []);
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'MODEL_OPERATION_UNSUPPORTED'));
assert(strcmp(result.failure.operation, 'model.stream'));

options = praxo.candidate_options(@trusted_model, 'allowNoPolicy', true, 'scope', {});
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_CANCELLED'));
assert(strcmp(result.failure.operation, 'model.generate'));
assert(strcmp(result.failure.category, 'lifecycle'));

options = praxo.candidate_options(@spoof_model, 'allowNoPolicy', true, 'scope', {});
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_MODEL_FAILED'));
assert(strcmp(result.failure.operation, 'model.generate'));

options = praxo.candidate_options(@failing_model, 'allowNoPolicy', true, 'scope', {});
first = praxo.candidate_run(options, 'go');
options = praxo.candidate_options(@failing_model_two, 'allowNoPolicy', true, 'scope', {});
second = praxo.candidate_run(options, 'go');
p1 = praxo.candidate_project(first.failure);
p2 = praxo.candidate_project(second.failure);
assert(isequal(p1, p2));
assert(isequal(sort(fieldnames(p1)), sort({'code'; 'category'; 'operation'})));

events = {};
function record_event(event)
    events{end + 1} = event;
end
options = praxo.candidate_options(@failing_model, 'allowNoPolicy', true, ...
    'scope', {}, 'onEvent', @record_event);
result = praxo.candidate_run(options, 'go');
failed = events{end};
assert(strcmp(failed.type, 'run.failed'));
assert(isequal(failed.data, praxo.candidate_project(result.failure)));
assert(isequal(sort(fieldnames(failed.data)), sort({'code'; 'category'; 'operation'})));

events = {};
function reporting_event(event)
    events{end + 1} = event;
    if strcmp(event.type, 'run.failed')
        error('test:sink', 'secondary credential');
    end
end
options = praxo.candidate_options(@failing_model, 'allowNoPolicy', true, ...
    'scope', {}, 'onEvent', @reporting_event);
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_MODEL_FAILED'));
assert(strcmp(result.failure.cause.message, 'credential=do-not-export'));

events = {};
function completion_event(event)
    events{end + 1} = event;
    if strcmp(event.type, 'run.completed')
        error('test:sink', 'credential=do-not-export');
    end
end
options = praxo.candidate_options(@guarded, 'allowNoPolicy', true, ...
    'scope', {}, 'onEvent', @completion_event);
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'SINK_DELIVERY_FAILED'));
assert(strcmp(result.failure.operation, 'sink.emit'));
types = cellfun(@(event) event.type, events, 'UniformOutput', false);
assert(isequal(types, {'run.started', 'run.completed'}));

[model, ~] = tool_model('echo', 'done');
options = praxo.candidate_options(model, 'allowNoPolicy', true, 'scope', {'echo'}, ...
    'tools', {echo}, 'interruptOn', {'echo'});
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_INTERRUPT_UNHANDLED'));
assert(strcmp(result.failure.operation, 'approval.decide'));

[model, ~] = tool_model('echo', 'done');
options = praxo.candidate_options(model, 'allowNoPolicy', true, 'scope', {'echo'}, ...
    'tools', {echo}, 'interruptOn', {'echo'}, ...
    'onInterruptDecision', @(interrupt) struct('action', 'reject'));
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_APPROVAL_DENIED'));
assert(strcmp(result.failure.operation, 'approval.decide'));

[model, ~] = tool_model('echo', 'done');
options = praxo.candidate_options(model, 'allowNoPolicy', true, 'scope', {'echo'}, ...
    'tools', {echo}, 'interruptOn', {'echo'}, ...
    'onInterruptDecision', @(interrupt) struct('action', 'bogus'));
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_INTERRUPT_DECISION_INVALID'));

options = praxo.candidate_options(@guarded, 'allowNoPolicy', true, 'scope', {}, ...
    'cancellation', @() true);
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_CANCELLED'));
assert(strcmp(result.failure.operation, 'run.execute'));

result = praxo.agent_run('x', @(request) struct('content', 'legacy'), {}, struct());
assert(isempty(result.errorCode) && strcmp(result.output, 'legacy'));

disp('candidate_tests passed');
end

function expect_throw(callable, code, operation)
expected = ['praxo:candidate:' code ':' strrep(operation, '.', '_')];
try
    callable();
catch err
    assert(strcmp(err.identifier, expected), ...
        sprintf('expected %s, got %s', expected, err.identifier));
    return;
end
error('test:noerror', ['expected ' expected]);
end

function tool = echo_tool(invoke)
tool = struct('name', 'echo', 'description', 'Echo', 'invoke', invoke);
end

function [model, read_tools] = tool_model(name, text)
step = 0;
advertised = {};
model = @next;
read_tools = @read;
    function response = next(request)
        step = step + 1;
        advertised = request.tools;
        if step == 1
            call = struct('id', 'c1', 'name', name, ...
                'arguments', praxo.parse_json('{}'));
            response = struct('content', '', 'toolCalls', {{call}});
        else
            response = struct('content', text);
        end
    end
    function value = read()
        value = advertised;
    end
end

function decision = allow_policy(~)
decision = struct('allowed', true, 'reason', 'ok');
end

function decision = deny_policy(~)
decision = struct('allowed', false, 'reason', 'private deny reason');
end

function response = failing_model(~)
error('test:secret', 'credential=do-not-export');
response = [];
end

function response = failing_model_two(~)
error('test:secret', 'a completely different message');
response = [];
end

function response = trusted_model(~)
error('praxo:AGENT_CANCELLED', 'message text is irrelevant');
response = [];
end

function response = spoof_model(~)
error('test:spoof', 'AGENT_CANCELLED');
response = [];
end
