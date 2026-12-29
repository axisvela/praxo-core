function test_contract04_delegation_agent()
real_agent_shared_budgets();
policy_inheritance_and_isolation();
frozen_empty_and_cancel_boundaries();
cancellation_lifecycle_boundaries();
disp('test_contract04_delegation_agent passed');
end

function real_agent_shared_budgets()
state = containers.Map();
state('effects') = 0;
state('model_calls') = 0;
state('tool_calls') = 0;
root = real_root(state, 'done', 32, 1, 1, 2);
manager = praxo.delegation04_manager(root, struct('workers', 4, 'capacity', 32));
handles = cell(1, 32);
for index = 1:32
    handles{index} = manager.launch(manager.root(), 'read', {'read'});
end
completed = 0;
failed = 0;
for index = 1:32
    task = manager.wait(handles{index}, 5);
    if strcmp(task.status, 'completed')
        completed = completed + 1;
    elseif strcmp(task.status, 'failed')
        failed = failed + 1;
    end
end
assert(completed == 1 && failed == 31);
assert(state('model_calls') == 1 && state('tool_calls') == 0);
usage = root.usage();
assert(usage.childRuns == 32 && usage.modelCalls == 1 && usage.toolCalls == 0);
manager.close();

state = containers.Map();
state('effects') = 0;
state('model_calls') = 0;
state('tool_calls') = 0;
root = real_root(state, 'tool', 16, 128, 1, 1);
manager = praxo.delegation04_manager(root, struct('workers', 8, 'capacity', 16));
handles = cell(1, 16);
for index = 1:16
    handles{index} = manager.launch(manager.root(), 'read', {'read'});
end
completed = 0;
for index = 1:16
    if strcmp(manager.wait(handles{index}, 5).status, 'completed')
        completed = completed + 1;
    end
end
assert(completed == 1 && state('effects') == 1 && state('tool_calls') == 1);
usage = root.usage();
assert(usage.childRuns == 16 && usage.modelCalls == 17 && usage.toolCalls == 1);
manager.close();
end

function policy_inheritance_and_isolation()
for mode = {'none', 'root', 'child', 'grandchild', 'error'}
    state = containers.Map();
    state('effects') = 0;
    state('model_calls') = 0;
    state('tool_calls') = 0;
    name = mode{1};
    root = real_root_policy(state, 'tool', 4, 8, 1, 2, name);
    child = root.child({'read'}, child_policy(name, 'child'));
    grandchild = child.child({'read'}, child_policy(name, 'grandchild'));
    succeeded = true;
    try
        out = grandchild.run('read', 'gc');
        succeeded = out.ok;
    catch
        succeeded = false;
    end
    expected = strcmp(name, 'none');
    assert(succeeded == expected, ['policy mode ' name]);
    assert(state('effects') == expected && root.usage().toolCalls == expected);
    root.cancel();
end
state = containers.Map();
state('effects') = 0;
tool = simple_tool(state, 'read');
limits = praxo.delegation04_limits(2, 4, 2, 2);
root = praxo.delegation04_root(@(request) simple_model_run(state, request), ...
    {tool}, {'read'}, {'read'}, @(action) mutate_parent_policy(action), limits);
child = root.child({'read'}, @(action) inspect_child_policy(action));
action = struct('kind', 'tool.invoke', 'sessionId', 's', ...
    'toolName', 'read', ...
    'arguments', praxo.parse_json('{"nested":{"value":"original"},"number":7}'));
assert(child.authorize(action));
nested = praxo.contract04.node('get', action.arguments, 'nested');
assert(strcmp(praxo.contract04.node('string', ...
    praxo.contract04.node('get', nested, 'value')), 'original'));
root.cancel();
end

