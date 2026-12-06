function test_candidate()
test_governance();
test_explicit_scope();
test_scope_snapshot();
test_entry_revalidation();
test_independent_safety();
test_error_classification();
test_streaming();
test_events();
test_trusted_identity();
test_legacy_default();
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
assert(strcmp(praxo.spec_version(), '0.2.0'));
info = praxo.candidate_version();
assert(strcmp(info.version, '0.12.0'));
assert(strcmp(info.targetSpec, '0.3.0'));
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
