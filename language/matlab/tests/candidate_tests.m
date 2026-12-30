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

guarded_calls = 0;
options = praxo.candidate_options(@guarded, 'policy', @deny_policy, 'scope', {});
runner = praxo.candidate_runner(options);
options.policy = @allow_policy;
options.allowNoPolicy = true;
result = runner('go');
assert(strcmp(result.failure.code, 'AGENT_POLICY_DENIED'));
assert(strcmp(result.failure.operation, 'policy.authorize'));
assert(guarded_calls == 0, 'retained policy must block model');

invoked = 0;
[model, ~] = tool_model('later', 'done');
retained_later = struct('name', 'later', 'description', 'Later', 'invoke', @count_echo);
options = praxo.candidate_options(model, 'policy', @allow_policy, ...
    'scope', {'echo'}, 'tools', {echo, retained_later});
runner = praxo.candidate_runner(options);
options.scope = {'echo', 'later'};
result = runner('go');
assert(strcmp(result.failure.code, 'AGENT_TOOL_NOT_ALLOWED'));
assert(strcmp(result.failure.operation, 'tool.authorize'));
assert(invoked == 0, 'retained scope must not widen');

options = praxo.candidate_options(@guarded, 'policy', @allow_policy, 'scope', {});
runner = praxo.candidate_runner(options);
options.policy = [];
options.scope = praxo.candidate_scope_omitted();
result = runner('go');
assert(isempty(result.errorCode));
expect_throw(@() praxo.candidate_run(options, 'go'), ...
    'AGENT_POLICY_REQUIRED', 'run.validate');
options.policy = @allow_policy;
expect_throw(@() praxo.candidate_run(options, 'go'), ...
    'AGENT_TOOL_SCOPE_REQUIRED', 'run.validate');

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

test_exec01_effective_call_history();
test_exec02_stream_model_middleware();
test_exec03_batch_outcome_observation();
test_exec04_cancellation_commit_ordering();
test_exec04_cancellation_stream_projection();
test_exec05_primary_error_precedence();
test_exec06_completion_delivery_failure();
test_err03_effect_certainty();
test_obs01_metric_labels();
tool_binding_tests();
test_execution_deadline_outcome();
test_execution_correlation();
test_strict_policy();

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

function test_strict_policy()
malformed = {[], 'false', 0, 1, {}, struct(), struct('allowed', 'true'), ...
    struct('allowed', 1), struct('allowed', true, 'reason', 7)};
for index = 1:numel(malformed)
    decision = malformed{index};
    kinds = {'model.generate', 'tool.invoke'};
    for kind_index = 1:numel(kinds)
        kind = kinds{kind_index};
        state = containers.Map();
        state('models') = 0;
        state('tools') = 0;
        state('step') = 0;
        model = @(request) strict_model(state, request);
        tool = struct('name', 'echo', 'description', 'Echo', ...
            'invoke', @(args) strict_invoke(state, args));
        options = praxo.candidate_options(model,
            'policy', @(action) strict_policy(action, kind, decision), ...
            'scope', {'echo'}, 'tools', {tool});
        result = praxo.candidate_run(options, 'go');
        assert(strcmp(result.failure.code, 'AGENT_POLICY_FAILED') && ...
            strcmp(result.failure.operation, 'policy.authorize'));
        assert(state('tools') == 0);
        if strcmp(kind, 'model.generate')
            assert(state('models') == 0);
        else
            assert(state('models') == 1);
        end
    end
end

for edit_index = 1:2
    edits = {'middleware', 'hitl'};
    state = containers.Map();
    state('models') = 0;
    state('tools') = 0;
    state('step') = 0;
    model = @(request) strict_model(state, request);
    tool = struct('name', 'echo', 'description', 'Echo', ...
        'invoke', @(args) strict_invoke(state, args));
    options = praxo.candidate_options(model, ...
        'policy', @(action) strict_edit_policy(action), ...
        'scope', {'echo'}, 'tools', {tool});
    if strcmp(edits{edit_index}, 'middleware')
        options.toolMiddleware = {@(call) strict_edit_call(call)};
    else
        options.interruptOn = {'echo'};
        options.onInterruptDecision = @(interrupt) struct('action', 'edit', ...
            'arguments', praxo.parse_json('{"value":"changed"}'));
    end
    result = praxo.candidate_run(options, 'go');
    assert(strcmp(result.failure.code, 'AGENT_POLICY_FAILED') && ...
        strcmp(result.failure.operation, 'policy.authorize'));
    assert(state('tools') == 0);
