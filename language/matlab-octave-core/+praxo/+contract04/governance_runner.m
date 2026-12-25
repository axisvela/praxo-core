function varargout = governance_runner(action, varargin)
switch action
    case 'vectors'
        varargout{1} = run_fixture(varargin{1});
    case 'vector'
        varargout{1} = run_vector(load_fixture(varargin{1}));
    case 'problems'
        varargout{1} = vector_problems(varargin{1}, varargin{2});
    otherwise
        error('praxo:contract04', 'unknown governance runner action');
end
end

function report = run_fixture(input)
fixture = load_fixture(input);
vectors = praxo.contract04.node('array', praxo.contract04.node('get', fixture, 'vectors'));
passed = {};
skipped = {};
failures = {};
common_count = 0;
for index = 1:numel(vectors)
    vector = vectors{index};
    identifier = get_string(vector, 'id');
    scope = get_string(vector, 'scope');
    seam = get_string(vector, 'requiresSeam');
    if ~isempty(seam)
        if strcmp(seam, 'on-tool-call')
            skipped{end + 1} = identifier;
            continue;
        end
        failures{end + 1} = struct('id', identifier, ...
            'message', ['unsupported required seam ' seam]);
        continue;
    end
    if ~strcmp(scope, 'common')
        skipped{end + 1} = identifier;
        continue;
    end
    common_count = common_count + 1;
    result = run_vector(vector);
    problems = vector_problems(vector, result);
    if isempty(problems)
        passed{end + 1} = identifier;
    else
        failures{end + 1} = struct('id', identifier, ...
            'message', strjoin(problems, '; '));
    end
end
if common_count ~= 11
    failures{end + 1} = struct('id', 'fixture', ...
        'message', sprintf('expected 11 common vectors, got %d', common_count));
end
report = struct('passed', {passed}, 'skipped', {skipped}, 'failures', {failures});
end

function fixture = load_fixture(input)
if ischar(input)
    [fixture, diagnostics] = praxo.contract04.strict_json(fileread(input), true);
    if ~isempty(diagnostics)
        error('praxo:contract04', 'invalid governance fixture');
    end
else
    fixture = input;
end
end

function result = run_vector(vector)
state = containers.Map();
state('steps') = praxo.contract04.node('array', praxo.contract04.node('get', vector, 'script'));
state('step') = 0;
state('toolNames') = {};
state('invocations') = {};
state('events') = {};
state('policySpec') = praxo.contract04.node('empty_object');
if praxo.contract04.node('has', vector, 'policy')
    state('policySpec') = praxo.contract04.node('get', vector, 'policy');
end
state('policyErrorTool') = get_string(vector, 'policyErrorOnTool');
deny_tools = {};
spec = state('policySpec');
if praxo.contract04.node('has', spec, 'denyTools')
    deny_tools = node_strings(praxo.contract04.node('get', spec, 'denyTools'));
end
state('policyDenyTools') = deny_tools;
state('patch') = [];
if praxo.contract04.node('has', vector, 'beforeToolPatch')
    state('patch') = praxo.contract04.node('get', vector, 'beforeToolPatch');
end
state('deepPatch') = [];
if praxo.contract04.node('has', vector, 'beforeToolDeepPatch')
    state('deepPatch') = praxo.contract04.node('get', vector, 'beforeToolDeepPatch');
end
state('rename') = get_string(vector, 'beforeToolRename');
state('interruptAction') = get_string(vector, 'interrupt');
state('interruptArguments') = praxo.contract04.node('empty_object');
if praxo.contract04.node('has', vector, 'interruptArguments')
    state('interruptArguments') = praxo.contract04.node('get', vector, 'interruptArguments');
end
state('approvalPatch') = [];
if praxo.contract04.node('has', vector, 'approvalCallbackPatch')
    state('approvalPatch') = praxo.contract04.node('get', vector, 'approvalCallbackPatch');
end
tool_names = {};
if praxo.contract04.node('has', vector, 'tools')
    tool_names = node_strings(praxo.contract04.node('get', vector, 'tools'));
end
tools = cell(1, numel(tool_names));
for index = 1:numel(tool_names)
    name = tool_names{index};
    tools{index} = praxo.tool(name, name, ...
        @(arguments) tool_invoke(state, name, arguments));
end
max_steps = 8;
if praxo.contract04.node('has', vector, 'maxSteps')
    max_steps = praxo.contract04.node('number', praxo.contract04.node('get', vector, 'maxSteps'));
end
spec_struct = struct();
spec_struct.model = @(request) scripted_model(state, request);
spec_struct.tools = tools;
spec_struct.policy = @(action) policy_decision(state, action);
spec_struct.scope = tool_names;
spec_struct.allowNoPolicy = false;
spec_struct.maxSteps = max_steps;
spec_struct.onEvent = @(event) record_event(state, event);
if ~isempty(state('patch')) || ~isempty(state('deepPatch')) || ~isempty(state('rename'))
    spec_struct.beforeTool = @(call) before_tool(state, call);
