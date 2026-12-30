function test_contract04_delegation()
traces_17();
strict_limits_and_launch();
named_reservations_and_cancel();
serial_admission_and_forged_handles();
malformed_policy_decisions();
disp('test_contract04_delegation passed');
end

function traces_17()
root = contract04_test_root();
fixture = praxo.parse_json(fileread(fullfile(root, 'contract-0.4.0', 'delegation.json')));
assert(strcmp(get_string(fixture, 'targetSpecVersion'), '0.4.0'));
cases = get_array(fixture, 'cases');
assert(numel(cases) == 17);
results = praxo.delegation04_trace(fixture);
assert(numel(results) == 17);
for index = 1:numel(results)
    result = results{index};
    case_spec = cases{index};
    steps = get_array(case_spec, 'steps');
    assert(numel(result.outcomes) == numel(steps));
    for step = 1:numel(steps)
        assert(strcmp(result.outcomes{step}, get_string(steps{step}, 'expect')), ...
            sprintf('%s step %d got %s', result.id, step, result.outcomes{step}));
    end
    expect = get_node(case_spec, 'expect');
    consumed = get_node(expect, 'consumed');
    assert(result.consumed.childRuns == get_number(consumed, 'childRuns'));
    assert(result.consumed.modelCalls == get_number(consumed, 'modelCalls'));
    assert(result.consumed.toolCalls == get_number(consumed, 'toolCalls'));
    assert(result.effects == get_number(expect, 'effects'));
end
end

function strict_limits_and_launch()
limits = praxo.delegation04_limits(0, 1, 2, 3);
assert(limits.childRuns == 0 && limits.modelCalls == 1 && ...
    limits.toolCalls == 2 && limits.maxDepth == 3);
bad_values = {true, false, -1, 1.5, 2147483648, '1', [], {}};
for field = 1:4
    for index = 1:numel(bad_values)
        values = {0, 1, 2, 3};
        values{field} = bad_values{index};
        expect_reason('input-denied', @() limits_from(values));
    end
end
expect_reason('input-denied', @() praxo.delegation04_limits('json', ...
    '{"childRuns":0,"childRuns":1,"modelCalls":1,"toolCalls":2,"maxDepth":3}'));
for raw = {
    '{"childRuns":0,"modelCalls":1,"toolCalls":2,"maxDepth":3} {}', ...
    '{"childRuns":0,"modelCalls":1e0,"toolCalls":2,"maxDepth":3}', ...
    '{"childRuns":0,"modelCalls":1.0,"toolCalls":2,"maxDepth":3}', ...
    '{"childRuns":0,"modelCalls":1,"toolCalls":2,"maxDepth":3,"extra":0}', ...
    '{"childRuns":0,"modelCalls":1,"toolCalls":2}'}
    expect_reason('input-denied', @() praxo.delegation04_limits('json', raw{1}));
end
root_ok = '{"limits":{"childRuns":2,"modelCalls":3,"toolCalls":4},"maxDepth":1}';
parsed = praxo.delegation04_limits('root', root_ok);
assert(parsed.childRuns == 2 && parsed.maxDepth == 1);
for bad = {'true', '1.0', '-1', '2147483648', '"2"', 'null'}
    raw = ['{"limits":{"childRuns":2,"modelCalls":3,"toolCalls":' bad{1} ...
        '},"maxDepth":1}'];
    expect_reason('input-denied', @() praxo.delegation04_limits('root', raw));
end
expect_reason('input-denied', @() praxo.delegation04_limits('root', ...
    '{"limits":{"childRuns":2,"modelCalls":3},"maxDepth":1}'));
state = containers.Map();
state('effects') = 0;
root = single_root(state, 2, 2, 2, 2);
manager = praxo.delegation04_manager(root, struct('workers', 1, 'capacity', 8));
reset_keys = {'depth', 'maxDepth', 'limits', 'ledger', 'allowNoPolicy', ...
    'policy', 'registry'};
for index = 1:numel(reset_keys)
    raw = ['{"prompt":"x","tools":[],"' reset_keys{index} '":0}'];
    expect_reason('reset-denied', @() manager.launchJson(manager.root(), raw));