end
end

function decision = strict_policy(action, kind, decision_value)
if strcmp(action.kind, kind)
    decision = decision_value;
else
    decision = struct('allowed', true, 'reason', 'ok');
end
end

function decision = strict_edit_policy(action)
decision = struct('allowed', true, 'reason', 'ok');
if isfield(action, 'kind') && strcmp(action.kind, 'tool.invoke')
    [node, found] = praxo.json_field(action.arguments, 'value');
    if found && ischar(node.value) && strcmp(node.value, 'changed')
        decision = struct('allowed', 'false');
    end
end
end

function call = strict_edit_call(call)
call.arguments = praxo.parse_json('{"value":"changed"}');
end

function response = strict_model(state, request)
state('models') = state('models') + 1;
step = state('step') + 1;
state('step') = step;
if step == 1
    call = struct('id', 'c1', 'name', 'echo', ...
        'arguments', praxo.parse_json('{"value":"original"}'));
    response = struct('content', '', 'toolCalls', {{call}});
else
    response = struct('content', 'done');
end
end

function value = strict_invoke(state, arguments)
state('tools') = state('tools') + 1;
value = arguments;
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

function test_exec01_effective_call_history()
modes = {'hitl-edit', 'middleware-replace', 'middleware-in-place', ...
    'middleware-skip', 'hitl-respond'};
for m = 1:numel(modes)
    mode = modes{m};
    proposal = make_proposal();
    original = proposal.toolCalls;
    effective = clone_tool_call(original{1});
    if ~strcmp(mode, 'hitl-respond')
        effective.arguments = praxo.parse_json('{"value":{"text":"edited"}}');
    end
    if ~strcmp(mode, 'hitl-edit') && ~strcmp(mode, 'hitl-respond')
        effective.id = 'replacement-id';
        effective.name = 'replacement';
    end
    requests = {};
    echo_args = [];
    replacement_args = [];
    untouched_args = [];
    model = @model_next;
    decision_fn = [];
    tool_mw = {};
    if strcmp(mode, 'hitl-edit') || strcmp(mode, 'hitl-respond')
        decision_fn = @decide;
    else
        tool_mw = {@replace_call};
    end
    tools = {tool_spec('echo', @invoke_echo), ...
        tool_spec('replacement', @invoke_replacement), ...
        tool_spec('untouched', @invoke_untouched)};
    options = praxo.candidate_options(model, 'allowNoPolicy', true, ...
        'scope', {'echo', 'replacement', 'untouched'}, 'tools', tools, ...
        'interruptOn', {'echo'}, 'onInterruptDecision', decision_fn, ...
        'toolMiddleware', tool_mw);
    result = praxo.candidate_run(options, 'go');
    label = ['exec01 ' mode];
    assert(isempty(result.errorCode), [label ': ' result.errorCode]);
    assert(strcmp(result.output, 'final'), [label ': output']);
    assert(numel(requests) == 2, [label ': requests']);
    msgs = requests{2}.messages;
    assert(numel(msgs) == 4, [label ': history length']);
    assert(strcmp(msgs{1}.role, 'user') && strcmp(msgs{1}.content, 'go'));
    assistant = msgs{2};
    assert(strcmp(assistant.role, 'assistant') && ...
        strcmp(assistant.content, 'tool proposal'), [label ': assistant']);
    assert(numel(assistant.toolCalls) == 2, [label ': assistant calls']);
    assert_call(assistant.toolCalls{1}, effective.id, effective.name, ...
        effective.arguments);
    assert_call(assistant.toolCalls{2}, original{2}.id, original{2}.name, ...
        original{2}.arguments);
    assert(strcmp(msgs{3}.role, 'tool') && strcmp(msgs{3}.toolId, effective.id), ...
        [label ': result id']);
    assert(strcmp(msgs{4}.role, 'tool') && strcmp(msgs{4}.toolId, 'untouched-id'));
    want = '{"text":"edited"}';
    if strcmp(mode, 'middleware-skip') || strcmp(mode, 'hitl-respond')
        want = '"synthetic"';
        assert(isempty(echo_args) && isempty(replacement_args), ...
            [label ': skipped tool executed']);
    elseif strcmp(mode, 'hitl-edit')
        assert_json(echo_args, effective.arguments, [label ': echo args']);
        assert(isempty(replacement_args), [label ': replacement executed']);
    else
        assert_json(replacement_args, effective.arguments, [label ': replacement args']);
        assert(isempty(echo_args), [label ': echo executed']);
    end
    assert(strcmp(msgs{3}.content, want), [label ': tool content']);
    assert_json(untouched_args, original{2}.arguments, [label ': untouched args']);
    assert(strcmp(msgs{4}.content, '"untouched"'));
    assert(strcmp(proposal.toolCalls{1}.id, 'original-id'), [label ': proposal id']);
    assert_json(proposal.toolCalls{1}.arguments, original{1}.arguments, ...
        [label ': proposal args']);