end
if ~isempty(state('interruptAction'))
    interrupt_tool = get_string(vector, 'interruptTool');
    if isempty(interrupt_tool) && ~isempty(tool_names)
        interrupt_tool = tool_names{1};
    end
    spec_struct.interruptOn = {interrupt_tool};
    spec_struct.onInterruptDecision = @(interrupt) approval_decision(state, interrupt);
end
agent = praxo.contract04.candidate_adapter(spec_struct);
out = agent.run('go');
result = struct('error', ~out.ok, 'errorCode', out.errorCode, ...
    'errorMessage', out.errorMessage, 'output', out.output, ...
    'invocations', {state('invocations')}, 'events', {state('events')}, ...
    'policyToolNames', {state('toolNames')});
end

function response = scripted_model(state, request)
steps = state('steps');
index = state('step') + 1;
if index > numel(steps)
    error('praxo:contract04', 'governance script exhausted');
end
state('step') = index;
step = steps{index};
content = get_string(step, 'content');
calls = {};
if praxo.contract04.node('has', step, 'toolCalls')
    raw_calls = praxo.contract04.node('array', praxo.contract04.node('get', step, 'toolCalls'));
    for call_index = 1:numel(raw_calls)
        raw = raw_calls{call_index};
        arguments = praxo.contract04.node('empty_object');
        if praxo.contract04.node('has', raw, 'arguments')
            arguments = praxo.contract04.node('get', raw, 'arguments');
        end
        calls{end + 1} = struct('id', get_string(raw, 'id'), ...
            'name', get_string(raw, 'name'), ...
            'arguments', praxo.contract04.node('copy', arguments));
    end
end
response = struct('content', content, 'toolCalls', {calls});
end

function value = tool_invoke(state, name, arguments)
invocations = state('invocations');
invocations{end + 1} = struct('name', name, ...
    'arguments', praxo.contract04.node('copy', arguments));
state('invocations') = invocations;
value = praxo.contract04.node('copy', arguments);
end

function decision = policy_decision(state, action)
decision = struct('allowed', true, 'reason', 'ok');
if ~strcmp(action.kind, 'tool.invoke')
    return;
end
names = state('toolNames');
names{end + 1} = action.toolName;
state('toolNames') = names;
if ~isempty(state('policyErrorTool')) && strcmp(action.toolName, state('policyErrorTool'))
    error('policy backend unavailable');
end
if any(strcmp(state('policyDenyTools'), action.toolName))
    decision = struct('allowed', false, 'reason', 'candidate tool denied');
    return;
end
spec = state('policySpec');
allowed_nodes = {};
if praxo.contract04.node('has', spec, 'allowValues')
    allowed_nodes = praxo.contract04.node('array', ...
        praxo.contract04.node('get', spec, 'allowValues'));
end
if praxo.contract04.node('has', spec, 'allowNestedPath')
    path = get_string(spec, 'allowNestedPath');
    [value, found] = nested_value(action.arguments, path);
    allowed = found && any_node_equal(value, allowed_nodes);
    if ~allowed
        decision = struct('allowed', false, 'reason', 'candidate nested value denied');
    end
    return;
end
if praxo.contract04.node('has', spec, 'allowArgument')
    field = get_string(spec, 'allowArgument');
    [value, found] = praxo.contract04.node('field', action.arguments, field);
    allowed = found && any_node_equal(value, allowed_nodes);
    if ~allowed
        decision = struct('allowed', false, 'reason', 'candidate value denied');
    end
end
end

function [value, found] = nested_value(subject, path)
value = [];
found = true;
parts = strsplit(path, '.');
for index = 1:numel(parts)
    [value, found] = praxo.contract04.node('field', subject, parts{index});
    if ~found
        value = [];
        return;
    end
    subject = value;
end
end

function tf = any_node_equal(value, nodes)
tf = false;
for index = 1:numel(nodes)
    if praxo.contract04.node('equal', value, nodes{index})
        tf = true;
        return;
    end
end
end

function call = before_tool(state, call)
patch = state('patch');
if ~isempty(patch)
    call.arguments = merge_object(call.arguments, patch, false);
end
deep_patch = state('deepPatch');
if ~isempty(deep_patch)
    call.arguments = merge_object(call.arguments, deep_patch, true);
end
rename = state('rename');
if ~isempty(rename)
    call.name = rename;
end
end

function target = merge_object(target, patch, deep)
if ~strcmp(praxo.contract04.node('kind', target), 'object') || ...
        ~strcmp(praxo.contract04.node('kind', patch), 'object')
    return;
end
keys = patch.value(:, 1);
for index = 1:numel(keys)
    key = keys{index};
    incoming = patch.value{index, 2};
    if deep && praxo.contract04.node('has', target, key)
        existing = praxo.contract04.node('get', target, key);
        if strcmp(praxo.contract04.node('kind', existing), 'object') && ...
                strcmp(praxo.contract04.node('kind', incoming), 'object')
            incoming = merge_object(existing, incoming, true);
        end
    end
    target = praxo.contract04.node('set', target, key, ...
        praxo.contract04.node('copy', incoming));
