function diagnostics = config_schema(document)
diagnostics = struct('stage', {}, 'code', {}, 'path', {}, 'message', {});
if ~is_kind(document, 'object')
    diagnostics = add(diagnostics, {}, 'root must be an object');
    return;
end
diagnostics = check_keys(diagnostics, document, ...
    {'apiVersion', 'contractVersion', 'agent', 'extensions', 'mcpServers'}, ...
    {'apiVersion', 'contractVersion', 'agent'}, {});
if ~is_string(document, 'apiVersion') || ...
        ~strcmp(string_value(document, 'apiVersion'), 'praxo.config/v1')
    diagnostics = add(diagnostics, {'apiVersion'}, 'unsupported apiVersion');
end
contract = '';
if has(document, 'contractVersion')
    contract = string_value(document, 'contractVersion');
end
if isempty(contract) || isempty(regexp(contract, '^[0-9]+\.[0-9]+\.[0-9]+$', 'once'))
    diagnostics = add(diagnostics, {'contractVersion'}, ...
        'contractVersion must be semantic version string');
end
if has(document, 'agent')
    diagnostics = check_agent(diagnostics, get(document, 'agent'));
end
if has(document, 'extensions')
    diagnostics = check_extensions(diagnostics, get(document, 'extensions'));
end
if has(document, 'mcpServers')
    diagnostics = check_mcp_servers(diagnostics, get(document, 'mcpServers'));
end
end

function diagnostics = check_agent(diagnostics, agent)
if ~is_kind(agent, 'object')
    diagnostics = add(diagnostics, {'agent'}, 'agent must be an object');
    return;
end
diagnostics = check_keys(diagnostics, agent, ...
    {'model', 'governance', 'tools', 'limits', 'requirements'}, ...
    {'model', 'governance'}, {'agent'});
if has(agent, 'model'), diagnostics = check_model(diagnostics, get(agent, 'model')); end
if has(agent, 'governance'), diagnostics = check_governance(diagnostics, get(agent, 'governance')); end
if has(agent, 'tools'), diagnostics = check_tools(diagnostics, get(agent, 'tools')); end
if has(agent, 'limits'), diagnostics = check_limits(diagnostics, get(agent, 'limits')); end
if has(agent, 'requirements'), diagnostics = check_requirements(diagnostics, get(agent, 'requirements')); end
end

function diagnostics = check_model(diagnostics, model)
path = {'agent', 'model'};
if ~is_kind(model, 'object')
    diagnostics = add(diagnostics, path, 'model must be an object');
    return;
end
diagnostics = check_keys(diagnostics, model, ...
    {'adapter', 'model', 'baseUrl', 'credentials', 'timeoutMs'}, {'adapter', 'model'}, path);
for field = {'adapter', 'model'}
    value = '';
    if has(model, field{1}), value = string_value(model, field{1}); end
    if isempty(value) || ~is_string(model, field{1})
        diagnostics = add(diagnostics, [path, {field{1}}], ...
            sprintf('%s must be a non-empty string', field{1}));
    end
end
if has(model, 'baseUrl')
    url = string_value(model, 'baseUrl');
    valid = is_string(model, 'baseUrl') && ...
        ~isempty(regexp(url, '^https?://[^/\s?#]+', 'once')) && ...
        isempty(regexp(url, '[\s\x00-\x1f]', 'once'));
    if ~valid
        diagnostics = add(diagnostics, [path, {'baseUrl'}], 'baseUrl must be an http(s) uri');
    end
end
if has(model, 'credentials')
    diagnostics = check_credentials(diagnostics, get(model, 'credentials'), [path, {'credentials'}]);
end
if has(model, 'timeoutMs') && ~portable_int(get(model, 'timeoutMs'), 1)
    diagnostics = add(diagnostics, [path, {'timeoutMs'}], 'timeoutMs outside range');
end
end

function diagnostics = check_credentials(diagnostics, credentials, path)
if ~is_kind(credentials, 'object')
    diagnostics = add(diagnostics, path, 'credentials must be an object');
    return;
end
diagnostics = check_keys(diagnostics, credentials, {'apiKeyEnv'}, {'apiKeyEnv'}, path);
key = '';
if has(credentials, 'apiKeyEnv'), key = string_value(credentials, 'apiKeyEnv'); end
if isempty(key) || ~is_string(credentials, 'apiKeyEnv') || ...
        isempty(regexp(key, '^[A-Za-z_][A-Za-z0-9_]*$', 'once'))
    diagnostics = add(diagnostics, [path, {'apiKeyEnv'}], ...
        'apiKeyEnv must be an environment variable name');
end
end

function diagnostics = check_governance(diagnostics, governance)
path = {'agent', 'governance'};
if ~is_kind(governance, 'object')
    diagnostics = add(diagnostics, path, 'governance must be an object');
    return;
end
diagnostics = check_keys(diagnostics, governance, {'policy', 'toolScope'}, {'toolScope'}, path);
if has(governance, 'policy')
    diagnostics = check_policy(diagnostics, get(governance, 'policy'), [path, {'policy'}]);