end

    function response = model_next(request)
    requests{end + 1} = request;
    if numel(requests) == 1
        response = struct('content', 'tool proposal', 'toolCalls', {proposal.toolCalls});
    else
        response = struct('content', 'final');
    end
    end

    function decision = decide(interrupt)
    assert_call(interrupt.call, original{1}.id, original{1}.name, ...
        original{1}.arguments);
    if strcmp(mode, 'hitl-respond')
        decision = struct('action', 'respond', 'response', 'synthetic');
    else
        decision = struct('action', 'edit', 'arguments', effective.arguments);
    end
    end

    function call = replace_call(call)
    if strcmp(call.id, 'original-id')
        call = clone_tool_call(effective);
        if strcmp(mode, 'middleware-skip')
            call.skip = true;
            call.result = praxo.json_make_string('synthetic');
        end
    end
    end

    function value = invoke_echo(args)
    echo_args = args;
    value = praxo.json_field(args, 'value');
    end

    function value = invoke_replacement(args)
    replacement_args = args;
    value = praxo.json_field(args, 'value');
    end

    function value = invoke_untouched(args)
    untouched_args = args;
    value = praxo.json_field(args, 'value');
    end
end

function test_exec02_stream_model_middleware()
for pass = 1:2
    streaming_mode = pass == 2;
    order = {};
    base_calls = 0;
    stream_calls = 0;
    on_delta = [];
    streaming = [];
    if streaming_mode
        model = @stream_base_model;
        streaming = @stream_base_model;
        on_delta = @(delta) [];
    else
        model = @plain_model;
    end
    wrappers = {@(next) wrap('A', next), @(next) wrap('B', next)};
    options = praxo.candidate_options(model, 'allowNoPolicy', true, 'scope', {}, ...
        'streamingModel', streaming, 'onDelta', on_delta, ...
        'modelMiddleware', wrappers);
    result = praxo.candidate_run(options, 'go');
    label = ['exec02 pass ' num2str(pass)];
    assert(isempty(result.errorCode), [label ': ' result.errorCode]);
    assert(strcmp(result.output, 'final'), [label ': output']);
    assert(isequal(order, {'A', 'B'}), [label ': order']);
    if streaming_mode
        assert(stream_calls == 1 && base_calls == 0, [label ': streaming base']);
    else
        assert(base_calls == 1 && stream_calls == 0, [label ': plain base']);
    end
end

    function response = plain_model(~)
    base_calls = base_calls + 1;
    response = struct('content', 'final');
    end

    function response = stream_base_model(~, callback)
    stream_calls = stream_calls + 1;
    callback('delta');
    response = struct('content', 'final');
    end

    function handler = wrap(label, next)
    handler = @(request) invoke_wrap(label, next, request);
    end

    function response = invoke_wrap(label, next, request)
    order{end + 1} = label;
    response = next(request);
    end
