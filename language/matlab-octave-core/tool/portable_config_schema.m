function diagnostics = portable_config_schema(document)
diagnostics = [];
diagnostics = unknown(diagnostics, document, ...
    {'apiVersion', 'contractVersion', 'agent', 'extensions', 'mcpServers'}, {});
if ~isfield(document, 'apiVersion') || ~strcmp(document.apiVersion, 'praxo.config/v1')
    diagnostics = portable_config_append(diagnostics, 'schema', ...
        'CONFIG_SCHEMA_INVALID', {'apiVersion'}, 'unsupported apiVersion');
end
if ~isfield(document, 'contractVersion') || ~matches( ...
        '^[0-9]+\.[0-9]+\.[0-9]+$', document.contractVersion)
    diagnostics = portable_config_append(diagnostics, 'schema', ...
        'CONFIG_SCHEMA_INVALID', {'contractVersion'}, ...
        'contractVersion must be a semantic version');
end
if ~isfield(document, 'agent') || ~isstruct(document.agent)
    diagnostics = portable_config_append(diagnostics, 'schema', ...
        'CONFIG_SCHEMA_INVALID', {'agent'}, 'agent is required');
    return;
end
agent = document.agent;
diagnostics = unknown(diagnostics, agent, ...
    {'model', 'governance', 'tools', 'limits', 'requirements'}, {'agent'});
diagnostics = model_schema(diagnostics, agent);
diagnostics = governance_schema(diagnostics, agent);
diagnostics = tools_schema(diagnostics, agent);
diagnostics = limits_schema(diagnostics, agent);
diagnostics = requirements_schema(diagnostics, agent);
diagnostics = extensions_schema(diagnostics, document);
diagnostics = mcp_servers_schema(diagnostics, document);
end

function diagnostics = model_schema(diagnostics, agent)
if ~isfield(agent, 'model') || ~isstruct(agent.model)
    diagnostics = portable_config_append(diagnostics, 'schema', ...
        'CONFIG_SCHEMA_INVALID', {'agent', 'model'}, 'model is required');
    return;
end
model = agent.model;
diagnostics = unknown(diagnostics, model, ...
    {'adapter', 'model', 'baseUrl', 'credentials', 'timeoutMs'}, ...
    {'agent', 'model'});
diagnostics = required_string(diagnostics, model, ...
    'adapter', {'agent', 'model', 'adapter'}, 'adapter is required');
diagnostics = required_string(diagnostics, model, ...
    'model', {'agent', 'model', 'model'}, 'model is required');
if isfield(model, 'baseUrl')
    value = model.baseUrl;
    if ~portable_config_nonempty(value) || ...
            ~(strncmp(value, 'http://', 7) || strncmp(value, 'https://', 8))
        diagnostics = portable_config_append(diagnostics, 'schema', ...
            'CONFIG_SCHEMA_INVALID', {'agent', 'model', 'baseUrl'}, ...
            'baseUrl must be an HTTP(S) URL');
    end
end
if isfield(model, 'credentials')
    if ~isstruct(model.credentials)
        diagnostics = portable_config_append(diagnostics, 'schema', ...
            'CONFIG_SCHEMA_INVALID', {'agent', 'model', 'credentials'}, ...
            'credentials must be an object');
    else
        credentials = model.credentials;
        diagnostics = unknown(diagnostics, credentials, ...
            {'apiKeyEnv'}, {'agent', 'model', 'credentials'});
        env = '';
        if isfield(credentials, 'apiKeyEnv')
            env = credentials.apiKeyEnv;
        end
        if ~matches('^[A-Za-z_][A-Za-z0-9_]*$', env)
            diagnostics = portable_config_append(diagnostics, 'schema', ...
                'CONFIG_SCHEMA_INVALID', ...
                {'agent', 'model', 'credentials', 'apiKeyEnv'}, ...
                'apiKeyEnv must be an environment variable name');
        end
    end
end
if isfield(model, 'timeoutMs') && ~portable_int(model.timeoutMs)
    diagnostics = portable_config_append(diagnostics, 'schema', ...
        'CONFIG_SCHEMA_INVALID', {'agent', 'model', 'timeoutMs'}, ...
        'timeoutMs is outside the portable range');
end
end

