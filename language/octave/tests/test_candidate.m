function test_candidate()
test_governance();
test_explicit_scope();
test_scope_snapshot();
test_entry_revalidation();
test_gov_regressions();
test_independent_safety();
test_error_classification();
test_streaming();
test_events();
test_trusted_identity();
test_legacy_default();
test_exec01_effective_call_history();
test_exec02_model_middleware_order();
test_exec03_batch_outcome_observation();
test_exec04_cancellation_commit_ordering();
test_exec04_cancellation_stream_projection();
test_exec05_primary_error_precedence();
test_exec06_completion_delivery_failure();
test_err03_effect_certainty();
test_obs01_metric_labels();
test_tool_binding();
test_on_stream();
test_execution_deadline_outcome();
test_execution_correlation();
test_strict_policy();
disp('test_candidate passed');
end

function test_governance()
[model, counter] = scripted({struct('content', 'done')});
options = praxo.agent_options(model);
agent = praxo.candidate_agent(options, praxo.execution_controls());
expect_failure('AGENT_POLICY_REQUIRED', 'run.validate', @() praxo.candidate_run('go', agent));
assert(counter('calls') == 0, 'missing policy cannot call the model');

agent = praxo.candidate_agent(options, praxo.execution_controls('allowWithoutPolicy', true));
expect_failure('AGENT_TOOL_SCOPE_REQUIRED', 'run.validate', @() praxo.candidate_run('go', agent));

agent = praxo.candidate_agent(options, praxo.execution_controls('allowAllRegisteredTools', true));
expect_failure('AGENT_POLICY_REQUIRED', 'run.validate', @() praxo.candidate_run('go', agent));

agent = praxo.candidate_agent(options, praxo.execution_controls( ...
    'allowWithoutPolicy', true, 'allowAllRegisteredTools', true));
result = praxo.candidate_run('go', agent);
assert(strcmp(result.output, 'done'));
assert(counter('calls') == 1);

options = praxo.agent_options(model);
options.requirePolicy = true;
agent = praxo.candidate_agent(options, praxo.execution_controls( ...
    'toolScope', {}, 'allowWithoutPolicy', true));
expect_failure('AGENT_POLICY_REQUIRED', 'run.validate', @() praxo.candidate_run('go', agent));

options.requirePolicy = false;
agent = praxo.candidate_agent(options, praxo.execution_controls('allowWithoutPolicy', true));
agent.scopePresent = false;
expect_failure('AGENT_TOOL_SCOPE_REQUIRED', 'run.validate', @() praxo.candidate_run('go', agent));
end

function test_explicit_scope()
[model, counter, seen] = scripted({struct('content', 'no tools')});
options = praxo.agent_options(model);
options.policy = @(action) true;
options.tools = {praxo.tool('echo', '', @(args) praxo.json_make_string('ok'))};
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {}, 'allowWithoutPolicy', true));
result = praxo.candidate_run('go', agent);
assert(strcmp(result.output, 'no tools'));
assert(isempty(seen('request').tools), 'empty scope advertises zero tools');

call = struct('id', 'c1', 'name', 'echo', 'arguments', praxo.parse_json('{}'));
[model, counter, seen] = scripted({struct('content', '', 'toolCalls', {{call}})});
invoked = containers.Map();
invoked('n') = 0;
options = praxo.agent_options(model);
options.policy = @(action) true;
options.tools = {praxo.tool('echo', '', @(args) counted_tool(invoked))};
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {}, 'allowWithoutPolicy', true));
expect_failure('AGENT_TOOL_NOT_ALLOWED', 'tool.authorize', @() praxo.candidate_run('go', agent));
assert(invoked('n') == 0, 'empty scope cannot invoke tools');

[model, counter] = scripted({struct('content', '', 'toolCalls', {{call}}), ...
    struct('content', 'done')});
invoked = containers.Map();
invoked('n') = 0;
options = praxo.agent_options(model);
options.tools = {praxo.tool('echo', '', @(args) counted_tool(invoked))};
agent = praxo.candidate_agent(options, praxo.execution_controls( ...
    'toolScope', {'echo'}, 'allowWithoutPolicy', true));
result = praxo.candidate_run('go', agent);
assert(strcmp(result.output, 'done'));
assert(invoked('n') == 1, 'explicit scope permits the named tool');

options.policy = @(action) struct('allowed', false, 'reason', 'private deny');
agent = praxo.candidate_agent(options, praxo.execution_controls( ...
    'allowAllRegisteredTools', true, 'allowWithoutPolicy', true));
expect_failure('AGENT_POLICY_DENIED', 'policy.authorize', @() praxo.candidate_run('go', agent));

names = {'echo'};
controls = praxo.execution_controls('toolScope', names);
names{1} = 'late';
assert(strcmp(controls.toolScope{1}, 'echo'), 'scope detaches input references');
expect_failure('AGENT_INVALID_OPTIONS', 'run.validate', @() praxo.execution_controls( ...
    'toolScope', {'echo'}, 'allowAllRegisteredTools', true));
expect_failure('AGENT_INVALID_OPTIONS', 'run.validate', @() praxo.execution_controls( ...
    'toolScope', {''}));
end

function test_scope_snapshot()
call = struct('id', 'c1', 'name', 'late', 'arguments', praxo.parse_json('{}'));
[model, counter, seen] = scripted({struct('content', '', 'toolCalls', {{call}})});
echo = praxo.tool('echo', '', @(args) praxo.json_make_string('ok'));
late = praxo.tool('late', '', @(args) praxo.json_make_string('late'));
options = praxo.agent_options(model);
options.policy = @(action) true;
options.tools = {echo};
agent = praxo.candidate_agent(options, praxo.execution_controls('allowAllRegisteredTools', true));
agent.options.tools = {echo, late};
expect_failure('AGENT_TOOL_NOT_ALLOWED', 'tool.authorize', @() praxo.candidate_run('go', agent));
assert(counter('calls') == 1);
assert(numel(seen('request').tools) == 1 && strcmp(seen('request').tools{1}.name, 'echo'));

[model, counter] = scripted({struct('content', '', 'toolCalls', {{call}})});
options = praxo.agent_options(model);
options.policy = @(action) true;
options.tools = {};
agent = praxo.candidate_agent(options, praxo.execution_controls('allowAllRegisteredTools', true));
agent.options.tools = {late};
expect_failure('AGENT_TOOL_NOT_ALLOWED', 'tool.authorize', @() praxo.candidate_run('go', agent));
end

function test_entry_revalidation()
[model, counter] = scripted({struct('content', 'done')});
options = praxo.agent_options(model);
options.policy = @(action) true;
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {}));
agent.options.policy = [];
expect_failure('AGENT_POLICY_REQUIRED', 'run.validate', @() praxo.candidate_run('go', agent));

options = praxo.agent_options(model);
options.policy = @(action) true;
options.systemPrompt = 'original';
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {}, 'allowWithoutPolicy', true));
options.systemPrompt = 'changed';
options.model = @(request) error('test:replacement', 'replacement');
result = praxo.candidate_run('go', agent);
assert(strcmp(result.output, 'done'), 'assembled model is frozen');
assert(strcmp(agent.options.systemPrompt, 'original'), 'assembled configuration is copied');
end