end

function test_exec03_batch_outcome_observation()
steps = 0;
fail_calls = 0;
ok_calls = 0;
observed = {};
ok_value = [];
model = @outcome_model;
tools = {tool_spec('fail', @invoke_fail), tool_spec('ok', @invoke_ok)};
options = praxo.candidate_options(model, 'allowNoPolicy', true, ...
    'scope', {'fail', 'ok'}, 'tools', tools, 'onToolResult', @observe);
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'TOOL_INVOCATION_FAILED'));
assert(strcmp(result.failure.cause.message, 'tool failed'));
assert(fail_calls == 1 && ok_calls == 1);
assert(numel(observed) == 2);
assert(any(strcmp(observed, 'fail')) && any(strcmp(observed, 'ok')));
assert(praxo.json_equal(ok_value, praxo.json_make_string('ok-result')));

    function response = outcome_model(~)
    steps = steps + 1;
    if steps == 1
        c1 = struct('id', 'one', 'name', 'fail', ...
            'arguments', praxo.parse_json('{}'));
        c2 = struct('id', 'two', 'name', 'ok', ...
            'arguments', praxo.parse_json('{}'));
        response = struct('content', '', 'toolCalls', {{c1, c2}});
    else
        response = struct('content', 'done');
    end
    end

    function value = invoke_fail(~)
    fail_calls = fail_calls + 1;
    error('test:parallel', 'tool failed');
    value = [];
    end

    function value = invoke_ok(~)
    ok_calls = ok_calls + 1;
    value = praxo.json_make_string('ok-result');
    end

    function observe(call, value, failure)
    observed{end + 1} = call.name;
    if strcmp(call.name, 'ok')
        ok_value = value;
        assert(isempty(failure));
    else
        assert(~isempty(failure));
    end
    end
end

function test_exec04_cancellation_commit_ordering()
cancel_flag = false;
events = {};
options = praxo.candidate_options(@final_model, 'allowNoPolicy', true, 'scope', {}, ...
    'cancellation', @cancelled, 'onBeforeComplete', @arm_cancel, ...
    'onEvent', @record_event);
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_CANCELLED'));
assert(strcmp(result.failure.operation, 'run.execute'));
assert(isequal(events, {'run.started', 'run.failed'}));
assert(terminal_count(events) == 1);
cancel_flag = false;
events = {};
options = praxo.candidate_options(@final_model, 'allowNoPolicy', true, 'scope', {}, ...
    'cancellation', @cancelled, 'onEvent', @record_completed);
result = praxo.candidate_run(options, 'go');
assert(isempty(result.errorCode));
assert(isequal(events, {'run.started', 'run.completed'}));
assert(terminal_count(events) == 1);

    function response = final_model(~)
    response = struct('content', 'answer');
    end

    function state = cancelled()
    state = cancel_flag;
    end

    function arm_cancel(~)
    cancel_flag = true;
    end

    function record_event(event)
    events{end + 1} = event.type;
    end

    function record_completed(event)
    events{end + 1} = event.type;
    if strcmp(event.type, 'run.completed')
        cancel_flag = true;
    end
    end
end

function test_exec04_cancellation_stream_projection()
cancel_flag = false;
events = {};
parts = {};
order = {};
options = praxo.candidate_options(@final_model, 'allowNoPolicy', true, 'scope', {}, ...
    'cancellation', @cancelled, 'onBeforeComplete', @arm_cancel, ...
    'onEvent', @record_event, 'onStream', @record_stream);
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_CANCELLED'));
assert(isequal(events, {'run.started', 'run.failed'}));
assert(terminal_count(events) == 1);
assert(isequal(order, {'run.started', 'stream:cancelled', 'run.failed'}));
assert(numel(parts) == 1);
assert(strcmp(parts{1}.kind, 'values'));
assert(parts{1}.step == 0);
assert(strcmp(parts{1}.data.status, 'cancelled'));
assert(strcmp(parts{1}.data.reason, 'AGENT_CANCELLED'));

