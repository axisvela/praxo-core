function diagnostics = config_semantics(document, host_allow_no_policy)
diagnostics = struct('stage', {}, 'code', {}, 'path', {}, 'message', {});
if ~is_kind(document, 'object')
    return;
end
agent = struct('kind', 'object', 'value', {cell(0, 2)});
if has(document, 'agent')
    candidate = get(document, 'agent');
    if is_kind(candidate, 'object')
        agent = candidate;
    end
end
governance = struct('kind', 'object', 'value', {cell(0, 2)});
if has(agent, 'governance')
    candidate = get(agent, 'governance');
    if is_kind(candidate, 'object')
        governance = candidate;
    end
end
if ~has(governance, 'policy')
    diagnostics = add(diagnostics, 'CONFIG_POLICY_REQUIRED', ...
        {'agent', 'governance', 'policy'}, ...
        'policy must be explicitly configured or explicitly opted out');
else
    policy = get(governance, 'policy');
    if is_kind(policy, 'object')
        mode = string_value(policy, 'mode');
        if strcmp(mode, 'none') && ~host_allow_no_policy
            diagnostics = add(diagnostics, 'CONFIG_POLICY_NOT_PERMITTED', ...
                {'agent', 'governance', 'policy', 'mode'}, ...
                'no-policy mode requires a trusted host opt-in');
        end
        if is_string(policy, 'binding')
            binding = string_value(policy, 'binding');
            if ~isempty(binding) && ~binding_safe(binding)
                diagnostics = add(diagnostics, 'CONFIG_BINDING_INVALID', ...
                    {'agent', 'governance', 'policy', 'binding'}, ...
                    'binding must be a stable identifier, not a URL or path');
            end
        end
    end
end
declared = {};
if has(agent, 'tools')
    tools = get(agent, 'tools');
    if is_kind(tools, 'array')
        for index = 1:numel(tools.value)
            item = tools.value{index};
            if ~is_kind(item, 'object')
                continue;
            end
            if is_string(item, 'name')
                name = string_value(item, 'name');
                if ~isempty(name)
                    declared{end + 1} = name;
                end
            end
            if is_string(item, 'binding')
                binding = string_value(item, 'binding');
                if ~isempty(binding) && ~binding_safe(binding)
                    diagnostics = add(diagnostics, 'CONFIG_BINDING_INVALID', ...
                        {'agent', 'tools', index - 1, 'binding'}, ...
                        'binding must be a stable identifier, not a URL or path');
                end
            end
        end
        if numel(unique(declared)) ~= numel(declared)
            diagnostics = add(diagnostics, 'CONFIG_DUPLICATE_TOOL', ...
                {'agent', 'tools'}, 'duplicate tool name');
        end
    end
end
if has(governance, 'toolScope')
    scope = get(governance, 'toolScope');
    if is_kind(scope, 'object') && ...
            strcmp(string_value(scope, 'mode'), 'named') && has(scope, 'names')
        names = get(scope, 'names');
        if is_kind(names, 'array')
            for index = 1:numel(names.value)
                item = names.value{index};
                if is_kind(item, 'string') && ~any(strcmp(declared, item.value))
                    diagnostics = add(diagnostics, 'CONFIG_SCOPE_UNKNOWN_TOOL', ...
                        {'agent', 'governance', 'toolScope', 'names', index - 1}, ...
                        'named scope references an undeclared tool');
                end
            end
        end
    end
end
if has(document, 'extensions')
    extensions = get(document, 'extensions');
    if is_kind(extensions, 'array')
        ids = {};
        for index = 1:numel(extensions.value)
            item = extensions.value{index};
            if is_kind(item, 'object') && is_string(item, 'id')
                id = string_value(item, 'id');
                if ~isempty(id)
                    ids{end + 1} = id;
                end
            end
        end
        if numel(unique(ids)) ~= numel(ids)
            diagnostics = add(diagnostics, 'CONFIG_DUPLICATE_EXTENSION', ...
                {'extensions'}, 'duplicate extension id');
        end
    end
end
if has(document, 'mcpServers')
    servers = get(document, 'mcpServers');
    if is_kind(servers, 'array')
        ids = {};
        for index = 1:numel(servers.value)
            item = servers.value{index};
            if ~is_kind(item, 'object')
                continue;
            end
            if is_string(item, 'id')
                id = string_value(item, 'id');
                if ~isempty(id)
                    ids{end + 1} = id;
                end
            end
            if is_string(item, 'binding')
                binding = string_value(item, 'binding');
                if ~isempty(binding) && ~binding_safe(binding)
                    diagnostics = add(diagnostics, 'CONFIG_BINDING_INVALID', ...
                        {'mcpServers', index - 1, 'binding'}, ...
                        'binding must be a stable identifier, not a URL or path');
                end
            end
        end
        if numel(unique(ids)) ~= numel(ids)
            diagnostics = add(diagnostics, 'CONFIG_DUPLICATE_MCP_SERVER', ...
                {'mcpServers'}, 'duplicate MCP server id');
        end
    end
end
end

function diagnostics = add(diagnostics, code, path, message)
item = praxo.contract04.diag('semantics', code, path, message);
if isempty(diagnostics)
    diagnostics = item;
else
    diagnostics(end + 1) = item;
end
end

function [value, found] = get(subject, key)
[value, found] = praxo.contract04.node('field', subject, key);
end

function tf = has(subject, key)
tf = praxo.contract04.node('has', subject, key);
end

function tf = is_kind(subject, kind)
tf = isstruct(subject) && isscalar(subject) && isfield(subject, 'kind') && ...
    isfield(subject, 'value') && ischar(subject.kind) && strcmp(subject.kind, kind);
end

function tf = is_string(subject, key)
[value, found] = get(subject, key);
tf = found && is_kind(value, 'string');
end

function value = string_value(subject, key)
value = '';
[item, found] = get(subject, key);
if found && is_kind(item, 'string')
    value = item.value;
end
end

function tf = binding_safe(value)
tf = ischar(value) && ~isempty(value) && value(1) ~= '.' && ...
    isempty(strfind(value, '://')) && isempty(strfind(value, '/')) && ...
    isempty(strfind(value, '\')) && isempty(strfind(value, ' ')) && ...
    isempty(strfind(value, sprintf('\t'))) && ...
    isempty(strfind(value, sprintf('\n')));
end