function test_gov_regressions()
call = struct('id', 'c1', 'name', 'late', 'arguments', praxo.parse_json('{}'));
[model, counter] = scripted({struct('content', '', 'toolCalls', {{call}})});
options = praxo.agent_options(model);
options.policy = @(action) true;
options.tools = {praxo.tool('late', '', @(args) praxo.json_make_string('late'))};
fake = struct('options', options, ...
    'controls', praxo.execution_controls('allowWithoutPolicy', true), ...
    'scopePresent', true, 'governedTools', {{'late'}});
expect_failure('AGENT_TOOL_SCOPE_REQUIRED', 'run.validate', @() praxo.candidate_run('go', fake));
assert(counter('calls') == 0, 'direct entry cannot bypass omitted scope');

[model, counter] = scripted({struct('content', 'done')});
options = praxo.agent_options(model);
options.policy = @(action) true;
options.requireToolScope = true;
agent = praxo.candidate_agent(options, praxo.execution_controls( ...
    'allowAllRegisteredTools', true));
expect_failure('AGENT_TOOL_SCOPE_REQUIRED', 'run.validate', @() praxo.candidate_run('go', agent));
assert(counter('calls') == 0, 'all-registered opt-out cannot defeat requireToolScope');

[model, counter] = scripted({struct('content', 'done')});
options = praxo.agent_options(model);
options.policy = @(action) true;
options.requireToolScope = true;
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {}));
result = praxo.candidate_run('go', agent);
assert(strcmp(result.output, 'done'), 'explicit empty scope satisfies requireToolScope');

[model, counter] = scripted({struct('content', 'done')});
options = praxo.agent_options(model);
options.requirePolicy = true;
agent = praxo.candidate_agent(options, praxo.execution_controls( ...
    'toolScope', {}, 'allowWithoutPolicy', true));
expect_failure('AGENT_POLICY_REQUIRED', 'run.validate', @() praxo.candidate_run('go', agent));
assert(counter('calls') == 0, 'policy opt-out cannot defeat requirePolicy');

echo = praxo.tool('echo', '', @(args) praxo.json_make_string('ok'));
late = praxo.tool('late', '', @(args) praxo.json_make_string('late'));
call = struct('id', 'c1', 'name', 'late', 'arguments', praxo.parse_json('{}'));
[model, counter, seen] = scripted({struct('content', '', 'toolCalls', {{call}})});
options = praxo.agent_options(model);
options.policy = @(action) true;
options.tools = {echo, late};
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {'echo'}));
agent.controls.toolScope = {'echo', 'late'};
expect_failure('AGENT_TOOL_NOT_ALLOWED', 'tool.authorize', @() praxo.candidate_run('go', agent));
assert(counter('calls') == 1);
assert(numel(seen('request').tools) == 1 && ...
    strcmp(seen('request').tools{1}.name, 'echo'), ...
    'retained scope snapshot cannot widen');

[model, counter, seen] = scripted({struct('content', '', 'toolCalls', {{call}})});
options = praxo.agent_options(model);
options.policy = @(action) true;
options.tools = {echo, late};
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {'echo'}));
agent.governedTools = {'echo', 'late'};
expect_failure('AGENT_TOOL_NOT_ALLOWED', 'tool.authorize', @() praxo.candidate_run('go', agent));
assert(counter('calls') == 1);
assert(numel(seen('request').tools) == 1 && ...
    strcmp(seen('request').tools{1}.name, 'echo'), ...
    'forged snapshot cannot widen an explicit scope');
end

function test_independent_safety()
call = struct('id', 'c1', 'name', 'echo', 'arguments', praxo.parse_json('{}'));
[model, counter] = scripted({struct('content', '', 'toolCalls', {{call}})});
options = praxo.agent_options(model);
options.tools = {praxo.tool('echo', '', @(args) praxo.json_make_string('ok'))};
options.interruptOn = {'echo'};
agent = praxo.candidate_agent(options, praxo.execution_controls( ...
    'allowWithoutPolicy', true, 'allowAllRegisteredTools', true));
expect_failure('AGENT_INTERRUPT_UNHANDLED', 'approval.decide', @() praxo.candidate_run('go', agent));

options.interruptOn = {};
options.cancellation = @() true;
agent = praxo.candidate_agent(options, praxo.execution_controls( ...
    'allowWithoutPolicy', true, 'allowAllRegisteredTools', true));
expect_failure('AGENT_CANCELLED', 'run.execute', @() praxo.candidate_run('go', agent));

two = {struct('id', 'c1', 'name', 'echo', 'arguments', praxo.parse_json('{}')), ...
    struct('id', 'c2', 'name', 'echo', 'arguments', praxo.parse_json('{}'))};
[model, counter] = scripted({struct('content', '', 'toolCalls', {two})});
invoked = containers.Map();
invoked('n') = 0;
options = praxo.agent_options(model);
options.tools = {praxo.tool('echo', '', @(args) counted_tool(invoked))};
options.callLimit = praxo.call_limit(0, 1);
agent = praxo.candidate_agent(options, praxo.execution_controls( ...
    'allowWithoutPolicy', true, 'allowAllRegisteredTools', true));
expect_failure('AGENT_TOOL_CALL_LIMIT', 'tool.invoke', @() praxo.candidate_run('go', agent));
assert(invoked('n') == 1, 'opt-outs preserve the tool-call limit');
end

function test_error_classification()
secret = 'credential=do-not-export';
model = failing_model('native:secret', secret);
options = praxo.agent_options(model);
options.policy = @(action) true;
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {}, 'allowWithoutPolicy', true));
err = expect_failure('AGENT_MODEL_FAILED', 'model.generate', @() praxo.candidate_run('go', agent));
item = praxo.candidate_failure('info', err);
assert(strcmp(item.cause.identifier, 'native:secret'), 'model native cause retained');
projection = praxo.candidate_failure('project', err);
assert(isequal(sort(fieldnames(projection)), sort({'code'; 'category'; 'operation'})));
assert(strcmp(projection.code, 'AGENT_MODEL_FAILED'));
assert(strcmp(projection.category, 'model'));
assert(strcmp(projection.operation, 'model.generate'));
assert(isempty(strfind(projection.code, 'credential')));

[model, counter] = scripted({struct('content', 'done')});
options = praxo.agent_options(model);
options.policy = @(action) error('native:policy', secret);
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {}, 'allowWithoutPolicy', true));
err = expect_failure('AGENT_POLICY_FAILED', 'policy.authorize', @() praxo.candidate_run('go', agent));
item = praxo.candidate_failure('info', err);
assert(strcmp(item.cause.identifier, 'native:policy'), 'policy native cause retained');