cancel_flag = false;
events = {};
order = {};
options = praxo.candidate_options(@final_model, 'allowNoPolicy', true, 'scope', {}, ...
    'cancellation', @cancelled, 'onBeforeComplete', @arm_cancel, ...
    'onEvent', @record_event, 'onStream', @failing_stream);
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_CANCELLED'));
assert(strcmp(result.failure.operation, 'run.execute'));
assert(isequal(events, {'run.started', 'run.failed'}));
assert(terminal_count(events) == 1);
assert(isequal(order, {'run.started', 'stream:cancelled', 'run.failed'}));

    function response = final_model(~)
    response = struct('content', 'answer');
    end

    function state = cancelled()
    state = cancel_flag;
    end

    function arm_cancel(~)
    cancel_flag = true;
    end

    function record_event(event)
    events{end + 1} = event.type;
    order{end + 1} = event.type;
    end

    function record_stream(part)
    if strcmp(part.kind, 'values') && isfield(part.data, 'status')
        parts{end + 1} = part;
        order{end + 1} = 'stream:cancelled';
    end
    end

    function failing_stream(part)
    if strcmp(part.kind, 'values') && isfield(part.data, 'status') && ...
            strcmp(part.data.status, 'cancelled')
        order{end + 1} = 'stream:cancelled';
        error('test:stream', 'stream down');
    end
    end
end

function test_exec05_primary_error_precedence()
steps = 0;
events = {};
tools = {tool_spec('tool', @invoke_boom)};
options = praxo.candidate_options(@tool_model_exec05, 'allowNoPolicy', true, ...
    'scope', {'tool'}, 'tools', tools, 'onEvent', @reporting_event_exec05, ...
    'cleanup', @cleanup_failure);
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'TOOL_INVOCATION_FAILED'));
assert(strcmp(result.failure.cause.message, 'primary failure'));
assert(numel(result.secondaryFailures) == 1);
assert(strcmp(result.secondaryFailures{1}.code, 'EXECUTION_CLEANUP_FAILED'));
assert(any(strcmp(events, 'run.failed')));

    function response = tool_model_exec05(~)
    steps = steps + 1;
    if steps == 1
        call = struct('id', 'one', 'name', 'tool', ...
            'arguments', praxo.parse_json('{}'));
        response = struct('content', '', 'toolCalls', {{call}});
    else
        response = struct('content', 'done');
    end
    end

    function value = invoke_boom(~)
    error('test:primary', 'primary failure');
    value = [];
    end

    function reporting_event_exec05(event)
    events{end + 1} = event.type;
    if strcmp(event.type, 'run.failed')
        error('test:sink', 'secondary credential');
    end
    end

    function secondary = cleanup_failure(~, ~)
    error('test:cleanup', 'cleanup failed');
    secondary = [];
    end
end

function test_exec06_completion_delivery_failure()
events = {};
options = praxo.candidate_options(@plain_done, 'allowNoPolicy', true, 'scope', {}, ...
    'onEvent', @fail_completion);
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'SINK_DELIVERY_FAILED'));
assert(strcmp(result.failure.operation, 'sink.emit'));
assert(isequal(events, {'run.started', 'run.completed'}));
assert(~any(strcmp(events, 'run.failed')));

    function response = plain_done(~)
    response = struct('content', 'answer');
    end

    function fail_completion(event)
    events{end + 1} = event.type;
    if strcmp(event.type, 'run.completed')
        error('test:sink', 'credential=do-not-export');
    end
    end
end

function test_err03_effect_certainty()
options = praxo.candidate_options(@unused_model, 'allowNoPolicy', true, 'scope', {}, ...
    'cancellation', @always_cancel);
