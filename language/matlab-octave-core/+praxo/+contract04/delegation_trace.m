function results = delegation_trace(input)
fixture = load_fixture(input);
root_spec = get_node(fixture, 'root');
cases = get_array(fixture, 'cases');
results = cell(1, numel(cases));
for index = 1:numel(cases)
    results{index} = replay_case(root_spec, cases{index});
end
end

function fixture = load_fixture(input)
if ischar(input)
    [fixture, diagnostics] = praxo.contract04.strict_json(fileread(input), true);
    if ~isempty(diagnostics)
        error('praxo:contract04', 'invalid delegation fixture');
    end
else
    fixture = input;
end
end

function result = replay_case(root_spec, case_spec)
merged = copy_node(root_spec);
if praxo.contract04.node('has', case_spec, 'root')
    override = get_node(case_spec, 'root');
    if strcmp(override.kind, 'object')
        for index = 1:size(override.value, 1)
            merged = praxo.contract04.node('set', merged, ...
                override.value{index, 1}, copy_node(override.value{index, 2}));
        end
    end
end
limits = praxo.contract04.delegation_input('root', merged);
state = containers.Map();
state('effects') = 0;
tool_names = node_strings(get_node(merged, 'tools'));
tools = cell(1, numel(tool_names));
for index = 1:numel(tool_names)
    name = tool_names{index};
    tools{index} = praxo.tool(name, name, ...
        @(arguments) trace_tool(state, arguments));
end
policy_state = containers.Map();
policy_state('policyError') = false;
if praxo.contract04.node('has', merged, 'policyError')
    policy_state('policyError') = praxo.contract04.node('bool', ...
        get_node(merged, 'policyError'));
end
policy_state('deniedTools') = {};
if praxo.contract04.node('has', merged, 'deniedTools')
    policy_state('deniedTools') = node_strings(get_node(merged, 'deniedTools'));
end
root_policy = @(action) trace_policy(policy_state, action);
model = @(request) trace_model(request);
root = praxo.contract04.delegation_node(model, tools, ...
    node_strings(get_node(merged, 'delegable')), ...
    node_strings(get_node(merged, 'ceiling')), root_policy, limits);
manager = praxo.contract04.delegation_manager(root, ...
    struct('workers', 1, 'capacity', 64));
handles = containers.Map('KeyType', 'char', 'ValueType', 'any');
handles('root') = manager.root();
reservations = containers.Map('KeyType', 'char', 'ValueType', 'any');
steps = get_array(case_spec, 'steps');
outcomes = cell(1, numel(steps));
for index = 1:numel(steps)
    step = steps{index};
    try
        outcomes{index} = run_step(step, manager, handles, reservations);
    catch caught
        outcomes{index} = strtrim(caught.message);
    end
end
used = root.usage();
manager.close();
result = struct('id', get_string(case_spec, 'id'), ...
    'outcomes', {outcomes}, 'consumed', used, ...
    'effects', state('effects'));
end

function outcome = run_step(step, manager, handles, reservations)
op = get_string(step, 'op');
outcome = '';
switch op
    case 'launch'
        payload = praxo.contract04.node('empty_object');
        payload = praxo.contract04.node('set', payload, 'prompt', ...
            praxo.contract04.node('make_string', 'fixture'));
        if praxo.contract04.node('has', step, 'tools')
            tools_node = copy_node(get_node(step, 'tools'));
        else
            tools_node = praxo.contract04.node('empty_array');
        end
        payload = praxo.contract04.node('set', payload, 'tools', tools_node);
        reset_keys = {'depth', 'maxDepth', 'limits', 'ledger', ...
            'allowNoPolicy', 'policy', 'registry'};
        for index = 1:numel(reset_keys)
            if praxo.contract04.node('has', step, reset_keys{index})
                payload = praxo.contract04.node('set', payload, reset_keys{index}, ...
                    copy_node(get_node(step, reset_keys{index})));
            end
        end
        parent_id = get_string(step, 'parent');
        if handles.isKey(parent_id)
            parent = handles(parent_id);
        else
            parent = struct('id', parent_id, 'managerUid', 'foreign', ...
                'token', 'foreign', 'node', []);
        end
        additional = [];
        if praxo.contract04.node('has', step, 'deniedTools')
            denied = node_strings(get_node(step, 'deniedTools'));
            additional = @(action) trace_deny_policy(denied, action);
        end
        handle = manager.launchJson(parent, payload, additional);
        handles(get_string(step, 'id')) = handle;
        outcome = 'admitted';
    case 'cancel'
        identifier = get_string(step, 'id');
        if handles.isKey(identifier)
            handle = handles(identifier);
        else
            handle = struct('id', identifier, 'managerUid', 'foreign', ...
                'token', 'foreign', 'node', []);
        end
        manager.cancel(handle);
        outcome = 'cancelled';
    case 'reserve'
        handle = require_handle(handles, get_string(step, 'id'));
        args = praxo.contract04.node('empty_object');
        prepared = handle.node.reserveNamed(get_string(step, 'unit'), ...
            get_string(step, 'tool'), args, get_string(step, 'reservation'));
        reservations(get_string(step, 'reservation')) = prepared;
        outcome = 'reserved';
    case 'call'
        handle = require_handle(handles, get_string(step, 'id'));
        args = praxo.contract04.node('empty_object');
        handle.node.call(get_string(step, 'unit'), get_string(step, 'tool'), args);
        outcome = 'dispatched';
    case 'dispatch'
        key = get_string(step, 'reservation');
        if ~reservations.isKey(key)
            error('praxo:delegation', 'reservation-denied');
        end
        prepared = reservations(key);
        prepared.dispatch();
        outcome = 'dispatched';
    case 'release'
        key = get_string(step, 'reservation');
        if ~reservations.isKey(key)
            error('praxo:delegation', 'reservation-denied');
        end
        prepared = reservations(key);
        prepared.release();
        outcome = 'released';
    otherwise
        error('praxo:delegation', 'input-denied');
end
end

function handle = require_handle(handles, identifier)
if ~handles.isKey(identifier)
    error('praxo:delegation', 'parent-denied');
end
handle = handles(identifier);
end

function value = trace_tool(state, arguments)
state('effects') = state('effects') + 1;
value = copy_node(arguments);
end

function response = trace_model(request)
response = struct('content', 'done');
end

function decision = trace_policy(state, action)
if state('policyError')
    error('trace policy failure');
end
if strcmp(action.kind, 'tool.invoke') && ...
        any(strcmp(state('deniedTools'), action.toolName))
    decision = struct('allowed', false, 'reason', 'trace policy denied');
    return;
end
decision = struct('allowed', true, 'reason', 'ok');
end

function decision = trace_deny_policy(denied, action)
if strcmp(action.kind, 'tool.invoke') && any(strcmp(denied, action.toolName))
    decision = struct('allowed', false, 'reason', 'trace policy denied');
    return;
end
decision = struct('allowed', true, 'reason', 'ok');
end

function node = get_node(subject, key)
node = praxo.contract04.node('get', subject, key);
end

function items = get_array(subject, key)
items = praxo.contract04.node('array', get_node(subject, key));
end

function values = node_strings(subject)
items = praxo.contract04.node('array', subject);
values = cell(1, numel(items));
for index = 1:numel(items)
    values{index} = praxo.contract04.node('string', items{index});
end
end

function value = get_string(subject, key)
value = '';
if praxo.contract04.node('has', subject, key)
    value = praxo.contract04.node('string', get_node(subject, key));
end
end

function value = copy_node(subject)
value = praxo.contract04.node('copy', subject);
end