function frozen_empty_and_cancel_boundaries()
state = containers.Map();
state('effects') = 0;
state('model_calls') = 0;
state('tool_calls') = 0;
root = real_root(state, 'tool', 4, 8, 4, 2);
manager = praxo.delegation04_manager(root, struct('workers', 2, 'capacity', 8));
expect_reason('scope-denied', @() manager.launch(manager.root(), 'write', {'write'}));
names = {'read'};
handle = manager.launch(manager.root(), 'read', names);
names{1} = 'write';
assert(isequal(handle.node.scopeNames(), {'read'}));
task = manager.wait(handle, 5);
assert(strcmp(task.status, 'completed') && strcmp(task.output, 'done'));
assert(state('effects') == 1);
manager.close();

state = containers.Map();
state('effects') = 0;
state('model_calls') = 0;
state('tool_calls') = 0;
root = real_root(state, 'done', 4, 4, 2, 2);
child = root.child({});
assert(isequal(child.scopeNames(), {}));
out = child.run('read', 'empty');
assert(out.ok && strcmp(out.output, 'done'));
assert(root.usage().toolCalls == 0 && state('effects') == 0);
root.cancel();
state = containers.Map();
state('effects') = 0;
state('model_calls') = 0;
state('tool_calls') = 0;
root = real_root(state, 'tool', 4, 4, 2, 2);
child = root.child({});
caught = false;
try
    child.run('read', 'empty2');
catch
    caught = true;
end
assert(caught && state('effects') == 0 && root.usage().toolCalls == 0);
root.cancel();

state = containers.Map();
state('entered') = 0;
state('effects') = 0;
state('model_calls') = 0;
state('tool_calls') = 0;
root = real_root(state, 'done', 2, 2, 2, 1);
runner = struct('run', @(request) cancel_runner(state, request));
manager = praxo.delegation04_manager(root, struct('workers', 1, ...
    'capacity', 4, 'runner', runner));
handle = manager.launch(manager.root(), 'run', {});
manager.cancel(handle);
task = manager.wait(handle, 5);
assert(strcmp(task.status, 'canceled') && state('entered') == 0);
assert(root.usage().childRuns == 1 && root.usage().modelCalls == 0);
manager.close();

state = containers.Map();
state('effects') = 0;
state('model_calls') = 0;
state('tool_calls') = 0;
state('cancel_observed') = '';
root = real_root_cancel(state, 2, 2, 2, 1);
manager = praxo.delegation04_manager(root, struct('workers', 1, 'capacity', 4));
state('manager') = manager;
handle = manager.launch(manager.root(), 'hold', {});
state('handle') = handle;
task = manager.wait(handle, 5);
assert(strcmp(task.status, 'canceled') && isempty(task.output) && ...
    isempty(task.error));
assert(strcmp(state('cancel_observed'), 'running'));
assert(root.usage().modelCalls == 1 && state('model_calls') == 1);
manager.close();

state = containers.Map();
state('effects') = 0;
root = real_root_fail(state, 4, 1, 1, 1);
manager = praxo.delegation04_manager(root, struct('workers', 1, 'capacity', 4));
handle = manager.launch(manager.root(), 'fail', {});
task = manager.wait(handle, 5);
assert(strcmp(task.status, 'failed'));
assert(root.usage().childRuns == 1 && root.usage().modelCalls == 1);
manager.close();

state = containers.Map();
state('effects') = 0;
state('model_calls') = 0;
state('tool_calls') = 0;
root = real_root_tool_fail(state, 4, 4, 1, 1);
manager = praxo.delegation04_manager(root, struct('workers', 1, 'capacity', 4));
handle = manager.launch(manager.root(), 'fail', {'read'});
task = manager.wait(handle, 5);
assert(strcmp(task.status, 'failed'));
assert(root.usage().toolCalls == 1 && state('effects') == 1);
manager.close();
end

function cancellation_lifecycle_boundaries()
state = containers.Map();
state('effects') = 0;
state('model_calls') = 0;
state('tool_calls') = 0;
state('entered') = 0;
root = real_root(state, 'done', 4, 4, 0, 1);
runner = struct('run', @(request) capacity_runner(state, request));
manager = praxo.delegation04_manager(root, struct('workers', 1, ...
    'capacity', 1, 'runner', runner));