cancel_result = praxo.candidate_run(options, 'go');
assert(strcmp(cancel_result.failure.code, 'AGENT_CANCELLED'));
assert(strcmp(cancel_result.outcome.effectCertainty, 'unknown'));
assert(~cancel_result.outcome.retryAuthorized);
options = praxo.candidate_options(@deadline_model, 'allowNoPolicy', true, 'scope', {});
deadline_result = praxo.candidate_run(options, 'go');
assert(strcmp(deadline_result.failure.code, 'AGENT_DEADLINE_EXCEEDED'));
assert(strcmp(deadline_result.outcome.effectCertainty, 'unknown'));
assert(~deadline_result.outcome.retryAuthorized);
committed = praxo.candidate_outcome(deadline_result.failure, ...
    struct('effectCertainty', 'committed', 'retryAuthorized', true));
assert(strcmp(committed.effectCertainty, 'committed') && committed.retryAuthorized);
unknown = praxo.candidate_outcome(deadline_result.failure, ...
    struct('effectCertainty', 'unknown', 'retryAuthorized', true));
assert(strcmp(unknown.effectCertainty, 'unknown') && ~unknown.retryAuthorized);
options = praxo.candidate_options(@success_model, 'allowNoPolicy', true, 'scope', {});
ok = praxo.candidate_run(options, 'done');
assert(strcmp(ok.outcome.state, 'completed'));
assert(strcmp(ok.outcome.effectCertainty, 'committed'));
assert(~ok.outcome.retryAuthorized);

    function response = unused_model(~)
    response = struct('content', 'unused');
    end

    function response = deadline_model(~)
    error('praxo:AGENT_DEADLINE_EXCEEDED', 'deadline');
    response = [];
    end

    function state = always_cancel()
    state = true;
    end

    function response = success_model(~)
    response = struct('content', 'answer');
    end
end

function test_obs01_metric_labels()
base = struct('code', 'AGENT_MODEL_FAILED', 'category', 'model', ...
    'operation', 'model.generate', 'cause', struct('message', 'secret'), ...
    'runId', 'run-1', 'message', 'raw text', 'tool', 'echo', ...
    'url', 'https://example', 'arguments', praxo.parse_json('{"value":1}'));
other = base;
other.code = 'TOOL_INVOCATION_FAILED';
other.category = 'tool';
other.operation = 'tool.invoke';
other.runId = 'run-2';
labels1 = praxo.candidate_metric_labels(base);
labels2 = praxo.candidate_metric_labels(other);
assert(isequal(sort(fieldnames(labels1)), sort({'code'; 'category'; 'operation'})));
assert(strcmp(labels1.code, 'AGENT_MODEL_FAILED'));
assert(strcmp(labels1.category, 'model'));
assert(strcmp(labels1.operation, 'model.generate'));
assert(strcmp(labels2.code, 'TOOL_INVOCATION_FAILED'));
same1 = base;
same2 = base;
same2.runId = 'unique-run';
assert(isequal(praxo.candidate_metric_labels(same1), ...
    praxo.candidate_metric_labels(same2)));
assert(~isfield(labels1, 'runId') && ~isfield(labels1, 'message') && ...
    ~isfield(labels1, 'cause'));
end

function tool = tool_spec(name, invoke)
tool = struct('name', name, 'description', name, 'invoke', invoke);
end

function proposal = make_proposal()
call1 = struct('id', 'original-id', 'name', 'echo', ...
    'arguments', praxo.parse_json('{"value":{"text":"original"}}'));
call2 = struct('id', 'untouched-id', 'name', 'untouched', ...
    'arguments', praxo.parse_json('{"value":"untouched"}'));
proposal = struct('content', 'tool proposal', 'toolCalls', {{call1, call2}});
end

function out = clone_tool_call(call)
out = struct('id', call.id, 'name', call.name, 'arguments', call.arguments);
end

function assert_call(call, id, name, args)
assert(strcmp(call.id, id), 'call id');
assert(strcmp(call.name, name), 'call name');
assert(praxo.json_equal(call.arguments, args), 'call arguments');
end

function assert_json(actual, expected, label)
assert(isstruct(actual) && isscalar(actual) && praxo.json_equal(actual, expected), label);
end

function count = terminal_count(events)
count = 0;
for i = 1:numel(events)
    if any(strcmp(events{i}, {'run.completed', 'run.failed'}))
        count = count + 1;
    end