call = struct('id', 'c1', 'name', 'echo', 'arguments', praxo.parse_json('{}'));
[model, counter] = scripted({struct('content', '', 'toolCalls', {{call}})});
options = praxo.agent_options(model);
options.tools = {praxo.tool('echo', '', @(args) error('native:tool', secret))};
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {'echo'}, 'allowWithoutPolicy', true));
err = expect_failure('TOOL_INVOCATION_FAILED', 'tool.invoke', @() praxo.candidate_run('go', agent));
item = praxo.candidate_failure('info', err);
assert(strcmp(item.cause.identifier, 'native:tool'), 'tool native cause retained');

[model, counter] = scripted({struct('content', '', 'toolCalls', {{call}})});
options = praxo.agent_options(model);
options.tools = {praxo.tool('echo', '', @(args) struct('kind', 'object', 'value', 42))};
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {'echo'}, 'allowWithoutPolicy', true));
err = expect_failure('TOOL_RESULT', 'tool.result', @() praxo.candidate_run('go', agent));
item = praxo.candidate_failure('info', err);
assert(strcmp(item.cause.identifier, 'praxo:json'), 'result serialization cause retained');

[model, counter] = scripted({struct('content', 'done')});
options = praxo.agent_options(model);
options.events = @(event) error('native:sink', secret);
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {}, 'allowWithoutPolicy', true));
err = expect_failure('SINK_DELIVERY_FAILED', 'sink.emit', @() praxo.candidate_run('go', agent));
item = praxo.candidate_failure('info', err);
assert(strcmp(item.cause.identifier, 'native:sink'), 'sink native cause retained');
end

function test_streaming()
[model, counter] = scripted({struct('content', 'done')});
options = praxo.agent_options(model);
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {}, 'allowWithoutPolicy', true));
expect_failure('MODEL_OPERATION_UNSUPPORTED', 'model.stream', ...
    @() praxo.candidate_run('go', agent, @(delta) []));

options.streamModel = @(request, emit) stream_once(emit, 'delta', 'done');
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {}, 'allowWithoutPolicy', true));
err = expect_failure('STREAM_DELIVERY_FAILED', 'stream.deliver', ...
    @() praxo.candidate_run('go', agent, @(delta) error('native:delta', 'credential=delta')));
item = praxo.candidate_failure('info', err);
assert(strcmp(item.cause.identifier, 'native:delta'), 'delta native cause retained');

options.streamModel = @(request, emit) error('native:provider', 'credential=provider');
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {}, 'allowWithoutPolicy', true));
err = expect_failure('AGENT_MODEL_FAILED', 'model.stream', ...
    @() praxo.candidate_run('go', agent, @(delta) []));
item = praxo.candidate_failure('info', err);
assert(strcmp(item.cause.identifier, 'native:provider'), 'provider stream cause retained');

deltas = containers.Map();
deltas('items') = {};
options.streamModel = @(request, emit) stream_once(emit, 'delta', 'streamed');
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {}, 'allowWithoutPolicy', true));
result = praxo.candidate_run('go', agent, @(delta) collect_delta(delta, deltas));
assert(strcmp(result.output, 'streamed'));
assert(isequal(deltas('items'), {'delta'}));
end

function test_events()
[model, counter] = scripted({struct('content', 'done')});
[sink, log] = recording_sink();
options = praxo.agent_options(model);
options.events = sink;
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {}, 'allowWithoutPolicy', true));
praxo.candidate_run('go', agent);
events = log('events');
assert(numel(events) == 2);
assert(strcmp(events{1}.kind, 'run.started') && strcmp(events{2}.kind, 'run.completed'));

secret = 'credential=do-not-export';
model = failing_model('native:secret', secret);
[sink, log] = recording_sink();
options = praxo.agent_options(model);
options.events = sink;
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {}, 'allowWithoutPolicy', true));
err = expect_failure('AGENT_MODEL_FAILED', 'model.generate', @() praxo.candidate_run('go', agent));
events = log('events');
assert(strcmp(events{end}.kind, 'run.failed'));
projection = events{end}.data;
assert(strcmp(projection.code, 'AGENT_MODEL_FAILED'));
assert(strcmp(projection.category, 'model'));
assert(strcmp(projection.operation, 'model.generate'));

[sink, log] = recording_failing_sink('run.failed', 'native:report', secret);
options = praxo.agent_options(model);
options.events = sink;
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {}, 'allowWithoutPolicy', true));
err = expect_failure('AGENT_MODEL_FAILED', 'model.generate', @() praxo.candidate_run('go', agent));
item = praxo.candidate_failure('info', err);
assert(strcmp(item.cause.identifier, 'native:secret'), 'report failure cannot replace primary');

[model, counter] = scripted({struct('content', 'done')});
[sink, log] = recording_failing_sink('run.completed', 'native:complete', secret);
options = praxo.agent_options(model);
options.events = sink;
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {}, 'allowWithoutPolicy', true));
err = expect_failure('SINK_DELIVERY_FAILED', 'sink.emit', @() praxo.candidate_run('go', agent));
item = praxo.candidate_failure('info', err);
assert(strcmp(item.cause.identifier, 'native:complete'));
events = log('events');
assert(numel(events) == 2);
assert(strcmp(events{1}.kind, 'run.started') && strcmp(events{2}.kind, 'run.completed'));
end

function test_trusted_identity()
legacy = struct('identifier', 'praxo:AGENT_APPROVAL_DENIED', 'message', 'credential=legacy');
try
    praxo.candidate_failure('at', 'model.generate', legacy);
    error('test:candidate', 'expected legacy classification');
catch err
    item = praxo.candidate_failure('info', err);
    assert(strcmp(item.code, 'AGENT_APPROVAL_DENIED'));
    assert(strcmp(item.category, 'governance'));
    assert(strcmp(item.operation, 'approval.decide'));
    assert(strcmp(item.cause.identifier, 'praxo:AGENT_APPROVAL_DENIED'));
end

try
    praxo.candidate_failure('throw', 'TOOL_RESULT', 'tool', 'tool.result', []);
    error('test:candidate', 'expected candidate classification');
catch first
    try
        praxo.candidate_failure('at', 'model.generate', first);
        error('test:candidate', 'expected candidate rethrow');
    catch second
        original = praxo.candidate_failure('info', first);
        wrapped = praxo.candidate_failure('info', second);
        assert(strcmp(original.code, wrapped.code));
        assert(strcmp(wrapped.operation, 'tool.result'));
    end
end

ambiguous = struct('identifier', 'praxo:REMOTE_UNKNOWN', 'message', 'secret');
try
    praxo.candidate_failure('at', 'model.generate', ambiguous);
    error('test:candidate', 'expected fallback classification');
catch err
    item = praxo.candidate_failure('info', err);
    assert(strcmp(item.code, 'AGENT_MODEL_FAILED'));
end

spoof = struct('identifier', 'native:AGENT_CANCELLED', 'message', 'fake timeout');
try
    praxo.candidate_failure('at', 'model.generate', spoof);
    error('test:candidate', 'expected fallback classification');
catch err
    item = praxo.candidate_failure('info', err);
    assert(strcmp(item.code, 'AGENT_MODEL_FAILED'));
end

first = struct('identifier', 'native:text', 'message', 'first message');
second = struct('identifier', 'native:text', 'message', 'completely different text');
try
    praxo.candidate_failure('at', 'tool.invoke', first);
