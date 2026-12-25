function varargout = config_preflight(action, varargin)
switch action
    case 'mcp'
        [varargout{1}, varargout{2}, varargout{3}] = preflight_mcp(varargin{1}, varargin{2}, varargin{3});
    case 'capabilities'
        varargout{1} = preflight_capabilities(varargin{1}, varargin{2});
    case 'extensions'
        [varargout{1}, varargout{2}, varargout{3}, varargout{4}] = ...
            preflight_extensions(varargin{1}, varargin{2}, varargin{3});
    case 'agent'
        [varargout{1}, varargout{2}] = preflight_agent(varargin{1}, varargin{2}, varargin{3});
    otherwise
        error('praxo:contract04', 'unknown config preflight action');
end
end

function [pending, report, failure] = preflight_mcp(document, bindings, report)
pending = {};
failure = [];
servers = {};
if has_field(document, 'mcpServers')
    servers = get_array(document, 'mcpServers');
end
for index = 1:numel(servers)
    item = servers{index};
    path = {'mcpServers', index - 1};
    id = get_string(item, 'id');
    binding_id = get_string(item, 'binding');
    required = true;
    if has_field(item, 'required')
        required = get_bool(item, 'required');
    end
    absent = false;
    plan = [];
    if has_function(bindings, 'mcpPlan')
        try
            plan = bindings.mcpPlan(id, binding_id);
        catch
            failure = praxo.contract04.diag('binding', 'CONFIG_BINDING_UNRESOLVED', ...
                path, 'MCP server binding is not supplied by the host');
            return;
        end
        if isempty(plan)
            absent = true;
        end
    elseif has_function(bindings, 'mcpServer')
        try
            instance = bindings.mcpServer(id, binding_id);
        catch
            failure = praxo.contract04.diag('binding', 'CONFIG_BINDING_UNRESOLVED', ...
                path, 'MCP server binding is not supplied by the host');
            return;
        end
        if isempty(instance)
            absent = true;
        else
            plan = struct('binding', instance);
        end
    else
        absent = true;
    end
    if absent
        if required
            failure = praxo.contract04.diag('binding', 'CONFIG_BINDING_UNRESOLVED', ...
                path, 'MCP server binding is not supplied by the host');
            return;
        end
        report.skippedMcpServers{end + 1} = id;
        continue;
    end
    if ~isstruct(plan) || ~isscalar(plan)
        failure = praxo.contract04.diag('binding', 'CONFIG_BINDING_UNRESOLVED', ...
            path, 'MCP server binding is not supplied by the host');
        return;
    end
    instance = plan;
    if isfield(plan, 'binding') && isstruct(plan.binding)
        instance = plan.binding;
    end
    valid = isstruct(instance) && isscalar(instance) && ...
        isfield(instance, 'id') && ischar(instance.id) && ...
        strcmp(instance.id, id) && isfield(instance, 'binding') && ...
        ischar(instance.binding) && strcmp(instance.binding, binding_id);
    if ~valid
        failure = praxo.contract04.diag('binding', 'CONFIG_BINDING_UNRESOLVED', ...
            path, 'MCP server binding identity does not match');
        return;
    end
    requested = {};
    if has_field(item, 'capabilities')
        requested = get_array(item, 'capabilities');
    end
    offered = {};
    if isfield(instance, 'capabilities')
        offered = caps_to_cell(instance.capabilities);
    end
    for cap_index = 1:numel(requested)
        cap = requested{cap_index};
        if ~is_kind(cap, 'string') || ~any(strcmp(offered, cap.value))
            failure = praxo.contract04.diag('binding', 'CONFIG_BINDING_UNRESOLVED', ...
                [path, {'capabilities'}], 'MCP server capability is not supplied by the host');
            return;
        end
    end
    borrowed = false;
    if isfield(plan, 'borrowed') && islogical(plan.borrowed) && isscalar(plan.borrowed)
        borrowed = plan.borrowed;
    end
    open_fn = [];
    if isfield(plan, 'open') && ~isempty(plan.open)
        if ~isa(plan.open, 'function_handle')
            failure = praxo.contract04.diag('binding', 'CONFIG_BINDING_UNRESOLVED', ...
                path, 'MCP server open plan is invalid');
            return;
        end
        open_fn = plan.open;
    end
    pending{end + 1} = struct('path', {path}, 'id', id, ...
        'open', open_fn, 'borrowed', borrowed);
    report.mcpServers{end + 1} = id;
end
end