end
if has(governance, 'toolScope')
    diagnostics = check_tool_scope(diagnostics, get(governance, 'toolScope'), [path, {'toolScope'}]);
end
end

function diagnostics = check_policy(diagnostics, policy, path)
if ~is_kind(policy, 'object')
    diagnostics = add(diagnostics, path, 'policy must be an object');
    return;
end
diagnostics = check_keys(diagnostics, policy, {'mode', 'binding'}, {'mode'}, path);
mode = '';
if has(policy, 'mode'), mode = string_value(policy, 'mode'); end
if ~any(strcmp({'required', 'none'}, mode)) || ~is_string(policy, 'mode')
    diagnostics = add(diagnostics, [path, {'mode'}], 'unsupported policy mode');
end
if has(policy, 'binding')
    binding = string_value(policy, 'binding');
    if isempty(binding) || ~is_string(policy, 'binding')
        diagnostics = add(diagnostics, [path, {'binding'}], 'binding must be a non-empty string');
    end
end
if strcmp(mode, 'required')
    if ~has(policy, 'binding')
        diagnostics = add(diagnostics, [path, {'binding'}], 'required policy needs a binding');
    end
elseif has(policy, 'binding')
    diagnostics = add(diagnostics, [path, {'binding'}], 'binding is not permitted for this policy mode');
end
end

function diagnostics = check_tool_scope(diagnostics, scope, path)
if ~is_kind(scope, 'object')
    diagnostics = add(diagnostics, path, 'toolScope must be an object');
    return;
end
diagnostics = check_keys(diagnostics, scope, {'mode', 'names'}, {'mode'}, path);
mode = '';
if has(scope, 'mode'), mode = string_value(scope, 'mode'); end
if ~any(strcmp({'none', 'named', 'all-registered'}, mode)) || ~is_string(scope, 'mode')
    diagnostics = add(diagnostics, [path, {'mode'}], 'unsupported tool scope mode');
end
if has(scope, 'names')
    names = get(scope, 'names');
    valid = is_kind(names, 'array') && ~isempty(names.value) && ...
        unique_strings(names.value) && all_nonempty_strings(names.value);
    if ~valid
        diagnostics = add(diagnostics, [path, {'names'}], ...
            'names must be a non-empty unique array of strings');
    end
end
if strcmp(mode, 'named')
    if ~has(scope, 'names')
        diagnostics = add(diagnostics, [path, {'names'}], 'named scope requires names');
    end
elseif has(scope, 'names')
    diagnostics = add(diagnostics, [path, {'names'}], 'names are not permitted for this scope mode');
end
end

function diagnostics = check_tools(diagnostics, tools)
path = {'agent', 'tools'};
if ~is_kind(tools, 'array')
    diagnostics = add(diagnostics, path, 'tools must be an array');
    return;
end
for index = 1:numel(tools.value)
    entry = tools.value{index};
    entry_path = [path, {index - 1}];
    if ~is_kind(entry, 'object')
        diagnostics = add(diagnostics, entry_path, 'tool entry must be an object');
        continue;
    end
    diagnostics = check_keys(diagnostics, entry, {'name', 'binding'}, {'name', 'binding'}, entry_path);
    for field = {'name', 'binding'}
        value = '';
        if has(entry, field{1}), value = string_value(entry, field{1}); end
        if isempty(value) || ~is_string(entry, field{1})
            diagnostics = add(diagnostics, [entry_path, {field{1}}], ...
                sprintf('%s must be a non-empty string', field{1}));
        end
    end
end
end

function diagnostics = check_limits(diagnostics, limits)
path = {'agent', 'limits'};
if ~is_kind(limits, 'object')
    diagnostics = add(diagnostics, path, 'limits must be an object');
    return;
end
diagnostics = check_keys(diagnostics, limits, {'maxSteps'}, {}, path);
if has(limits, 'maxSteps') && ~portable_int(get(limits, 'maxSteps'), 1)
    diagnostics = add(diagnostics, [path, {'maxSteps'}], 'maxSteps outside range');
end
end

function diagnostics = check_requirements(diagnostics, requirements)
path = {'agent', 'requirements'};
if ~is_kind(requirements, 'array')
    diagnostics = add(diagnostics, path, 'requirements must be an array');
    return;
end
seen = {};
for index = 1:numel(requirements.value)
    item = requirements.value{index};
    valid = is_kind(item, 'string') && ...
        ~isempty(regexp(item.value, '^[a-z0-9][a-z0-9.-]*$', 'once'));
    if ~valid
        diagnostics = add(diagnostics, [path, {index - 1}], 'invalid capability identifier');
    else
        if any(strcmp(seen, item.value))
            diagnostics = add(diagnostics, path, 'requirements must be unique');
        end
        seen{end + 1} = item.value;
    end
end
end