catch err
    one = praxo.candidate_failure('info', err);
end
try
    praxo.candidate_failure('at', 'tool.invoke', second);
catch err
    two = praxo.candidate_failure('info', err);
end
assert(strcmp(one.code, two.code) && strcmp(one.operation, two.operation));
end

function test_legacy_default()
[model, counter] = scripted({struct('content', 'legacy')});
result = praxo.agent_run('go', model, {}, struct());
assert(strcmp(result.output, 'legacy'));
assert(strcmp(praxo.spec_version(), '0.5.0'));
assert(strcmp(praxo.sdk_version(), '0.24.0'));
info = praxo.candidate_version();
assert(strcmp(info.version, '0.24.0'));
assert(strcmp(info.targetSpec, '0.4.0'));
assert(strcmp(info.releasedSpec, '0.4.0'));
end

function test_exec01_effective_call_history()
modes = {'middleware-replace', 'hitl-edit', 'hitl-respond'};
for mode_i = 1:numel(modes)
    mode = modes{mode_i};
    ran = containers.Map();
    ran('echo') = 0;
    ran('replacement') = 0;
    ran('untouched') = 0;
    tools = {praxo.tool('echo', '', @(args) tool_count(ran, 'echo', 'echo-result')), ...
        praxo.tool('replacement', '', @(args) tool_count(ran, 'replacement', 'replacement-result')), ...
        praxo.tool('untouched', '', @(args) tool_count(ran, 'untouched', 'untouched-result'))};
    first = struct('id', 'original-id', 'name', 'echo', ...
        'arguments', praxo.parse_json('{"value":{"text":"original"}}'));
    untouched = struct('id', 'untouched-id', 'name', 'untouched', ...
        'arguments', praxo.parse_json('{"value":"untouched"}'));
    proposal = struct('content', 'tool proposal', 'toolCalls', {{first, untouched}});
    original_args = praxo.encode_json(first.arguments);
    state = containers.Map();
    state('step') = 0;
    state('messages') = {};
    model = @(request) exec01_model(state, proposal, request);
    options = praxo.agent_options(model);
    options.tools = tools;
    options.policy = @(action) true;
    controls = praxo.execution_controls('toolScope', ...
        {'echo', 'replacement', 'untouched'});
    switch mode
        case 'middleware-replace'
            options.middleware = {struct('beforeTool', @(call) replace_tool(call))};
        case 'hitl-edit'
            options.interruptOn = {'echo'};
            options.onInterruptDecision = @(interrupt) struct('action', 'edit', ...
                'arguments', praxo.parse_json('{"value":{"text":"edited"}}'));
        case 'hitl-respond'
            options.interruptOn = {'echo'};
            options.onInterruptDecision = @(interrupt) struct('action', 'respond', ...
                'response', 'synthetic');
    end
    agent = praxo.candidate_agent(options, controls);
    result = praxo.candidate_run('go', agent);
    assert(strcmp(result.output, 'final'));
    assert(ran('untouched') == 1);
    assert(strcmp(proposal.toolCalls{1}.id, 'original-id'), ...
        'original proposal must not be mutated');
    assert(strcmp(praxo.encode_json(proposal.toolCalls{1}.arguments), original_args));
    [calls, results] = history_view(state('messages'));
    assert(numel(calls) == 2);
    effective = calls{1};
    untouched_call = calls{2};
    switch mode
        case 'middleware-replace'
            assert(strcmp(effective.id, 'replacement-id'));
            assert(strcmp(effective.name, 'replacement'));
            assert(strcmp(praxo.encode_json(effective.arguments), ...
                '{"value":{"text":"edited"}}'));
            assert(ran('replacement') == 1 && ran('echo') == 0);
            assert(strcmp(results('replacement-id'), ...
                praxo.encode_json(praxo.json_make_string('replacement-result'))));
        case 'hitl-edit'
            assert(strcmp(effective.id, 'original-id'));
            assert(strcmp(effective.name, 'echo'));
            assert(strcmp(praxo.encode_json(effective.arguments), ...
                '{"value":{"text":"edited"}}'));
            assert(ran('echo') == 1);
            assert(strcmp(results('original-id'), ...
                praxo.encode_json(praxo.json_make_string('echo-result'))));
        case 'hitl-respond'
            assert(strcmp(effective.id, 'original-id'));
            assert(strcmp(effective.name, 'echo'));
            assert(strcmp(praxo.encode_json(effective.arguments), original_args));
            assert(ran('echo') == 0 && ran('replacement') == 0);
            assert(strcmp(results('original-id'), ...
                praxo.encode_json(praxo.json_make_string('synthetic'))));
    end
    assert(strcmp(untouched_call.id, 'untouched-id'));
    assert(strcmp(untouched_call.name, 'untouched'));
    assert(strcmp(results('untouched-id'), ...
        praxo.encode_json(praxo.json_make_string('untouched-result'))));
end
end

function response = exec01_model(state, proposal, request)
step = state('step') + 1;
state('step') = step;
if step == 1
    response = struct('content', proposal.content, 'toolCalls', {proposal.toolCalls});
else
    state('messages') = request.messages;
    response = struct('content', 'final');
end
end

function call = replace_tool(call)
if strcmp(call.id, 'original-id')
    call.id = 'replacement-id';
    call.name = 'replacement';
    call.arguments = praxo.parse_json('{"value":{"text":"edited"}}');
end
end

function value = tool_count(ran, name, result)
ran(name) = ran(name) + 1;
value = praxo.json_make_string(result);
end

function [calls, results] = history_view(messages)
calls = {};
results = containers.Map();
for i = 1:numel(messages)
    item = messages{i};
    if strcmp(item.role, 'assistant') && isfield(item, 'toolCalls') && ...
            numel(item.toolCalls) == 2
        calls = item.toolCalls;
    end
    if strcmp(item.role, 'tool')
        results(item.toolId) = item.content;
    end
end
end

function test_exec02_model_middleware_order()
[names, output] = run_exec02(false);
assert(isequal(names, {'outer', 'inner'}));
assert(strcmp(output, 'plain'));
[names, output] = run_exec02(true);
assert(isequal(names, {'outer', 'inner'}));
assert(strcmp(output, 'streamed'));
end

function [names, output] = run_exec02(stream)
order = containers.Map();
order('names') = {};
deltas = containers.Map();
deltas('items') = {};
if stream
    model = @(request) error('test:model', 'non-stream model must not run');
    options = praxo.agent_options(model);
    options.streamModel = @(request, emit) exec02_stream(emit);
    options.modelMiddleware = {wrap_named(order, 'outer'), wrap_named(order, 'inner')};
    agent = praxo.candidate_agent(options, praxo.execution_controls( ...
        'toolScope', {}, 'allowWithoutPolicy', true));
    result = praxo.candidate_run('go', agent, ...
        @(delta) collect_named(deltas, 'items', delta));
    assert(isequal(deltas('items'), {'delta'}));