function failure = preflight_capabilities(agent_spec, bindings)
failure = [];
requirements = {};
if has_field(agent_spec, 'requirements')
    requirements = get_array(agent_spec, 'requirements');
end
for index = 1:numel(requirements)
    item = requirements{index};
    if ~is_kind(item, 'string')
        continue;
    end
    id = item.value;
    supported = false;
    if has_function(bindings, 'supportsCapability')
        try
            supported = logical(bindings.supportsCapability(id));
        catch
            supported = false;
        end
    elseif isstruct(bindings) && isfield(bindings, 'capabilities')
        supported = any(strcmp(caps_to_cell(bindings.capabilities), id));
    end
    if ~supported
        failure = praxo.contract04.diag('semantics', ...
            'CONFIG_CAPABILITY_UNSUPPORTED', {'agent', 'requirements'}, ...
            'mandatory capability is not supported by the selected implementation');
        return;
    end
end
end

function [pending, installer, report, failure] = preflight_extensions(document, bindings, report)
pending = {};
installer = [];
failure = [];
extensions = {};
if has_field(document, 'extensions')
    extensions = get_array(document, 'extensions');
end
if isempty(extensions)
    return;
end
if isstruct(bindings) && isfield(bindings, 'extensionInstaller') && ...
        ~isempty(bindings.extensionInstaller)
    installer = bindings.extensionInstaller;
    methods = {'plan', 'verify', 'install', 'activate', 'cleanup'};
    valid = isstruct(installer) && isscalar(installer);
    if valid
        for index = 1:numel(methods)
            if ~isfield(installer, methods{index}) || ...
                    ~isa(installer.(methods{index}), 'function_handle')
                valid = false;
                break;
            end
        end
    end
    if ~valid
        failure = praxo.contract04.diag('binding', ...
            'CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED', {'extensions'}, ...
            'extension lifecycle installer is incomplete');
        return;
    end
    for index = 1:numel(extensions)
        item = extensions{index};
        id = get_string(item, 'id');
        required = true;
        if has_field(item, 'required')
            required = get_bool(item, 'required');
        end
        config = empty_object();
        if has_field(item, 'config')
            config = get_node(item, 'config');
        end
        plan_failed = false;
        try
            plan = installer.plan(id, config);
        catch
            plan_failed = true;
            plan = [];
        end
        if plan_failed || isempty(plan)
            if required
                failure = praxo.contract04.diag('semantics', ...
                    'CONFIG_EXTENSION_UNSUPPORTED', {'extensions'}, ...
                    'required extension is not supported by the selected implementation');
                return;
            end
            report.skippedExtensions{end + 1} = id;
            continue;
        end
        valid_plan = isstruct(plan) && isscalar(plan) && isfield(plan, 'id') && ...
            ischar(plan.id) && strcmp(plan.id, id);
        if ~valid_plan
            failure = praxo.contract04.diag('binding', ...
                'CONFIG_EXTENSION_UNRESOLVED', {'extensions'}, ...
                'extension plan does not match the declaration');
            return;
        end
        try
            verified = installer.verify(plan);
        catch
            verified = false;
        end
        if isequal(verified, false)
            failure = praxo.contract04.diag('binding', ...
                'CONFIG_EXTENSION_UNRESOLVED', {'extensions'}, ...
                'extension verification failed');
            return;
        end
        pending{end + 1} = struct('id', id, 'plan', plan, ...
            'config', config, 'legacy', false);
    end
    return;
end
for index = 1:numel(extensions)
    item = extensions{index};
    id = get_string(item, 'id');
    required = true;
    if has_field(item, 'required')
        required = get_bool(item, 'required');
    end
    config = empty_object();
    if has_field(item, 'config')
        config = get_node(item, 'config');
    end
    supported = false;
    if has_function(bindings, 'supportsExtension')
        try
            supported = logical(bindings.supportsExtension(id));
        catch
            supported = false;
        end
    end
    if ~supported
        if required
            failure = praxo.contract04.diag('semantics', ...
                'CONFIG_EXTENSION_UNSUPPORTED', {'extensions'}, ...
                'required extension is not supported by the selected implementation');
            return;
        end
        report.skippedExtensions{end + 1} = id;
        continue;
    end
    if ~has_function(bindings, 'extension')
        failure = praxo.contract04.diag('binding', ...
            'CONFIG_EXTENSION_UNRESOLVED', {'extensions'}, ...
            'extension activation is not supplied by the host');
        return;
    end
    pending{end + 1} = struct('id', id, 'plan', [], ...
        'config', config, 'legacy', true);
end
end

