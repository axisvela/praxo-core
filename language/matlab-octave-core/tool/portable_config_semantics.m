function diagnostics = portable_config_semantics(document, allow_no_policy)
diagnostics = [];
agent = struct();
if isfield(document, 'agent') && isstruct(document.agent)
    agent = document.agent;
end
governance = struct();
if isfield(agent, 'governance') && isstruct(agent.governance)
    governance = agent.governance;
end
if ~isfield(governance, 'policy')
    diagnostics = portable_config_append(diagnostics, 'semantics', ...
        'CONFIG_POLICY_REQUIRED', {'agent', 'governance', 'policy'}, ...
        'policy must be explicitly configured or explicitly opted out');
else
    policy = governance.policy;
    if isfield(policy, 'mode') && strcmp(policy.mode, 'none') && ~allow_no_policy
        diagnostics = portable_config_append(diagnostics, 'semantics', ...
            'CONFIG_POLICY_NOT_PERMITTED', ...
            {'agent', 'governance', 'policy', 'mode'}, ...
            'no-policy mode requires a trusted host opt-in');
    end
    if isfield(policy, 'binding') && ...
            portable_config_nonempty(policy.binding) && ...
            ~binding_safe(policy.binding)
        diagnostics = portable_config_append(diagnostics, 'semantics', ...
            'CONFIG_BINDING_INVALID', ...
            {'agent', 'governance', 'policy', 'binding'}, ...
            'binding must be a stable identifier, not a URL or path');
    end
end
declared = {};
tool_list = {};
if isfield(agent, 'tools')
    tool_list = agent.tools;
    if isstruct(tool_list)
        tool_list = num2cell(tool_list);
    end
end
if iscell(tool_list)
    for index = 1:numel(tool_list)
        item = tool_list{index};
        if ~isstruct(item)
            continue;
        end
        if isfield(item, 'name') && portable_config_nonempty(item.name)
            declared{end + 1} = item.name;
        end
        if isfield(item, 'binding') && ...
                portable_config_nonempty(item.binding) && ...
                ~binding_safe(item.binding)
            diagnostics = portable_config_append(diagnostics, 'semantics', ...
                'CONFIG_BINDING_INVALID', ...
                {'agent', 'tools', num2str(index - 1), 'binding'}, ...
                'binding must be a stable identifier, not a URL or path');
        end
    end
    if numel(unique(declared)) ~= numel(declared)
        diagnostics = portable_config_append(diagnostics, 'semantics', ...
            'CONFIG_DUPLICATE_TOOL', {'agent', 'tools'}, 'duplicate tool name');
    end
end
if isfield(governance, 'toolScope') && isstruct(governance.toolScope) && ...
        isfield(governance.toolScope, 'mode') && ...
        strcmp(governance.toolScope.mode, 'named') && ...
        isfield(governance.toolScope, 'names') && ...
        iscell(governance.toolScope.names)
    names = governance.toolScope.names;
    for index = 1:numel(names)
        if ~any(strcmp(declared, names{index}))
            diagnostics = portable_config_append(diagnostics, 'semantics', ...
                'CONFIG_SCOPE_UNKNOWN_TOOL', ...
                {'agent', 'governance', 'toolScope', 'names', num2str(index - 1)}, ...
                'named scope references an undeclared tool');
        end
    end
end
ids = {};
extension_list = {};
if isfield(document, 'extensions')
    extension_list = document.extensions;
    if isstruct(extension_list)
        extension_list = num2cell(extension_list);
    end
end
if iscell(extension_list)
    for index = 1:numel(extension_list)
        item = extension_list{index};
        if isstruct(item) && isfield(item, 'id') && portable_config_nonempty(item.id)
            ids{end + 1} = item.id;
        end
    end
end
if numel(unique(ids)) ~= numel(ids)
    diagnostics = portable_config_append(diagnostics, 'semantics', ...
        'CONFIG_DUPLICATE_EXTENSION', {'extensions'}, 'duplicate extension id');
end
server_ids = {};
server_list = {};
if isfield(document, 'mcpServers')
    server_list = document.mcpServers;
    if isstruct(server_list)
        server_list = num2cell(server_list);
    end
end
if iscell(server_list)
    for index = 1:numel(server_list)
        item = server_list{index};
        if ~isstruct(item)
            continue;
        end
        if isfield(item, 'id') && ischar(item.id) && ...
                portable_config_nonempty(item.id)
            server_ids{end + 1} = item.id;
        end
        if isfield(item, 'binding') && ischar(item.binding) && ...
                portable_config_nonempty(item.binding) && ...
                ~binding_safe(item.binding)
            diagnostics = portable_config_append(diagnostics, 'semantics', ...
                'CONFIG_BINDING_INVALID', ...
                {'mcpServers', num2str(index - 1), 'binding'}, ...
                'binding must be a stable identifier, not a URL or path');
        end
    end
end
if numel(unique(server_ids)) ~= numel(server_ids)
    diagnostics = portable_config_append(diagnostics, 'semantics', ...
        'CONFIG_DUPLICATE_MCP_SERVER', {'mcpServers'}, 'duplicate MCP server id');
end
end

function tf = binding_safe(value)
tf = portable_config_nonempty(value) && value(1) ~= '.' && ...
    isempty(strfind(value, '://')) && isempty(strfind(value, '/')) && ...
    isempty(strfind(value, '\')) && isempty(strfind(value, ' ')) && ...
    isempty(strfind(value, sprintf('\t'))) && ...
    isempty(strfind(value, sprintf('\n')));
end