end
end

function test_execution_deadline_outcome()
store = containers.Map();
store('items') = {};
options = praxo.candidate_options(@deadline_ok_model, 'allowNoPolicy', true, 'scope', {}, ...
    'deadlineMs', 1000, 'outcomeLedger', @(record) ledger_record(store, record));
result = praxo.candidate_run(options, 'go');
assert(isempty(result.errorCode));
items = store('items');
assert(numel(items) == 1 && strcmp(items{1}.state, 'succeeded') && ...
    strcmp(items{1}.reason, 'OK'));
assert(~praxo.candidate_execution_helpers('deadline_active'));
store = containers.Map();
store('items') = {};
options = praxo.candidate_options(@slow_model, 'allowNoPolicy', true, 'scope', {}, ...
    'deadlineMs', 1, 'outcomeLedger', @(record) ledger_record(store, record));
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_DEADLINE_EXCEEDED'));
assert(strcmp(result.failure.operation, 'run.execute'));
assert(~praxo.candidate_execution_helpers('deadline_active'));
items = store('items');
assert(numel(items) == 1 && strcmp(items{1}.state, 'failed') && ...
    strcmp(items{1}.reason, 'AGENT_DEADLINE_EXCEEDED'));
store = containers.Map();
store('items') = {};
options = praxo.candidate_options(@deadline_ok_model, 'allowNoPolicy', true, 'scope', {}, ...
    'cancellation', @() true, 'outcomeLedger', @(record) ledger_record(store, record));
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_CANCELLED'));
items = store('items');
assert(numel(items) == 1 && strcmp(items{1}.state, 'cancelled') && ...
    strcmp(items{1}.reason, 'AGENT_CANCELLED'));
options = praxo.candidate_options(@failing_model, 'allowNoPolicy', true, 'scope', {}, ...
    'cleanup', @(result, failure) error('test:cleanup', 'cleanup failed'), ...
    'outcomeLedger', @(record) error('test:ledger', 'ledger failed'));
result = praxo.candidate_run(options, 'go');
assert(strcmp(result.failure.code, 'AGENT_MODEL_FAILED'));
secondary = praxo.candidate_execution_helpers('secondary_errors', result.failure);
assert(numel(secondary) >= 2);
rejected = false;
try
    praxo.candidate_execution_helpers('outcome_record', '', 's', 'failed', 'X');
catch
    rejected = true;
end
assert(rejected);
rejected = false;
try
    praxo.candidate_execution_helpers('validate_outcome_record', struct( ...
        'runId', 'r', 'sessionId', 's', 'state', 'failed', 'reason', 'X', ...
        'effectCertainty', 'unknown', 'retryAuthorized', true));
catch
    rejected = true;
end
assert(rejected);
end

function ledger_record(store, record)
items = store('items');
items{end + 1} = record;
store('items') = items;
end

function response = slow_model(~)
start = tic;
while toc(start) < 0.05
end
response = struct('content', 'late');
end

function response = deadline_ok_model(~)
response = struct('content', 'done');
end

function test_execution_correlation()
global PRAXO_MATLAB_CANDIDATE_CORRELATION
assert(isempty(praxo.current_correlation()));
PRAXO_MATLAB_CANDIDATE_CORRELATION = struct('step', 0, 'parent_seen', [], ...
    'parent_after', [], 'child_seen', [], 'child_result_id', '', ...
    'error_seen', [], 'policy_seen', {{}}, 'tool_seen', {{}});
echo = struct('name', 'echo', 'description', 'Echo', ...
    'invoke', @candidate_corr_tool);
options = praxo.candidate_options(@candidate_corr_model, ...
    'policy', @candidate_corr_policy, 'scope', {'echo'}, ...
    'tools', {echo}, 'sessionId', 'parent-session');