else
    options = praxo.agent_options(@(request) struct('content', 'plain'));
    options.modelMiddleware = {wrap_named(order, 'outer'), wrap_named(order, 'inner')};
    agent = praxo.candidate_agent(options, praxo.execution_controls( ...
        'toolScope', {}, 'allowWithoutPolicy', true));
    result = praxo.candidate_run('go', agent);
end
names = order('names');
output = result.output;
end

function factory = wrap_named(order, name)
factory = @(next_call) @(request) record_wrap(order, name, next_call, request);
end

function response = record_wrap(order, name, next_call, request)
items = order('names');
items{end + 1} = name;
order('names') = items;
response = next_call(request);
end

function response = exec02_stream(emit)
emit('delta');
response = struct('content', 'streamed');
end

function collect_named(store, name, value)
items = store(name);
items{end + 1} = value;
store(name) = items;
end

function test_exec03_batch_outcome_observation()
calls_run = containers.Map();
calls_run('fail') = 0;
calls_run('ok') = 0;
tools = {praxo.tool('fail', '', @(args) fail_tool(calls_run)), ...
    praxo.tool('ok', '', @(args) ok_tool(calls_run))};
calls = {struct('id', 'one', 'name', 'fail', 'arguments', praxo.parse_json('{}')), ...
    struct('id', 'two', 'name', 'ok', 'arguments', praxo.parse_json('{}'))};
state = containers.Map();
state('step') = 0;
model = @(request) exec03_model(state, calls);
options = praxo.agent_options(model);
options.tools = tools;
options.policy = @(action) true;
observed = containers.Map();
observed('items') = {};
options.onToolResult = @(call, value, info) record_observation(observed, call, value, info);
agent = praxo.candidate_agent(options, praxo.execution_controls( ...
    'toolScope', {'fail', 'ok'}));
err = expect_failure('TOOL_INVOCATION_FAILED', 'tool.invoke', ...
    @() praxo.candidate_run('go', agent));
item = praxo.candidate_failure('info', err);
assert(strcmp(item.cause.identifier, 'test:primary'));
assert(calls_run('fail') == 1 && calls_run('ok') == 1);
items = observed('items');
assert(numel(items) == 2);
assert(strcmp(items{1}.name, 'fail'));
assert(strcmp(items{1}.code, 'TOOL_INVOCATION_FAILED'));
assert(strcmp(items{2}.name, 'ok'));
assert(isempty(items{2}.code));
assert(strcmp(praxo.encode_json(items{2}.value), ...
    praxo.encode_json(praxo.json_make_string('ok-result'))));
end

function value = fail_tool(calls_run)
calls_run('fail') = calls_run('fail') + 1;
error('test:primary', 'first tool failure');
end

function value = ok_tool(calls_run)
calls_run('ok') = calls_run('ok') + 1;
value = praxo.json_make_string('ok-result');
end

function response = exec03_model(state, calls)
step = state('step') + 1;
state('step') = step;
if step == 1
    response = struct('content', '', 'toolCalls', {calls});
else
    response = struct('content', 'done');
end
end

function record_observation(observed, call, value, info)
items = observed('items');
if isempty(info)
    code = '';
else
    code = info.code;
end
items{end + 1} = struct('name', call.name, 'value', value, 'code', code);
observed('items') = items;
end

function test_exec04_cancellation_commit_ordering()
state = containers.Map();
state('cancelled') = false;
events = containers.Map();
events('types') = {};
options = praxo.agent_options(@(request) struct('content', 'done'));
options.events = @(event) record_event(events, event);
options.cancellation = @() state('cancelled');
options.middleware = {struct('afterRun', @(result, err) set_cancelled(state))};
agent = praxo.candidate_agent(options, praxo.execution_controls( ...
    'toolScope', {}, 'allowWithoutPolicy', true));
expect_failure('AGENT_CANCELLED', 'run.execute', @() praxo.candidate_run('go', agent));
types = events('types');
assert(isequal(types, {'run.started', 'run.failed'}));
assert(terminal_count(types) == 1);

state = containers.Map();
state('cancelled') = false;
events = containers.Map();
events('types') = {};
options = praxo.agent_options(@(request) struct('content', 'done'));
options.events = @(event) record_and_cancel(events, state, event);
options.cancellation = @() state('cancelled');
agent = praxo.candidate_agent(options, praxo.execution_controls( ...
    'toolScope', {}, 'allowWithoutPolicy', true));
result = praxo.candidate_run('go', agent);
assert(strcmp(result.output, 'done'));
types = events('types');
assert(isequal(types, {'run.started', 'run.completed'}));
assert(terminal_count(types) == 1);
end

function set_cancelled(state)
state('cancelled') = true;
end

function record_event(events, event)
items = events('types');
items{end + 1} = event.kind;
events('types') = items;
end

function record_and_cancel(events, state, event)
record_event(events, event);
if strcmp(event.kind, 'run.completed')
    state('cancelled') = true;
end
end

function count = terminal_count(types)
count = sum(strcmp(types, 'run.completed') | strcmp(types, 'run.failed'));
end

function test_exec04_cancellation_stream_projection()
state = containers.Map();
state('cancelled') = false;
events = containers.Map();
events('types') = {};
log = containers.Map();
log('items') = {};
parts = containers.Map('KeyType', 'double', 'ValueType', 'any');
count = containers.Map('KeyType', 'char', 'ValueType', 'double');
count('n') = 0;
options = praxo.agent_options(@(request) struct('content', 'done'));
options.events = @(event) record_ordered_event(log, events, event);
options.cancellation = @() state('cancelled');
options.onStream = @(part) record_projection_stream(log, parts, count, part);
options.middleware = {struct('afterRun', @(result, err) set_cancelled(state))};
agent = praxo.candidate_agent(options, praxo.execution_controls( ...
    'toolScope', {}, 'allowWithoutPolicy', true));
expect_failure('AGENT_CANCELLED', 'run.execute', @() praxo.candidate_run('go', agent));
types = events('types');
assert(isequal(types, {'run.started', 'run.failed'}));
assert(terminal_count(types) == 1);
assert(isequal(log('items'), {'run.started', 'stream:cancelled', 'run.failed'}));
assert(count('n') == 1);
part = parts(1);
assert(strcmp(part.kind, 'values'));
assert(part.step == 0);
assert(strcmp(part.data.status, 'cancelled'));
assert(strcmp(part.data.reason, 'AGENT_CANCELLED'));

state = containers.Map();
state('cancelled') = false;
events = containers.Map();
events('types') = {};
log = containers.Map();
log('items') = {};
options = praxo.agent_options(@(request) struct('content', 'done'));
options.events = @(event) record_ordered_event(log, events, event);
options.cancellation = @() state('cancelled');
options.onStream = @(part) failing_projection_stream(log, part);
options.middleware = {struct('afterRun', @(result, err) set_cancelled(state))};
agent = praxo.candidate_agent(options, praxo.execution_controls( ...
    'toolScope', {}, 'allowWithoutPolicy', true));
err = expect_failure('AGENT_CANCELLED', 'run.execute', ...
    @() praxo.candidate_run('go', agent));