function diagnostics = governance_schema(diagnostics, agent)
if ~isfield(agent, 'governance') || ~isstruct(agent.governance)
    diagnostics = portable_config_append(diagnostics, 'schema', ...
        'CONFIG_SCHEMA_INVALID', {'agent', 'governance'}, ...
        'governance is required');
    return;
end
governance = agent.governance;
diagnostics = unknown(diagnostics, governance, ...
    {'policy', 'toolScope'}, {'agent', 'governance'});
if isfield(governance, 'policy')
    if ~isstruct(governance.policy)
        diagnostics = portable_config_append(diagnostics, 'schema', ...
            'CONFIG_SCHEMA_INVALID', {'agent', 'governance', 'policy'}, ...
            'policy must be an object');
    else
        policy = governance.policy;
        diagnostics = unknown(diagnostics, policy, ...
            {'mode', 'binding'}, {'agent', 'governance', 'policy'});
        mode = '';
        if isfield(policy, 'mode')
            mode = policy.mode;
        end
        binding = '';
        if isfield(policy, 'binding')
            binding = policy.binding;
        end
        if strcmp(mode, 'required')
            if ~portable_config_nonempty(binding)
                diagnostics = portable_config_append(diagnostics, 'schema', ...
                    'CONFIG_SCHEMA_INVALID', ...
                    {'agent', 'governance', 'policy', 'binding'}, ...
                    'required policy needs a binding');
            end
        elseif strcmp(mode, 'none')
            if portable_config_nonempty(binding)
                diagnostics = portable_config_append(diagnostics, 'schema', ...
                    'CONFIG_SCHEMA_INVALID', ...
                    {'agent', 'governance', 'policy', 'binding'}, ...
                    'no-policy mode must not set a binding');
            end
        else
            diagnostics = portable_config_append(diagnostics, 'schema', ...
                'CONFIG_SCHEMA_INVALID', ...
                {'agent', 'governance', 'policy', 'mode'}, ...
                'unsupported policy mode');
        end
    end
end
if ~isfield(governance, 'toolScope') || ~isstruct(governance.toolScope)
    diagnostics = portable_config_append(diagnostics, 'schema', ...
        'CONFIG_SCHEMA_INVALID', {'agent', 'governance', 'toolScope'}, ...
        'toolScope is required');
    return;
end
scope = governance.toolScope;
diagnostics = unknown(diagnostics, scope, ...
    {'mode', 'names'}, {'agent', 'governance', 'toolScope'});
mode = '';
if isfield(scope, 'mode')
    mode = scope.mode;
end
names = {};
if isfield(scope, 'names')
    names = scope.names;
end
if strcmp(mode, 'none') || strcmp(mode, 'all-registered')
    if ~isempty(names)
        diagnostics = portable_config_append(diagnostics, 'schema', ...
            'CONFIG_SCHEMA_INVALID', ...
            {'agent', 'governance', 'toolScope', 'names'}, ...
            'names are not valid for this scope mode');
    end
elseif strcmp(mode, 'named')
    valid = iscell(names) && ~isempty(names);
    if valid
        for name_index = 1:numel(names)
            if ~portable_config_nonempty(names{name_index})
                valid = false;
                break;
            end
        end
    end
    if valid
        valid = numel(unique(names)) == numel(names);
    end
    if ~valid
        diagnostics = portable_config_append(diagnostics, 'schema', ...
            'CONFIG_SCHEMA_INVALID', ...
            {'agent', 'governance', 'toolScope', 'names'}, ...
            'named scope needs non-empty unique names');
    end
else
    diagnostics = portable_config_append(diagnostics, 'schema', ...
        'CONFIG_SCHEMA_INVALID', ...
        {'agent', 'governance', 'toolScope', 'mode'}, ...
        'unsupported tool scope mode');
end
end

function diagnostics = tools_schema(diagnostics, agent)
if ~isfield(agent, 'tools')
    return;
end
tools = agent.tools;
if isstruct(tools)
    tools = num2cell(tools);
end
if ~iscell(tools) && ~(isempty(tools) && isnumeric(tools))
    diagnostics = portable_config_append(diagnostics, 'schema', ...
        'CONFIG_SCHEMA_INVALID', {'agent', 'tools'}, ...
        'tools must be an array');
    return;