function [spec, failure] = preflight_agent(agent_spec, bindings, limit)
spec = struct();
failure = [];
model_spec = get_node(agent_spec, 'model');
adapter = get_string(model_spec, 'adapter');
model_name = get_string(model_spec, 'model');
if ~has_function(bindings, 'model')
    failure = praxo.contract04.diag('binding', 'CONFIG_BINDING_UNRESOLVED', ...
        {'agent', 'model'}, 'model binding is not supplied by the host');
    return;
end
try
    model = bindings.model(adapter, model_name);
catch
    model = [];
end
if isempty(model) || ~isa(model, 'function_handle')
    failure = praxo.contract04.diag('binding', 'CONFIG_BINDING_UNRESOLVED', ...
        {'agent', 'model'}, 'model binding is not supplied by the host');
    return;
end
tools = {};
declared = {};
if has_field(agent_spec, 'tools')
    declared_tools = get_array(agent_spec, 'tools');
    for index = 1:numel(declared_tools)
        item = declared_tools{index};
        name = get_string(item, 'name');
        binding_id = get_string(item, 'binding');
        tool = [];
        if has_function(bindings, 'tool')
            try
                tool = bindings.tool(name, binding_id);
            catch
                tool = [];
            end
        end
        valid = isstruct(tool) && isscalar(tool) && isfield(tool, 'name') && ...
            ischar(tool.name) && strcmp(tool.name, name) && ...
            isfield(tool, 'invoke') && isa(tool.invoke, 'function_handle');
        if ~valid
            failure = praxo.contract04.diag('binding', 'CONFIG_BINDING_UNRESOLVED', ...
                {'agent', 'tools'}, 'declared tool binding is not supplied by the host');
            return;
        end
        tools{end + 1} = tool;
        declared{end + 1} = name;
    end
end
governance = get_node(agent_spec, 'governance');
policy_spec = get_node(governance, 'policy');
mode = get_string(policy_spec, 'mode');
policy = [];
allow_agent = false;
if strcmp(mode, 'required')
    binding_id = get_string(policy_spec, 'binding');
    policy = binding_policy(bindings, binding_id);
    if isempty(policy)
        failure = praxo.contract04.diag('binding', 'CONFIG_BINDING_UNRESOLVED', ...
            {'agent', 'governance', 'policy'}, ...
            'policy binding is not supplied by the host');
        return;
    end
elseif strcmp(mode, 'none')
    allow_agent = true;
end
scope = {};
scope_spec = get_node(governance, 'toolScope');
scope_mode = get_string(scope_spec, 'mode');
if strcmp(scope_mode, 'named')
    names = get_array(scope_spec, 'names');
    scope = cell(1, numel(names));
    for index = 1:numel(names)
        scope{index} = names{index}.value;
    end
elseif strcmp(scope_mode, 'all-registered')
    scope = declared;
end
spec.model = model;
spec.tools = tools;
spec.policy = policy;
spec.scope = scope;
spec.allowNoPolicy = allow_agent;
spec.maxSteps = limit;
end

function policy = binding_policy(bindings, binding_id)
policy = [];
if ~has_function(bindings, 'policy')
    return;
end
try
    candidate = bindings.policy(binding_id);
catch
    return;
end
if ~isempty(candidate) && isa(candidate, 'function_handle')
    policy = candidate;
end
end

function tf = has_function(subject, name)
tf = isstruct(subject) && isfield(subject, name) && ...
    isa(subject.(name), 'function_handle');
end

function values = caps_to_cell(value)
values = {};
if ischar(value)
    values = {value};
elseif iscell(value)
    for index = 1:numel(value)
        if ischar(value{index})
            values{end + 1} = value{index};
        end
    end
end
end

function [value, found] = get_field(subject, key)
[value, found] = praxo.contract04.node('field', subject, key);
end

function node = get_node(subject, key)
node = praxo.contract04.node('get', subject, key);
end

function tf = has_field(subject, key)
tf = praxo.contract04.node('has', subject, key);
end

function value = get_string(subject, key)
value = praxo.contract04.node('string', get_node(subject, key));
end

function value = get_bool(subject, key)
value = praxo.contract04.node('bool', get_node(subject, key));
end

function items = get_array(subject, key)
items = praxo.contract04.node('array', get_node(subject, key));
end

function tf = is_kind(subject, kind)
tf = isstruct(subject) && isscalar(subject) && isfield(subject, 'kind') && ...
    isfield(subject, 'value') && ischar(subject.kind) && strcmp(subject.kind, kind);
end

function node = empty_object()
node = praxo.contract04.node('empty_object');
end