info = praxo.candidate_failure('info', err);
assert(strcmp(info.code, 'AGENT_CANCELLED'));
assert(strcmp(info.operation, 'run.execute'));
types = events('types');
assert(isequal(types, {'run.started', 'run.failed'}));
assert(terminal_count(types) == 1);
assert(isequal(log('items'), {'run.started', 'stream:cancelled', 'run.failed'}));
end

function record_ordered_event(log, events, event)
items = events('types');
items{end + 1} = event.kind;
events('types') = items;
items = log('items');
items{end + 1} = event.kind;
log('items') = items;
end

function record_projection_stream(log, parts, count, part)
if strcmp(part.kind, 'values') && isfield(part.data, 'status') && ...
        strcmp(part.data.status, 'cancelled')
    next = count('n') + 1;
    count('n') = next;
    parts(next) = part;
    items = log('items');
    items{end + 1} = 'stream:cancelled';
    log('items') = items;
end
end

function failing_projection_stream(log, part)
if strcmp(part.kind, 'values') && isfield(part.data, 'status') && ...
        strcmp(part.data.status, 'cancelled')
    items = log('items');
    items{end + 1} = 'stream:cancelled';
    log('items') = items;
    error('test:stream', 'stream down');
end
end

function test_exec05_primary_error_precedence()
tools = {praxo.tool('boom', '', @(args) error('test:primary', 'primary tool failure'))};
calls = {struct('id', 'b1', 'name', 'boom', 'arguments', praxo.parse_json('{}'))};
state = containers.Map();
state('step') = 0;
model = @(request) exec03_model(state, calls);
events = containers.Map();
events('types') = {};
options = praxo.agent_options(model);
options.tools = tools;
options.policy = @(action) true;
options.events = @(event) record_failing_report(events, event);
options.middleware = {struct('afterRun', @(result, err) ...
    error('test:cleanup', 'cleanup failure'))};
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {'boom'}));
err = expect_failure('TOOL_INVOCATION_FAILED', 'tool.invoke', ...
    @() praxo.candidate_run('go', agent));
item = praxo.candidate_failure('info', err);
assert(strcmp(item.cause.identifier, 'test:primary'));
types = events('types');
run_types = types(strncmp(types, 'run.', 4));
assert(isequal(run_types, {'run.started', 'run.failed'}));
end

function record_failing_report(events, event)
record_event(events, event);
if strcmp(event.kind, 'run.failed')
    error('test:report', 'reporting failure');
end
end

function test_exec06_completion_delivery_failure()
probe = containers.Map();
probe('calls') = 0;
probe('sawResult') = false;
probe('sawError') = false;
events = containers.Map();
events('types') = {};
options = praxo.agent_options(@(request) struct('content', 'done'));
options.events = @(event) record_failing_completion(events, event);
options.middleware = {struct('afterRun', @(result, err) probe_after_run(probe, result, err))};
agent = praxo.candidate_agent(options, praxo.execution_controls( ...
    'toolScope', {}, 'allowWithoutPolicy', true));
err = expect_failure('SINK_DELIVERY_FAILED', 'sink.emit', ...
    @() praxo.candidate_run('go', agent));
item = praxo.candidate_failure('info', err);
assert(strcmp(item.cause.identifier, 'test:sink'));
types = events('types');
assert(isequal(types, {'run.started', 'run.completed'}));
assert(terminal_count(types) == 1);
assert(probe('calls') == 1);
assert(probe('sawResult') == true);
assert(probe('sawError') == false);
end

function record_failing_completion(events, event)
record_event(events, event);
if strcmp(event.kind, 'run.completed')
    error('test:sink', 'sink down');
end
end

function probe_after_run(probe, result, err)
probe('calls') = probe('calls') + 1;
probe('sawResult') = ~isempty(result);
probe('sawError') = ~isempty(err);
end

function test_err03_effect_certainty()
assert(isequal(praxo.candidate_effect_certainty(), ...
    {'committed', 'no-effect', 'unknown'}));
assert(isequal(praxo.candidate_execution_states(), ...
    {'completed', 'failed', 'cancelled'}));
unknown = praxo.candidate_outcome('failed', 'AGENT_CANCELLED');
assert(strcmp(unknown.executionState, 'failed'));
assert(strcmp(unknown.reasonCode, 'AGENT_CANCELLED'));
assert(strcmp(unknown.effectCertainty, 'unknown'));
assert(unknown.retryAuthorized == false);
deadline = praxo.candidate_outcome('failed', 'AGENT_DEADLINE_EXCEEDED');
assert(strcmp(deadline.effectCertainty, 'unknown'));
assert(deadline.retryAuthorized == false);
timeout = praxo.candidate_outcome('failed', 'AGENT_MODEL_FAILED');
assert(strcmp(timeout.effectCertainty, 'unknown'));
committed = praxo.candidate_outcome('failed', 'TOOL_RESULT', true);
assert(strcmp(committed.effectCertainty, 'committed'));
assert(committed.retryAuthorized == false);
no_effect = praxo.candidate_outcome('failed', 'TOOL_ARGUMENTS_INVALID', false, true);
assert(strcmp(no_effect.effectCertainty, 'no-effect'));
assert(no_effect.retryAuthorized == false);
retry = praxo.candidate_outcome('failed', 'TOOL_RESULT', true, false, true);
assert(strcmp(retry.effectCertainty, 'committed'));
assert(retry.retryAuthorized == true);
unsafe = praxo.candidate_outcome('failed', 'TOOL_RESULT', false, false, true);
assert(strcmp(unsafe.effectCertainty, 'unknown'));
assert(unsafe.retryAuthorized == false);
expect_failure('AGENT_INVALID_OPTIONS', 'run.validate', ...
    @() praxo.candidate_effects(true, true));
expect_failure('AGENT_INVALID_OPTIONS', 'run.validate', ...
    @() praxo.candidate_execution_outcome('failed', 'X', 'maybe'));
expect_failure('AGENT_INVALID_OPTIONS', 'run.validate', ...
    @() praxo.candidate_execution_outcome('failed', 'X', 'unknown', true));
expect_failure('AGENT_INVALID_OPTIONS', 'run.validate', ...
    @() praxo.candidate_execution_outcome('bogus', 'X', 'unknown'));
success = praxo.candidate_outcome('completed', 'COMPLETED', true);
assert(strcmp(success.executionState, 'completed'));
assert(strcmp(success.reasonCode, 'COMPLETED'));
assert(strcmp(success.effectCertainty, 'committed'));
end

function test_obs01_metric_labels()
labels = struct('code', 'AGENT_MAX_STEPS', 'category', 'resource', ...
    'operation', 'run.execute');
projected = praxo.candidate_metric_labels(labels);
assert(isequal(sort(fieldnames(projected)), sort({'code'; 'category'; 'operation'})));
assert(strcmp(projected.code, 'AGENT_MAX_STEPS'));
extras = {'runId', 'sessionId', 'message', 'toolName', 'url', 'arguments', 'cause'};
for i = 1:numel(extras)
    bad = labels;
    bad.(extras{i}) = 'unbounded';
    expect_failure('AGENT_INVALID_OPTIONS', 'run.validate', ...
        @() praxo.candidate_metric_labels(bad));