first = manager.launch(manager.root(), 'first', {});
expect_reason('queue-full', @() manager.launch(manager.root(), 'second', {}));
assert(manager.cancel(first));
first_task = manager.wait(first, 5);
assert(strcmp(first_task.status, 'canceled') && isempty(first_task.output) && ...
    strcmp(first_task.status, 'canceled'));
third = manager.launch(manager.root(), 'third', {});
first_after = manager.wait(first, 5);
third_task = manager.wait(third, 5);
assert(strcmp(first_after.status, 'canceled') && isempty(first_after.output));
assert(strcmp(third_task.status, 'completed') && strcmp(third_task.output, 'ok'));
assert(state('entered') == 1);
assert(root.usage().childRuns == 2 && root.usage().modelCalls == 0);
assert(manager.cancel(third));
third_after = manager.wait(third, 5);
assert(strcmp(third_after.status, 'completed') && ...
    strcmp(third_after.output, 'ok'));
assert(manager.close());

fail_state = containers.Map();
fail_state('effects') = 0;
fail_state('model_calls') = 0;
fail_state('tool_calls') = 0;
fail_root = real_root_fail(fail_state, 2, 2, 0, 1);
fail_manager = praxo.delegation04_manager(fail_root, struct('workers', 1, ...
    'capacity', 2));
failed = fail_manager.launch(fail_manager.root(), 'fail', {});
failed_task = fail_manager.wait(failed, 5);
assert(strcmp(failed_task.status, 'failed') && ~isempty(failed_task.error));
assert(fail_manager.cancel(failed));
failed_after = fail_manager.wait(failed, 5);
assert(strcmp(failed_after.status, 'failed') && ...
    strcmp(failed_after.error, failed_task.error));
assert(fail_manager.close());

close_state = containers.Map();
close_state('effects') = 0;
close_state('model_calls') = 0;
close_state('tool_calls') = 0;
close_state('close_result') = true;
close_tool = simple_tool(close_state, 'read');
close_limits = praxo.delegation04_limits(2, 2, 0, 1);
close_root = praxo.delegation04_root(@(request) close_model_run(close_state, request), ...
    {close_tool}, {'read'}, {'read'}, @(action) allow_policy(action), close_limits);
close_manager = praxo.delegation04_manager(close_root, struct('workers', 1, ...
    'capacity', 2));
close_handle = close_manager.launch(close_manager.root(), 'hold', {});
close_state('close_manager') = close_manager;
close_state('close_handle') = close_handle;
close_task = close_manager.wait(close_handle, 5);
assert(strcmp(close_task.status, 'canceled') && isempty(close_task.output));
assert(~close_state('close_result'));
assert(close_manager.close());
end

function root = real_root(state, model_mode, child_runs, model_calls, tool_calls, depth)
state('mode') = model_mode;
model = @(request) real_model_run(state, request);
tool = simple_tool(state, 'read');
limits = praxo.delegation04_limits(child_runs, model_calls, tool_calls, depth);
root = praxo.delegation04_root(model, {tool}, {'read'}, {'read'}, ...
    @(action) allow_policy(action), limits);
end

function response = real_model_run(state, request)
state('model_calls') = state('model_calls') + 1;
if strcmp(state('mode'), 'tool')
    has_tool = false;
    for index = 1:numel(request.messages)
        if strcmp(request.messages{index}.role, 'tool')
            has_tool = true;
        end
    end
    if ~has_tool
        call = struct('id', 'c1', 'name', 'read', ...
            'arguments', praxo.parse_json('{}'));
        response = struct('content', '', 'toolCalls', {{call}});
        return;
    end
end
response = struct('content', 'done');
end

function root = real_root_policy(state, model_mode, child_runs, model_calls, tool_calls, depth, mode_name)
state('mode') = model_mode;
state('policy_mode') = mode_name;
model = @(request) real_model_run(state, request);
tool = simple_tool(state, 'read');
limits = praxo.delegation04_limits(child_runs, model_calls, tool_calls, depth);
root = praxo.delegation04_root(model, {tool}, {'read'}, {'read'}, ...
    root_policy(state), limits);
end

function policy = root_policy(state)
policy = @(action) root_policy_run(state, action);
end