function diagnostics = check_extensions(diagnostics, extensions)
path = {'extensions'};
if ~is_kind(extensions, 'array')
    diagnostics = add(diagnostics, path, 'extensions must be an array');
    return;
end
for index = 1:numel(extensions.value)
    entry = extensions.value{index};
    entry_path = [path, {index - 1}];
    if ~is_kind(entry, 'object')
        diagnostics = add(diagnostics, entry_path, 'extension must be an object');
        continue;
    end
    diagnostics = check_keys(diagnostics, entry, {'id', 'required', 'config'}, {'id'}, entry_path);
    id = string_value(entry, 'id');
    if ~is_string(entry, 'id') || ...
            isempty(regexp(id, '^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+$', 'once'))
        diagnostics = add(diagnostics, [entry_path, {'id'}], 'invalid extension id');
    end
    if has(entry, 'required') && ~is_kind(get(entry, 'required'), 'boolean')
        diagnostics = add(diagnostics, [entry_path, {'required'}], 'required must be a boolean');
    end
    if has(entry, 'config') && ~is_kind(get(entry, 'config'), 'object')
        diagnostics = add(diagnostics, [entry_path, {'config'}], 'extension config must be an object');
    end
end
end

function diagnostics = check_mcp_servers(diagnostics, servers)
path = {'mcpServers'};
if ~is_kind(servers, 'array')
    diagnostics = add(diagnostics, path, 'mcpServers must be an array');
    return;
end
allowed_caps = {'tools.list', 'tools.call', 'tools.read'};
for index = 1:numel(servers.value)
    entry = servers.value{index};
    entry_path = [path, {index - 1}];
    if ~is_kind(entry, 'object')
        diagnostics = add(diagnostics, entry_path, 'MCP server must be an object');
        continue;
    end
    diagnostics = check_keys(diagnostics, entry, ...
        {'id', 'transport', 'required', 'capabilities', 'binding'}, ...
        {'id', 'transport', 'binding'}, entry_path);
    id = string_value(entry, 'id');
    if ~is_string(entry, 'id') || ...
            isempty(regexp(id, '^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)*\.v[0-9]+$', 'once'))
        diagnostics = add(diagnostics, [entry_path, {'id'}], 'invalid MCP server id');
    end
    if ~is_string(entry, 'transport') || ~strcmp(string_value(entry, 'transport'), 'host-bound')
        diagnostics = add(diagnostics, [entry_path, {'transport'}], 'transport must be host-bound');
    end
    if has(entry, 'required') && ~is_kind(get(entry, 'required'), 'boolean')
        diagnostics = add(diagnostics, [entry_path, {'required'}], 'required must be a boolean');
    end
    binding = string_value(entry, 'binding');
    if isempty(binding) || ~is_string(entry, 'binding')
        diagnostics = add(diagnostics, [entry_path, {'binding'}], 'binding must be a non-empty string');
    end
    if has(entry, 'capabilities')
        caps = get(entry, 'capabilities');
        valid = is_kind(caps, 'array') && unique_values(caps.value);
        if valid
            for cap_index = 1:numel(caps.value)
                item = caps.value{cap_index};
                if ~is_kind(item, 'string') || ~any(strcmp(allowed_caps, item.value))
                    valid = false;
                    break;
                end
            end
        end
        if ~valid
            diagnostics = add(diagnostics, [entry_path, {'capabilities'}], ...
                'unsupported or duplicate MCP capability');
        end
    end
end
end

function diagnostics = check_keys(diagnostics, subject, allowed, required, path)
for index = 1:numel(required)
    if ~has(subject, required{index})
        diagnostics = add(diagnostics, [path, {required{index}}], 'required field is missing');
    end
end
keys = subject.value(:, 1);
for index = 1:numel(keys)
    if ~any(strcmp(allowed, keys{index}))
        diagnostics = add(diagnostics, [path, {keys{index}}], 'unknown field');
    end
end
end

function diagnostics = add(diagnostics, path, message)
item = praxo.contract04.diag('schema', 'CONFIG_SCHEMA_INVALID', path, message);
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

function tf = portable_int(subject, minimum)
tf = is_kind(subject, 'number') && isreal(subject.value) && isfinite(subject.value) && ...
    subject.value == fix(subject.value) && subject.value >= minimum && ...
    subject.value <= 2147483647;
end

function tf = unique_values(items)
tf = true;
for first = 1:numel(items)
    for second = 1:first - 1
        if praxo.json_equal(items{first}, items{second})
            tf = false;
            return;
        end
    end
end
end

function tf = unique_strings(items)
keys = {};
for index = 1:numel(items)
    if is_kind(items{index}, 'string')
        if any(strcmp(keys, items{index}.value))
            tf = false;
            return;
        end
        keys{end + 1} = items{index}.value;
    end
end
tf = true;
end

function tf = all_nonempty_strings(items)
tf = true;
for index = 1:numel(items)
    if ~is_kind(items{index}, 'string') || isempty(items{index}.value)
        tf = false;
        return;
    end
end
end