runner = praxo.candidate_runner(options);
result = runner('go');
assert(isempty(praxo.current_correlation()));
S = PRAXO_MATLAB_CANDIDATE_CORRELATION;
assert(isstruct(S.parent_seen));
assert(strcmp(S.parent_seen.runId, result.runId));
assert(strcmp(S.parent_seen.rootRunId, result.runId));
assert(isempty(S.parent_seen.parentRunId));
assert(strcmp(S.parent_seen.sessionId, 'parent-session'));
assert(isequal(S.parent_after, S.parent_seen));
assert(~isempty(S.policy_seen));
for i = 1:numel(S.policy_seen)
    assert(isequal(S.policy_seen{i}, S.parent_seen));
end
assert(numel(S.tool_seen) == 1 && isequal(S.tool_seen{1}, S.parent_seen));
assert(isstruct(S.child_seen));
assert(~isempty(S.child_result_id));
assert(~strcmp(S.child_seen.runId, S.parent_seen.runId));
assert(strcmp(S.child_seen.runId, S.child_result_id));
assert(strcmp(S.child_seen.rootRunId, S.parent_seen.runId));
assert(strcmp(S.child_seen.parentRunId, S.parent_seen.runId));
assert(strcmp(S.child_seen.sessionId, 'child-session'));

err_options = praxo.candidate_options(@candidate_corr_error_model, ...
    'allowNoPolicy', true, 'scope', {}, 'sessionId', 'error-session');
result = praxo.candidate_run(err_options, 'go');
assert(strcmp(result.failure.code, 'AGENT_MODEL_FAILED'));
assert(strcmp(result.failure.operation, 'model.generate'));
S = PRAXO_MATLAB_CANDIDATE_CORRELATION;
assert(isstruct(S.error_seen));
assert(strcmp(S.error_seen.sessionId, 'error-session'));
assert(isempty(praxo.current_correlation()));
end

function response = candidate_corr_model(request)
global PRAXO_MATLAB_CANDIDATE_CORRELATION
PRAXO_MATLAB_CANDIDATE_CORRELATION.parent_seen = praxo.current_correlation();
PRAXO_MATLAB_CANDIDATE_CORRELATION.step = ...
    PRAXO_MATLAB_CANDIDATE_CORRELATION.step + 1;
if PRAXO_MATLAB_CANDIDATE_CORRELATION.step == 1
    child_options = praxo.candidate_options(@candidate_corr_child_model, ...
        'policy', @(action) true, 'scope', {}, 'sessionId', 'child-session');
    child_result = praxo.candidate_run(child_options, 'child');
    assert(isempty(child_result.errorCode) && strcmp(child_result.output, 'child'));
    PRAXO_MATLAB_CANDIDATE_CORRELATION.child_result_id = child_result.runId;
    PRAXO_MATLAB_CANDIDATE_CORRELATION.parent_after = praxo.current_correlation();
    call = struct('id', 'c1', 'name', 'echo', ...
        'arguments', praxo.parse_json('{}'));
    response = struct('content', '', 'toolCalls', {{call}});
else
    response = struct('content', 'done');
end
end

function response = candidate_corr_child_model(request)
global PRAXO_MATLAB_CANDIDATE_CORRELATION
PRAXO_MATLAB_CANDIDATE_CORRELATION.child_seen = praxo.current_correlation();
response = struct('content', 'child');
end

function decision = candidate_corr_policy(action)
global PRAXO_MATLAB_CANDIDATE_CORRELATION
PRAXO_MATLAB_CANDIDATE_CORRELATION.policy_seen{end + 1} = ...
    praxo.current_correlation();
decision = struct('allowed', true, 'reason', 'ok');
end

function value = candidate_corr_tool(arguments)
global PRAXO_MATLAB_CANDIDATE_CORRELATION
PRAXO_MATLAB_CANDIDATE_CORRELATION.tool_seen{end + 1} = ...
    praxo.current_correlation();
value = praxo.json_make_string('ok');
end

function response = candidate_corr_error_model(request)
global PRAXO_MATLAB_CANDIDATE_CORRELATION
PRAXO_MATLAB_CANDIDATE_CORRELATION.error_seen = praxo.current_correlation();
error('test:model', 'candidate correlation failure');
end