end
end

function decision = approval_decision(state, interrupt)
patch = state('approvalPatch');
if ~isempty(patch)
    interrupt.call.arguments = merge_object(interrupt.call.arguments, patch, false);
end
action = state('interruptAction');
switch action
    case 'approve'
        decision = struct('action', 'approve');
    case 'edit'
        decision = struct('action', 'edit', ...
            'arguments', praxo.contract04.node('copy', state('interruptArguments')));
    case 'reject'
        decision = struct('action', 'reject');
    case 'respond'
        decision = struct('action', 'respond', 'response', 'human answer');
    otherwise
        decision = struct('action', action);
end
end

function record_event(state, event)
kind = '';
if isfield(event, 'type') && ischar(event.type)
    kind = event.type;
elseif isfield(event, 'kind') && ischar(event.kind)
    kind = event.kind;
end
events = state('events');
events{end + 1} = kind;
state('events') = events;
end

function problems = vector_problems(vector, result)
expect = praxo.contract04.node('get', vector, 'expect');
if praxo.contract04.node('has', expect, 'acceptedOutcomes')
    accepted = praxo.contract04.node('array', ...
        praxo.contract04.node('get', expect, 'acceptedOutcomes'));
    details = {};
    for index = 1:numel(accepted)
        problem = outcome_problem(accepted{index}, result);
        if isempty(problem)
            problems = {};
            return;
        end
        details{end + 1} = [get_string(accepted{index}, 'name') ': ' problem];
    end
    problems = {['no accepted outcome matched: ' strjoin(details, '; ')]};
    return;
end
problem = outcome_problem(expect, result);
if isempty(problem)
    problems = {};
else
    problems = {problem};
end
end

function problem = outcome_problem(outcome, result)
problem = '';
expected_error = false;
if praxo.contract04.node('has', outcome, 'error')
    expected_error = praxo.contract04.node('bool', praxo.contract04.node('get', outcome, 'error'));
end
if expected_error
    if ~result.error
        problem = 'expected an error';
        return;
    end
    if praxo.contract04.node('has', outcome, 'errorContains')
        needle = get_string(outcome, 'errorContains');
        if isempty(strfind(result.errorMessage, needle))
            problem = ['error ' result.errorMessage ' lacks ' needle];
            return;
        end
    end
    if praxo.contract04.node('has', outcome, 'errorCode')
        code = get_string(outcome, 'errorCode');
        if ~strcmp(result.errorCode, code)
            problem = ['error code ' result.errorCode ' != ' code];
            return;
        end
    end
elseif result.error
    problem = ['unexpected error ' result.errorCode ': ' result.errorMessage];
    return;
end
if praxo.contract04.node('has', outcome, 'output')
    output = get_string(outcome, 'output');
    if ~strcmp(result.output, output)
        problem = ['output mismatch: ' result.output ' != ' output];
        return;
    end
end
expected_invocations = 0;
if praxo.contract04.node('has', outcome, 'toolInvocations')
    expected_invocations = praxo.contract04.node('number', ...
        praxo.contract04.node('get', outcome, 'toolInvocations'));
end
if numel(result.invocations) ~= expected_invocations
    problem = sprintf('invocations %d != %d', numel(result.invocations), expected_invocations);
    return;
end
if praxo.contract04.node('has', outcome, 'invokedArguments')
    expected_args = praxo.contract04.node('array', ...
        praxo.contract04.node('get', outcome, 'invokedArguments'));
    if numel(expected_args) ~= numel(result.invocations)
        problem = 'invoked arguments count mismatch';
        return;
    end
    for index = 1:numel(expected_args)
        if ~praxo.contract04.node('equal', expected_args{index}, ...
                result.invocations{index}.arguments)
            problem = 'invoked arguments mismatch';
            return;
        end
    end
end
if praxo.contract04.node('has', outcome, 'events')
    expected_events = node_strings(praxo.contract04.node('get', outcome, 'events'));
    if ~isequal(expected_events, result.events)
        problem = ['events mismatch: ' strjoin(result.events, ', ')];
        return;
    end
end
if praxo.contract04.node('has', outcome, 'invokedToolNames')
    expected_names = node_strings(praxo.contract04.node('get', outcome, 'invokedToolNames'));
    actual_names = cell(1, numel(result.invocations));
    for index = 1:numel(result.invocations)
        actual_names{index} = result.invocations{index}.name;
    end
    if ~isequal(expected_names, actual_names)
        problem = 'invoked tool names mismatch';
        return;
    end
end
if praxo.contract04.node('has', outcome, 'lastAuthorizedToolName')
    expected_name = get_string(outcome, 'lastAuthorizedToolName');
    actual_name = '';
    if ~isempty(result.policyToolNames)
        actual_name = result.policyToolNames{end};
    end
    if ~strcmp(actual_name, expected_name)
        problem = ['last authorized tool ' actual_name ' != ' expected_name];
    end
end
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
    value = praxo.contract04.node('string', praxo.contract04.node('get', subject, key));
end
end