end
for raw = {'{"prompt":"x","tools":null}', '{"prompt":"x","tools":[],"extra":1}', ...
        '[1,2]', '{"prompt":"x","tools":[],"prompt":"y"}'}
    expect_reason('input-denied', @() manager.launchJson(manager.root(), raw{1}));
end
expect_reason('parent-denied', @() manager.launchJson([], ...
    '{"prompt":"x","tools":[]}'));
manager.close();
end

function named_reservations_and_cancel()
state = containers.Map();
state('effects') = 0;
root = single_root(state, 2, 2, 2, 2);
ledger = root.ledger;
ledger.reserveNamed(root, 'modelCalls', 'r1');
expect_reason('reservation-denied', @() ledger.reserveNamed(root, 'modelCalls', 'r1'));
ledger.releaseNamed('r1');
expect_reason('reservation-denied', @() ledger.reserveNamed(root, 'modelCalls', 'r1'));
expect_reason('reservation-denied', @() ledger.releaseNamed('missing'));
expect_reason('reservation-denied', @() ledger.dispatchNamed('missing'));
ledger.reserveNamed(root, 'modelCalls', 'r2');
ledger.dispatchNamed('r2');
expect_reason('reservation-denied', @() ledger.releaseNamed('r2'));
expect_reason('reservation-denied', @() ledger.dispatchNamed('r2'));
usage = root.usage();
assert(usage.modelCalls == 1);
child = root.child({'read'});
args = praxo.contract04.node('empty_object');
prepared = child.prepareTool('read', args, 's1');
child.cancel();
expect_reason_one_of({'reservation-denied', 'cancelled'}, @() prepared.dispatch());
assert(state('effects') == 0 && root.usage().toolCalls == 0);
call = root.prepareTool('read', args, 's1');
call.dispatch();
assert(state('effects') == 1 && root.usage().toolCalls == 1);
expect_reason('reservation-denied', @() call.release());
root.cancel();
end

function serial_admission_and_forged_handles()
state = containers.Map();
state('effects') = 0;
root = single_root(state, 32, 64, 0, 1);
manager = praxo.delegation04_manager(root, struct('workers', 8, 'capacity', 64));
admitted = {};
denied = 0;
for index = 1:64
    try
        admitted{end + 1} = manager.launch(manager.root(), 'run', {});
    catch caught
        if strcmp(caught.message, 'budget-denied')
            denied = denied + 1;
        else
            rethrow(caught);
        end
    end
end
assert(numel(admitted) == 32 && denied == 32);
usage = root.usage();
assert(usage.childRuns == 32 && usage.modelCalls == 0 && usage.toolCalls == 0);
expect_reason('depth-denied', @() manager.launch(admitted{1}, 'nested', {}));
completed = 0;
for index = 1:numel(admitted)
    task = manager.wait(admitted{index}, 5);
    if strcmp(task.status, 'completed') && strcmp(task.output, 'done')
        completed = completed + 1;
    end
end
assert(completed == 32);
usage = root.usage();
assert(usage.childRuns == 32 && usage.modelCalls == 32 && usage.toolCalls == 0);
manager.cancel(admitted{1});
expect_reason('budget-denied', @() manager.launch(manager.root(), 'again', {}));
assert(root.usage().childRuns == 32);
manager.close();
root2 = single_root(state, 1, 1, 1, 1);
m2 = praxo.delegation04_manager(root2, struct('workers', 1, 'capacity', 4));
handle = m2.launch(m2.root(), 'once', {});
m2.cancel(handle);
task = m2.wait(handle, 5);
assert(strcmp(task.status, 'canceled') && isempty(task.output));
expect_reason('budget-denied', @() m2.launch(m2.root(), 'twice', {}));
assert(root2.usage().childRuns == 1);
foreign = single_root(state, 1, 1, 1, 1);
foreign_manager = praxo.delegation04_manager(foreign, struct('workers', 1, 'capacity', 1));
forged = {[], 'root', struct(), foreign_manager.root()};
for index = 1:numel(forged)
    expect_reason('parent-denied', @() m2.launch(forged{index}, 'x', {}));
    expect_reason('parent-denied', @() m2.cancel(forged{index}));
end
m2.close();
foreign_manager.close();
for bad = {[0, 1], [1, 0], [-1, 1], [1025, 1], [1, 65537], [1.5, 1]}
    expect_reason('input-denied', @() praxo.delegation04_manager(root2, ...
        struct('workers', bad{1}(1), 'capacity', bad{1}(2))));
