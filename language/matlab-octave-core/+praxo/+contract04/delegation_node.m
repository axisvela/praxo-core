function node = delegation_node(model, tools, delegable, ceiling, policy, limits)
if ~isa(model, 'function_handle')
    fail('input-denied');
end
if ~policy_callable(policy)
    fail('input-denied');
end
if ~isstruct(limits) || ~isscalar(limits)
    fail('input-denied');
end
for field = {'childRuns', 'modelCalls', 'toolCalls', 'maxDepth'}
    if ~isfield(limits, field{1})
        fail('input-denied');
    end
    praxo.contract04.delegation_input('int', limits.(field{1}));
end
if isstruct(tools) && isscalar(tools) && isfield(tools, 'name')
    tools = {tools};
elseif isstruct(tools) && ~isscalar(tools)
    tools = num2cell(tools);
end
if ~iscell(tools)
    fail('scope-denied');
end
scope_names = {};
scope_tools = {};
for index = 1:numel(tools)
    tool = tools{index};
    valid = isstruct(tool) && isscalar(tool) && isfield(tool, 'name') && ...
        ischar(tool.name) && ~isempty(tool.name) && isfield(tool, 'invoke') && ...
        isa(tool.invoke, 'function_handle');
    if ~valid || any(strcmp(scope_names, tool.name))
        fail('scope-denied');
    end
    scope_names{end + 1} = tool.name;
    scope_tools{end + 1} = tool;
end
delegable_names = string_list(delegable);
ceiling_names = string_list(ceiling);
for index = 1:numel(delegable_names)
    if ~any(strcmp(scope_names, delegable_names{index}))
        fail('scope-denied');
    end
end
ledger = praxo.contract04.delegation_ledger(limits);
node = praxo.contract04.delegation_node_make(model, scope_names, scope_tools, delegable_names, ...
    ceiling_names, {policy}, ledger, limits, [], 0, 'root');
end

function tf = is_typed_object(value)
tf = isstruct(value) && isscalar(value) && isfield(value, 'kind') && ...
    strcmp(value.kind, 'object') && isfield(value, 'value');
end

function value = empty_object()
value = praxo.contract04.node('empty_object');
end

function value = copy_node(subject)
value = praxo.contract04.node('copy', subject);
end

function tf = policy_callable(policy)
tf = isa(policy, 'function_handle') || (isstruct(policy) && ...
    isfield(policy, 'authorize') && isa(policy.authorize, 'function_handle'));
end

function values = string_list(value)
if ischar(value)
    values = {value};
elseif iscell(value)
    values = cell(1, numel(value));
    for index = 1:numel(value)
        if ~ischar(value{index})
            fail('scope-denied');
        end
        values{index} = value{index};
    end
else
    fail('scope-denied');
end
end

function fail(reason)
error('praxo:delegation', '%s', reason);
end