end
missing = rmfield(labels, 'operation');
expect_failure('AGENT_INVALID_OPTIONS', 'run.validate', ...
    @() praxo.candidate_metric_labels(missing));
wrong_type = labels;
wrong_type.operation = 42;
expect_failure('AGENT_INVALID_OPTIONS', 'run.validate', ...
    @() praxo.candidate_metric_labels(wrong_type));
wrong_category = labels;
wrong_category.category = 'governance';
expect_failure('AGENT_INVALID_OPTIONS', 'run.validate', ...
    @() praxo.candidate_metric_labels(wrong_category));
wrong_operation = labels;
wrong_operation.operation = 'tool.invoke';
expect_failure('AGENT_INVALID_OPTIONS', 'run.validate', ...
    @() praxo.candidate_metric_labels(wrong_operation));
unknown = struct('code', 'NOT_A_CATALOG_CODE', 'category', 'internal', ...
    'operation', 'run.execute');
expect_failure('AGENT_INVALID_OPTIONS', 'run.validate', ...
    @() praxo.candidate_metric_labels(unknown));
err = expect_failure('TOOL_INVOCATION_FAILED', 'tool.invoke', ...
    @() praxo.candidate_failure('at', 'tool.invoke', ...
    struct('identifier', 'native:metric', 'message', 'credential=do-not-export')));
from_error = praxo.candidate_metric_labels_from_error(err);
assert(strcmp(from_error.code, 'TOOL_INVOCATION_FAILED'));
assert(strcmp(from_error.category, 'tool'));
assert(strcmp(from_error.operation, 'tool.invoke'));
text = [from_error.code ' ' from_error.category ' ' from_error.operation];
assert(isempty(strfind(text, 'do-not-export')));
end

function value = counted_tool(counter)
counter('n') = counter('n') + 1;
value = praxo.json_make_string('ok');
end

function response = stream_once(emit, delta, content)
emit(delta);
response = struct('content', content);
end

function collect_delta(delta, deltas)
items = deltas('items');
items{end + 1} = delta;
deltas('items') = items;
end

function model = failing_model(id, message)
model = @next;
function response = next(request)
error(id, '%s', message);
end
end

function test_on_stream()
[model, counter] = scripted({struct('content', 'done')});
parts = containers.Map('KeyType', 'double', 'ValueType', 'any');
count = containers.Map('KeyType', 'char', 'ValueType', 'double');
count('n') = 0;
options = praxo.agent_options(model);
options.policy = @(action) true;
options.onStream = @(part) record_stream_part(parts, count, part);
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {}));
result = praxo.candidate_run('go', agent);
assert(isempty(result.errorCode) && strcmp(result.output, 'done'));
assert(counter('calls') == 1);
assert(count('n') == 3);
assert(strcmp(parts(1).kind, 'values') && strcmp(parts(1).data.prompt, 'go'));
assert(strcmp(parts(2).kind, 'messages'));
assert(strcmp(parts(3).kind, 'checkpoint') && strcmp(parts(3).data.output, 'done'));
options.onStream = @(part) error('native:stream', 'stream down');
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {}));
expect_failure('STREAM_DELIVERY_FAILED', 'stream.deliver', ...
    @() praxo.candidate_run('go', agent));
end

function record_stream_part(parts, count, part)
next = count('n') + 1;
count('n') = next;
parts(next) = part;
end

function [model, counter, seen] = scripted(steps)
counter = containers.Map();
counter('calls') = 0;
seen = containers.Map();
model = @next;
function response = next(request)
counter('calls') = counter('calls') + 1;
seen('request') = request;
index = counter('calls');
if index > numel(steps)
    response = struct('content', 'done');
else
    response = steps{index};
end
end
end

function [sink, log] = recording_sink()
log = containers.Map();
log('events') = {};
sink = @record;
function record(event)
items = log('events');
items{end + 1} = event;
log('events') = items;
end
end

function [sink, log] = recording_failing_sink(kind, id, message)
log = containers.Map();
log('events') = {};
sink = @record;
function record(event)
items = log('events');
items{end + 1} = event;
log('events') = items;
if strcmp(event.kind, kind)
    error(id, '%s', message);
end
end
end

function err = expect_failure(code, operation, thunk)
try
    thunk();
catch err
    item = praxo.candidate_failure('info', err);
    assert(strcmp(item.code, code), sprintf('expected %s got %s', code, item.code));
    if ~isempty(operation)
        assert(strcmp(item.operation, operation), ...
            sprintf('expected operation %s got %s', operation, item.operation));
    end
    return;
end
error('test:candidate', 'expected failure %s', code);
end

function test_execution_deadline_outcome()
records = containers.Map();
records('items') = {};
function ledger_record(records, record)
items = records('items');
items{end + 1} = record;
records('items') = items;
end
options = praxo.agent_options(@(request) struct('content', 'done'));
options.deadlineMs = 1000;
options.outcomeLedger = @(record) ledger_record(records, record);
agent = praxo.candidate_agent(options, praxo.execution_controls( ...
    'toolScope', {}, 'allowWithoutPolicy', true));
result = praxo.candidate_run('go', agent);
assert(strcmp(result.output, 'done'));
items = records('items');
assert(numel(items) == 1 && strcmp(items{1}.state, 'succeeded') && ...
    strcmp(items{1}.reason, 'OK'));
assert(~praxo.candidate_execution_helpers('deadline_active'));

records = containers.Map();
records('items') = {};
options = praxo.agent_options(@slow_model);
options.deadlineMs = 1;
options.outcomeLedger = @(record) ledger_record(records, record);
agent = praxo.candidate_agent(options, praxo.execution_controls( ...
    'toolScope', {}, 'allowWithoutPolicy', true));
err = expect_failure('AGENT_DEADLINE_EXCEEDED', 'run.execute', ...
    @() praxo.candidate_run('go', agent));
assert(~praxo.candidate_execution_helpers('deadline_active'));
items = records('items');
assert(numel(items) == 1 && strcmp(items{1}.state, 'failed') && ...
    strcmp(items{1}.reason, 'AGENT_DEADLINE_EXCEEDED'));

records = containers.Map();
records('items') = {};
options = praxo.agent_options(@(request) struct('content', 'done'));
options.cancellation = @() true;
options.outcomeLedger = @(record) ledger_record(records, record);
agent = praxo.candidate_agent(options, praxo.execution_controls( ...
    'toolScope', {}, 'allowWithoutPolicy', true));
expect_failure('AGENT_CANCELLED', 'run.execute', @() praxo.candidate_run('go', agent));
items = records('items');
assert(numel(items) == 1 && strcmp(items{1}.state, 'cancelled') && ...
    strcmp(items{1}.reason, 'AGENT_CANCELLED'));

options = praxo.agent_options(failing_model('test:secret', 'model failed'));
options.outcomeLedger = @(record) error('test:ledger', 'ledger failed');
options.middleware = {struct('afterRun', @(result, err) error('test:cleanup', 'cleanup failed'))};
agent = praxo.candidate_agent(options, praxo.execution_controls( ...
    'toolScope', {}, 'allowWithoutPolicy', true));