end
fresh_root = single_root(state, 1, 1, 1, 1);
non_root = fresh_root.child({});
expect_reason('input-denied', @() praxo.delegation04_manager(non_root, ...
    struct('workers', 1, 'capacity', 1)));
fresh_root.cancel();
end

function malformed_policy_decisions()
malformed = {[], 'false', 0, 1, {}, struct(), struct('allowed', 'true'), ...
    struct('allowed', 1), struct('allowed', true, 'reason', 7)};
for index = 1:numel(malformed)
    state = containers.Map();
    state('effects') = 0;
    state('model_calls') = 0;
    state('mode') = 'malformed';
    state('malformed') = malformed{index};
    tool = simple_tool(state, 'read');
    root = praxo.delegation04_root(simple_model(state), {tool}, {'read'}, ...
        {'read'}, @(action) malformed_stateful_policy(action, state), ...
        praxo.delegation04_limits(2, 2, 2, 2));
    args = praxo.contract04.node('empty_object');
    expect_reason('policy-error', @() root.prepareTool('read', args, 's1'));
    request = struct('messages', {{}}, 'tools', {{}});
    expect_reason('policy-error', @() root.prepareModel(request));
    assert(state('effects') == 0 && state('model_calls') == 0);
end

state = containers.Map();
state('effects') = 0;
state('model_calls') = 0;
state('mode') = 'allow';
state('malformed') = struct('allowed', 'false');
tool = simple_tool(state, 'read');
root = praxo.delegation04_root(simple_model(state), {tool}, {'read'}, ...
    {'read'}, @(action) malformed_stateful_policy(action, state), ...
    praxo.delegation04_limits(2, 2, 2, 2));
args = praxo.contract04.node('empty_object');
prepared = root.prepareTool('read', args, 's1');
state('mode') = 'malformed';
expect_reason('policy-error', @() prepared.dispatch());
assert(state('effects') == 0 && root.usage().toolCalls == 0);
end

function decision = malformed_stateful_policy(action, state)
if strcmp(state('mode'), 'malformed')
    decision = state('malformed');
else
    decision = struct('allowed', true, 'reason', 'ok');
end
end

function root = single_root(state, child_runs, model_calls, tool_calls, depth)
model = simple_model(state);
tool = simple_tool(state, 'read');
limits = praxo.delegation04_limits(child_runs, model_calls, tool_calls, depth);
root = praxo.delegation04_root(model, {tool}, {'read'}, {'read'}, ...
    @(action) allow_policy(action), limits);
end

function model = simple_model(state)
model = @(request) simple_model_run(state, request);
end

function response = simple_model_run(state, request)
if state.isKey('model_calls')
    state('model_calls') = state('model_calls') + 1;
end
response = struct('content', 'done');
end

function tool = simple_tool(state, name)
tool = praxo.tool(name, name, @(arguments) simple_tool_run(state, arguments));
end

function value = simple_tool_run(state, arguments)
state('effects') = state('effects') + 1;
if state.isKey('tool_calls')
    state('tool_calls') = state('tool_calls') + 1;
end
if state.isKey('tool_fail') && state('tool_fail')
    error('effect unknown');
end
value = arguments;
end

function decision = allow_policy(action)
decision = struct('allowed', true, 'reason', 'ok');
end

function expect_reason(reason, callable)
try
    callable();
catch caught
    assert(strcmp(caught.message, reason), ...
        sprintf('expected %s got %s', reason, caught.message));
    return;
end
error('praxo:contract04', ['expected reason ' reason]);
end

function expect_reason_one_of(reasons, callable)
try
    callable();
catch caught
    assert(any(strcmp(caught.message, reasons)), caught.message);
    return;
end
error('praxo:contract04', 'expected failure');
end

function limits = limits_from(values)
limits = praxo.delegation04_limits(values{1}, values{2}, values{3}, values{4});
end

function node = get_node(subject, key)
node = praxo.contract04.node('get', subject, key);
end

function items = get_array(subject, key)
items = praxo.contract04.node('array', get_node(subject, key));
end

function value = get_string(subject, key)
value = praxo.contract04.node('string', get_node(subject, key));
end

function value = get_number(subject, key)
value = praxo.contract04.node('number', get_node(subject, key));
end