function decision = root_policy_run(state, action)
if strcmp(action.kind, 'tool.invoke')
    mode = state('policy_mode');
    if strcmp(mode, 'root')
        decision = struct('allowed', false, 'reason', 'root denied');
        return;
    elseif strcmp(mode, 'error')
        error('policy backend unavailable');
    end
end
decision = struct('allowed', true, 'reason', 'ok');
end

function policy = child_policy(mode_name, level)
if strcmp(mode_name, level)
    policy = @(action) deny_tool_policy(action);
else
    policy = [];
end
end

function decision = deny_tool_policy(action)
if strcmp(action.kind, 'tool.invoke')
    decision = struct('allowed', false, 'reason', 'child denied');
else
    decision = struct('allowed', true, 'reason', 'ok');
end
end

function decision = mutate_parent_policy(action)
if strcmp(action.kind, 'tool.invoke')
    nested = praxo.contract04.node('get', action.arguments, 'nested');
    nested = praxo.contract04.node('set', nested, 'value', ...
        praxo.contract04.node('make_string', 'mutated'));
    args = praxo.contract04.node('set', action.arguments, 'nested', nested);
    args = praxo.contract04.node('set', args, 'number', ...
        praxo.contract04.node('make_number', 0));
    action.arguments = args;
end
decision = struct('allowed', true, 'reason', 'ok');
end

function decision = inspect_child_policy(action)
if strcmp(action.kind, 'tool.invoke')
    nested = praxo.contract04.node('get', action.arguments, 'nested');
    value = praxo.contract04.node('string', praxo.contract04.node('get', nested, 'value'));
    number = praxo.contract04.node('number', praxo.contract04.node('get', action.arguments, 'number'));
    allowed = strcmp(value, 'original') && number == 7;
    decision = struct('allowed', allowed, 'reason', 'isolation');
    return;
end
decision = struct('allowed', true, 'reason', 'ok');
end

function value = cancel_runner(state, request)
state('entered') = state('entered') + 1;
value = struct('output', 'ok');
end

function root = real_root_cancel(state, child_runs, model_calls, tool_calls, depth)
model = @(request) cancel_model_run(state, request);
limits = praxo.delegation04_limits(child_runs, model_calls, tool_calls, depth);
root = praxo.delegation04_root(model, {}, {}, {}, ...
    @(action) allow_policy(action), limits);
end

function response = cancel_model_run(state, request)
state('model_calls') = state('model_calls') + 1;
if state.isKey('manager') && state.isKey('handle')
    state('manager').cancel(state('handle'));
    state('cancel_observed') = state('manager').task(state('handle')).status;
end
response = struct('content', 'done');
end

function response = close_model_run(state, request)
state('model_calls') = state('model_calls') + 1;
state('close_result') = state('close_manager').close(0.05);
response = struct('content', 'done');
end

function value = capacity_runner(state, request)
state('entered') = state('entered') + 1;
value = struct('output', 'ok');
end

function root = real_root_fail(state, child_runs, model_calls, tool_calls, depth)
model = @(request) fail_model_run(state, request);
limits = praxo.delegation04_limits(child_runs, model_calls, tool_calls, depth);
root = praxo.delegation04_root(model, {}, {}, {}, ...
    @(action) allow_policy(action), limits);
end

function response = fail_model_run(state, request)
error('model unavailable');
end

function root = real_root_tool_fail(state, child_runs, model_calls, tool_calls, depth)
state('mode') = 'tool';
state('tool_fail') = true;
model = @(request) real_model_run(state, request);
tool = simple_tool(state, 'read');
limits = praxo.delegation04_limits(child_runs, model_calls, tool_calls, depth);
root = praxo.delegation04_root(model, {tool}, {'read'}, {'read'}, ...
    @(action) allow_policy(action), limits);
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

function response = simple_model_run(state, request)
if state.isKey('model_calls')
    state('model_calls') = state('model_calls') + 1;
end
response = struct('content', 'done');
end

function model = simple_model(state)
model = @(request) simple_model_run(state, request);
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