err = expect_failure('AGENT_MODEL_FAILED', 'model.generate', ...
    @() praxo.candidate_run('go', agent));
secondary = praxo.candidate_execution_helpers('secondary_errors', err);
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

function test_strict_policy()
malformed = {[], 'false', 0, 1, {}, struct(), struct('allowed', 'true'), ...
    struct('allowed', 1), struct('allowed', true, 'reason', 7)};
for index = 1:numel(malformed)
    decision = malformed{index};
    kinds = {'model.generate', 'tool.invoke'};
    for kind_index = 1:numel(kinds)
        kind = kinds{kind_index};
        invoked = containers.Map();
        invoked('n') = 0;
        call = struct('id', 'c1', 'name', 'echo', ...
            'arguments', praxo.parse_json('{}'));
        [model, counter] = scripted({struct('content', '', 'toolCalls', {{call}}), ...
            struct('content', 'done')});
        options = praxo.agent_options(model);
        options.policy = @(action) strict_policy(action, kind, decision);
        options.tools = {praxo.tool('echo', '', @(args) counted_tool(invoked))};
        agent = praxo.candidate_agent(options, praxo.execution_controls( ...
            'toolScope', {'echo'}));
        expect_failure('AGENT_POLICY_FAILED', 'policy.authorize', ...
            @() praxo.candidate_run('go', agent));
        assert(invoked('n') == 0);
        if strcmp(kind, 'model.generate')
            assert(counter('calls') == 0);
        else
            assert(counter('calls') == 1);
        end
    end
end

for edit_index = 1:2
    edit = {'middleware', 'hitl'};
    invoked = containers.Map();
    invoked('n') = 0;
    call = struct('id', 'c1', 'name', 'echo', ...
        'arguments', praxo.parse_json('{"value":"original"}'));
    [model, counter] = scripted({struct('content', '', 'toolCalls', {{call}}), ...
        struct('content', 'done')});
    options = praxo.agent_options(model);
    options.policy = @(action) strict_edit_policy(action);
    options.tools = {praxo.tool('echo', '', @(args) counted_tool(invoked))};
    if strcmp(edit{edit_index}, 'middleware')
        options.middleware = {struct('beforeTool', @(c) strict_edit_call(c))};
    else
        options.interruptOn = {'echo'};
        options.onInterruptDecision = @(interrupt) struct('action', 'edit', ...
            'arguments', praxo.parse_json('{"value":"changed"}'));
    end
    agent = praxo.candidate_agent(options, praxo.execution_controls( ...
        'toolScope', {'echo'}));
    expect_failure('AGENT_POLICY_FAILED', 'policy.authorize', ...
        @() praxo.candidate_run('go', agent));
    assert(invoked('n') == 0);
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

function response = slow_model(request)
start = tic;
while toc(start) < 0.05
end
response = struct('content', 'late');
end

function test_execution_correlation()
global PRAXO_OCTAVE_CANDIDATE_CORRELATION
assert(isempty(praxo.current_correlation()));
PRAXO_OCTAVE_CANDIDATE_CORRELATION = struct('step', 0, 'parent_seen', [], ...
    'parent_after', [], 'child_seen', [], 'child_result_id', '', ...
    'error_seen', [], 'policy_seen', {{}}, 'tool_seen', {{}});
echo = praxo.tool('echo', '', @candidate_corr_tool);
options = praxo.agent_options(@candidate_corr_model);
options.sessionId = 'parent-session';
options.policy = @candidate_corr_policy;
options.tools = {echo};
agent = praxo.candidate_agent(options, praxo.execution_controls('toolScope', {'echo'}));
result = praxo.candidate_run('go', agent);
assert(isempty(praxo.current_correlation()));
S = PRAXO_OCTAVE_CANDIDATE_CORRELATION;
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

err_options = praxo.agent_options(@candidate_corr_error_model);
err_options.sessionId = 'error-session';
err_options.policy = @(action) true;
err_options.tools = {};
err_agent = praxo.candidate_agent(err_options, ...
    praxo.execution_controls('toolScope', {}, 'allowWithoutPolicy', true));
expect_failure('AGENT_MODEL_FAILED', 'model.generate', ...
    @() praxo.candidate_run('go', err_agent));
S = PRAXO_OCTAVE_CANDIDATE_CORRELATION;
assert(isstruct(S.error_seen));
assert(strcmp(S.error_seen.sessionId, 'error-session'));
assert(isempty(praxo.current_correlation()));
end

function response = candidate_corr_model(request)
global PRAXO_OCTAVE_CANDIDATE_CORRELATION
PRAXO_OCTAVE_CANDIDATE_CORRELATION.parent_seen = praxo.current_correlation();
PRAXO_OCTAVE_CANDIDATE_CORRELATION.step = ...
    PRAXO_OCTAVE_CANDIDATE_CORRELATION.step + 1;
if PRAXO_OCTAVE_CANDIDATE_CORRELATION.step == 1
    child_options = praxo.agent_options(@candidate_corr_child_model);
    child_options.sessionId = 'child-session';
    child_options.policy = @(action) true;
    child_options.tools = {};
    child = praxo.candidate_agent(child_options, ...
        praxo.execution_controls('toolScope', {}, 'allowWithoutPolicy', true));
    child_result = praxo.candidate_run('child', child);
    assert(isempty(child_result.errorCode) && strcmp(child_result.output, 'child'));
    PRAXO_OCTAVE_CANDIDATE_CORRELATION.child_result_id = child_result.runId;
    PRAXO_OCTAVE_CANDIDATE_CORRELATION.parent_after = praxo.current_correlation();
    call = struct('id', 'c1', 'name', 'echo', ...
        'arguments', praxo.parse_json('{}'));
    response = struct('content', '', 'toolCalls', {{call}});
else
    response = struct('content', 'done');
end
end

function response = candidate_corr_child_model(request)
global PRAXO_OCTAVE_CANDIDATE_CORRELATION
PRAXO_OCTAVE_CANDIDATE_CORRELATION.child_seen = praxo.current_correlation();
response = struct('content', 'child');
end

function decision = candidate_corr_policy(action)
global PRAXO_OCTAVE_CANDIDATE_CORRELATION
PRAXO_OCTAVE_CANDIDATE_CORRELATION.policy_seen{end + 1} = ...
    praxo.current_correlation();
decision = struct('allowed', true, 'reason', 'ok');
end

function value = candidate_corr_tool(arguments)
global PRAXO_OCTAVE_CANDIDATE_CORRELATION
PRAXO_OCTAVE_CANDIDATE_CORRELATION.tool_seen{end + 1} = ...
    praxo.current_correlation();
value = praxo.json_make_string('ok');
end

function response = candidate_corr_error_model(request)
global PRAXO_OCTAVE_CANDIDATE_CORRELATION
PRAXO_OCTAVE_CANDIDATE_CORRELATION.error_seen = praxo.current_correlation();
error('test:model', 'candidate correlation failure');
end
