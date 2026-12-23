function result = portable_config_assemble(document, bindings, allow_no_policy, max_steps_ceiling)
agent_spec = document.agent;
extensions = {};
skipped = {};
mcp_servers = {};
skipped_mcp = {};
requirements = {};
if isfield(agent_spec, 'requirements')
    requirements = agent_spec.requirements;
end
for index = 1:numel(requirements)
    if ~bindings.supportsCapability(requirements{index})
        result = failure('CONFIG_CAPABILITY_UNSUPPORTED', ...
            {'agent', 'requirements'}, ...
            'mandatory capability is not supported by the selected implementation');
        return;
    end
end
server_specs = {};
if isfield(document, 'mcpServers')
    server_specs = document.mcpServers;
    if isstruct(server_specs)
        server_specs = num2cell(server_specs);
    end
end
if iscell(server_specs)
    for index = 1:numel(server_specs)
        item = server_specs{index};
        identifier = item.id;
        server_binding = item.binding;
        required = true;
        if isfield(item, 'required')
            required = item.required;
        end
        instance = [];
        if isfield(bindings, 'mcpServer') && ~isempty(bindings.mcpServer)
            instance = bindings.mcpServer(identifier, server_binding);
        end
        matched = isstruct(instance) && ...
            isfield(instance, 'id') && ischar(instance.id) && ...
            strcmp(instance.id, identifier) && ...
            isfield(instance, 'binding') && ischar(instance.binding) && ...
            strcmp(instance.binding, server_binding);
        if ~matched
            if required
                result = binding_failure('CONFIG_BINDING_UNRESOLVED', ...
                    {'mcpServers', num2str(index - 1)}, ...
                    'MCP server binding is not supplied by the host');
                return;
            end
            skipped_mcp{end + 1} = identifier;
            continue;
        end
        missing = false;
        if isfield(item, 'capabilities')
            capabilities = item.capabilities;
            if ischar(capabilities)
                capabilities = {capabilities};
            end
            if isstruct(capabilities)
                capabilities = num2cell(capabilities);
            end
            available = {};
            if isfield(instance, 'capabilities')
                available = instance.capabilities;
                if ischar(available)
                    available = {available};
                end
            end
            if iscell(capabilities)
                for cap_index = 1:numel(capabilities)
                    if ~any(strcmp(available, capabilities{cap_index}))
                        missing = true;
                        break;
                    end
                end
            end
        end
        if missing
            if required
                result = binding_failure('CONFIG_BINDING_UNRESOLVED', ...
                    {'mcpServers', num2str(index - 1), 'capabilities'}, ...
                    'MCP server capability is not supplied by the host');
                return;
            end
            skipped_mcp{end + 1} = identifier;
            continue;
        end
        mcp_servers{end + 1} = identifier;
    end
end
extension_specs = {};
if isfield(document, 'extensions')
    extension_specs = document.extensions;
    if isstruct(extension_specs)
        extension_specs = num2cell(extension_specs);
    end
end
pending_ids = {};
pending_configs = {};
for index = 1:numel(extension_specs)
    item = extension_specs{index};
    id = item.id;
    required = true;
    if isfield(item, 'required')
        required = item.required;
    end
    if ~bindings.supportsExtension(id)
        if required
            result = failure('CONFIG_EXTENSION_UNSUPPORTED', ...
                {'extensions'}, ...
                'required extension is not supported by the selected implementation');
            return;
        end
        skipped{end + 1} = id;
        continue;
    end
    config = struct();
    if isfield(item, 'config')
        config = item.config;
    end
    pending_ids{end + 1} = id;
    pending_configs{end + 1} = config;
end
model_spec = agent_spec.model;
model = bindings.model(model_spec.adapter, model_spec.model);
tools = {};
if isfield(agent_spec, 'tools')
    specifications = agent_spec.tools;
    if isstruct(specifications)
        specifications = num2cell(specifications);
    end
    for index = 1:numel(specifications)
        item = specifications{index};
        tool = bindings.tool(item.name, item.binding);
        if ~strcmp(tool.name, item.name)
            result = failure('CONFIG_BINDING_UNRESOLVED', ...
                {'agent', 'tools'}, ...
                'declared tool binding is not supplied by the host');
            return;
        end
        tools{end + 1} = tool;
    end
end
governance = agent_spec.governance;
policy = [];
if isfield(governance, 'policy') && strcmp(governance.policy.mode, 'required')
    policy = bindings.policy(governance.policy.binding);
    if isempty(policy)
        result = failure('CONFIG_BINDING_UNRESOLVED', ...
            {'agent', 'governance', 'policy'}, ...
            'policy binding is not supplied by the host');
        return;
    end
end
options = praxo.agent_options(model);
options.tools = tools;
options.policy = policy;
if isfield(agent_spec, 'limits') && isfield(agent_spec.limits, 'maxSteps')
    limit = agent_spec.limits.maxSteps;
    if ~isempty(max_steps_ceiling) && limit > max_steps_ceiling
        result = failure('CONFIG_LIMIT_EXCEEDS_CEILING', ...
            {'agent', 'limits', 'maxSteps'}, ...
            'maxSteps exceeds the host ceiling');
        return;
    end
    options.maxSteps = limit;
end
scope_arguments = {};
mode = governance.toolScope.mode;
if strcmp(mode, 'none')
    scope_arguments = {'toolScope', {}};
elseif strcmp(mode, 'named')
    scope_arguments = {'toolScope', governance.toolScope.names};
else
    scope_arguments = {'allowAllRegisteredTools', true};
end
controls = praxo.execution_controls(scope_arguments{:}, ...
    'allowWithoutPolicy', allow_no_policy);
agent = praxo.candidate_agent(options, controls);
for index = 1:numel(pending_ids)
    try
        bindings.extension(pending_ids{index}, pending_configs{index});
    catch
        result = failure('CONFIG_EXTENSION_UNRESOLVED', ...
            {'extensions'}, 'extension binding is not supplied by the host');
        return;
    end
    extensions{end + 1} = pending_ids{index};
end
result = struct();
result.ok = true;
result.agent = agent;
result.extensions = extensions;
result.skippedExtensions = skipped;
result.mcpServers = mcp_servers;
result.skippedMcpServers = skipped_mcp;
end

function result = failure(code, path, message)
result = struct();
result.ok = false;
result.diagnostics = portable_config_diagnostic('semantics', code, path, message);
end

function result = binding_failure(code, path, message)
result = struct();
result.ok = false;
result.diagnostics = portable_config_diagnostic('binding', code, path, message);
end