end
for index = 1:numel(tools)
    path = {'agent', 'tools', num2str(index - 1)};
    if ~isstruct(tools{index})
        diagnostics = portable_config_append(diagnostics, 'schema', ...
            'CONFIG_SCHEMA_INVALID', path, 'tool entry must be an object');
        continue;
    end
    item = tools{index};
    diagnostics = unknown(diagnostics, item, ...
        {'name', 'binding'}, path);
    diagnostics = required_string(diagnostics, item, ...
        'name', [path, {'name'}], 'tool name is required');
    diagnostics = required_string(diagnostics, item, ...
        'binding', [path, {'binding'}], 'tool binding is required');
end
end

function diagnostics = limits_schema(diagnostics, agent)
if ~isfield(agent, 'limits')
    return;
end
limits = agent.limits;
if ~isstruct(limits)
    diagnostics = portable_config_append(diagnostics, 'schema', ...
        'CONFIG_SCHEMA_INVALID', {'agent', 'limits'}, ...
        'limits must be an object');
    return;
end
diagnostics = unknown(diagnostics, limits, ...
    {'maxSteps'}, {'agent', 'limits'});
if isfield(limits, 'maxSteps') && ~portable_int(limits.maxSteps)
    diagnostics = portable_config_append(diagnostics, 'schema', ...
        'CONFIG_SCHEMA_INVALID', {'agent', 'limits', 'maxSteps'}, ...
        'maxSteps is outside the portable range');
end
end

function diagnostics = requirements_schema(diagnostics, agent)
if ~isfield(agent, 'requirements')
    return;
end
requirements = agent.requirements;
if ~iscell(requirements) && ~(isempty(requirements) && isnumeric(requirements))
    diagnostics = portable_config_append(diagnostics, 'schema', ...
        'CONFIG_SCHEMA_INVALID', {'agent', 'requirements'}, ...
        'requirements must be an array');
    return;
end
seen = {};
for index = 1:numel(requirements)
    path = {'agent', 'requirements', num2str(index - 1)};
    requirement = requirements{index};
    if ~matches('^[a-z0-9][a-z0-9.\-]*$', requirement)
        diagnostics = portable_config_append(diagnostics, 'schema', ...
            'CONFIG_SCHEMA_INVALID', path, 'invalid capability identifier');
        continue;
    end
    if any(strcmp(seen, requirement))
        diagnostics = portable_config_append(diagnostics, 'schema', ...
            'CONFIG_SCHEMA_INVALID', path, 'duplicate capability identifier');
    end
    seen{end + 1} = requirement;
end
end

function diagnostics = extensions_schema(diagnostics, document)
if ~isfield(document, 'extensions')
    return;
end
extensions = document.extensions;
if isstruct(extensions)
    extensions = num2cell(extensions);
end
if ~iscell(extensions) && ~(isempty(extensions) && isnumeric(extensions))
    diagnostics = portable_config_append(diagnostics, 'schema', ...
        'CONFIG_SCHEMA_INVALID', {'extensions'}, ...
        'extensions must be an array');
    return;
end
for index = 1:numel(extensions)
    path = {'extensions', num2str(index - 1)};
    if ~isstruct(extensions{index})
        diagnostics = portable_config_append(diagnostics, 'schema', ...
            'CONFIG_SCHEMA_INVALID', path, 'extension entry must be an object');
        continue;
    end
    item = extensions{index};
    diagnostics = unknown(diagnostics, item, ...
        {'id', 'required', 'config'}, path);
    id = '';
    if isfield(item, 'id')
        id = item.id;
    end
    if ~matches( ...
            '^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.[v][0-9]+$', id)
        diagnostics = portable_config_append(diagnostics, 'schema', ...
            'CONFIG_SCHEMA_INVALID', [path, {'id'}], ...
            'extension id must be a versioned stable identifier');
    end
    if isfield(item, 'required') && ~islogical(item.required)
        diagnostics = portable_config_append(diagnostics, 'schema', ...
            'CONFIG_SCHEMA_INVALID', [path, {'required'}], ...
            'required must be a boolean');
    end
    if isfield(item, 'config') && ~isstruct(item.config)
        diagnostics = portable_config_append(diagnostics, 'schema', ...
            'CONFIG_SCHEMA_INVALID', [path, {'config'}], ...
            'extension config must be a JSON object');
    end
end
end

function diagnostics = mcp_servers_schema(diagnostics, document)
if ~isfield(document, 'mcpServers')
    return;
end
servers = document.mcpServers;
if isstruct(servers)
    servers = num2cell(servers);
end
if ~iscell(servers) && ~(isempty(servers) && isnumeric(servers))
    diagnostics = portable_config_append(diagnostics, 'schema', ...
        'CONFIG_SCHEMA_INVALID', {'mcpServers'}, ...
        'mcpServers must be an array');
    return;
end
for index = 1:numel(servers)
    path = {'mcpServers', num2str(index - 1)};
    if ~isstruct(servers{index})
        diagnostics = portable_config_append(diagnostics, 'schema', ...
            'CONFIG_SCHEMA_INVALID', path, 'MCP server entry must be an object');
        continue;
    end
    item = servers{index};
    diagnostics = unknown(diagnostics, item, ...
        {'id', 'transport', 'required', 'capabilities', 'binding'}, path);
    id = '';
    if isfield(item, 'id')
        id = item.id;
    end
    if ~matches( ...
            '^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)*\.[v][0-9]+$', id)
        diagnostics = portable_config_append(diagnostics, 'schema', ...
            'CONFIG_SCHEMA_INVALID', [path, {'id'}], ...
            'MCP server id must be a versioned stable identifier');
    end
    transport = '';
    if isfield(item, 'transport')
        transport = item.transport;
    end
    if ~strcmp(transport, 'host-bound')
        diagnostics = portable_config_append(diagnostics, 'schema', ...
            'CONFIG_SCHEMA_INVALID', [path, {'transport'}], ...
            'only host-bound MCP transport is supported');
    end
    if isfield(item, 'required') && ~islogical(item.required)
        diagnostics = portable_config_append(diagnostics, 'schema', ...
            'CONFIG_SCHEMA_INVALID', [path, {'required'}], ...
            'required must be a boolean');
    end
    binding = '';
    if isfield(item, 'binding')
        binding = item.binding;
    end
    if ~portable_config_nonempty(binding)
        diagnostics = portable_config_append(diagnostics, 'schema', ...
            'CONFIG_SCHEMA_INVALID', [path, {'binding'}], ...
            'MCP server binding is required');
    end
    if isfield(item, 'capabilities')
        capabilities = item.capabilities;
        if ischar(capabilities)
            capabilities = {capabilities};
        end
        if isstruct(capabilities)
            capabilities = num2cell(capabilities);
        end
        if ~iscell(capabilities) && ~(isempty(capabilities) && isnumeric(capabilities))
            diagnostics = portable_config_append(diagnostics, 'schema', ...
                'CONFIG_SCHEMA_INVALID', [path, {'capabilities'}], ...
                'capabilities must be an array');
        else
            seen = {};
            for cap_index = 1:numel(capabilities)
                capability = capabilities{cap_index};
                valid = ischar(capability) && ...
                    any(strcmp({'tools.list', 'tools.call', 'tools.read'}, capability)) && ...
                    ~any(strcmp(seen, capability));
                if ~valid
                    diagnostics = portable_config_append(diagnostics, 'schema', ...
                        'CONFIG_SCHEMA_INVALID', ...
                        [path, {'capabilities', num2str(cap_index - 1)}], ...
                        'unsupported or duplicate MCP capability');
                else
                    seen{end + 1} = capability;
                end
            end
        end
    end
end
end

function diagnostics = unknown(diagnostics, value, allowed, path)
if ~isstruct(value)
    return;
end
fields = fieldnames(value);
for index = 1:numel(fields)
    if ~any(strcmp(allowed, fields{index}))
        diagnostics = portable_config_append(diagnostics, 'schema', ...
            'CONFIG_SCHEMA_INVALID', [path, {fields{index}}], 'unknown field');
    end
end
end

function diagnostics = required_string(diagnostics, value, name, path, message)
valid = isfield(value, name) && portable_config_nonempty(value.(name));
if ~valid
    diagnostics = portable_config_append(diagnostics, 'schema', ...
        'CONFIG_SCHEMA_INVALID', path, message);
end
end

function tf = portable_int(value)
tf = isnumeric(value) && isscalar(value) && ~islogical(value) && ...
    value == fix(value) && value >= 1 && value <= 2147483647;
end

function tf = matches(pattern, value)
tf = ischar(value) && ~isempty(regexp(value, pattern, 'once'));
end
