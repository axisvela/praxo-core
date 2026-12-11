classdef portable_config
    methods (Static)
        function diagnostics = validate(data, allow_no_policy)
            if nargin < 2
                allow_no_policy = false;
            end
            try
                [document, status] = portable_config.parse_document(data);
            catch error
                diagnostics = portable_config.parse_diagnostic(error.identifier);
                return;
            end
            diagnostics = portable_config.schema(document);
            if status.null
                diagnostics = portable_config.append(diagnostics, 'schema',
                    'CONFIG_SCHEMA_INVALID', {}, 'null is not a supported value');
            end
            diagnostics = [diagnostics, portable_config.semantics(document, allow_no_policy)];
            if numel(diagnostics) > 1
                keys = cell(1, numel(diagnostics));
                for index = 1:numel(diagnostics)
                    keys{index} = sprintf('%d|%s|%s', ...
                        portable_config.stage_order(diagnostics(index).stage), ...
                        strjoin(diagnostics(index).path, '.'), ...
                        diagnostics(index).code);
                end
                [~, order] = sort(keys);
                diagnostics = diagnostics(order);
            end
        end

        function diagnostics = validate_file(path, allow_no_policy)
            if nargin < 2
                allow_no_policy = false;
            end
            diagnostics = portable_config.validate(fileread(path), allow_no_policy);
        end

        function result = load(data, bindings, allow_no_policy, max_steps_ceiling)
            if nargin < 3
                allow_no_policy = false;
            end
            if nargin < 4
                max_steps_ceiling = [];
            end
            diagnostics = portable_config.validate(data, allow_no_policy);
            if ~isempty(diagnostics)
                result = struct();
                result.ok = false;
                result.diagnostics = diagnostics;
                return;
            end
            [document, ~] = portable_config.parse_document(data);
            result = portable_config.assemble(document, bindings, ...
                allow_no_policy, max_steps_ceiling);
        end
    end

    methods (Static, Access = private)
        function diagnostics = parse_diagnostic(identifier)
            code = 'CONFIG_JSON_INVALID';
            if strcmp(identifier, 'portable:utf8')
                code = 'CONFIG_JSON_INVALID_UTF8';
            elseif strcmp(identifier, 'portable:duplicate')
                code = 'CONFIG_JSON_DUPLICATE_KEY';
            elseif strcmp(identifier, 'portable:trailing')
                code = 'CONFIG_JSON_TRAILING';
            elseif strcmp(identifier, 'portable:not_object')
                code = 'CONFIG_JSON_NOT_OBJECT';
            end
            diagnostics = portable_config.diagnostic('parse', code, {}, 'invalid configuration');
        end

        function item = diagnostic(stage, code, path, message)
            item = struct();
            item.stage = stage;
            item.code = code;
            item.path = path;
            item.message = message;
        end

        function out = append(out, stage, code, path, message)
            item = portable_config.diagnostic(stage, code, path, message);
            if isempty(out)
                out = item;
            else
                out(end + 1) = item;
            end
        end

        function order = stage_order(stage)
            table = {'parse', 'schema', 'semantics', 'binding', 'run'};
            order = find(strcmp(table, stage), 1) - 1;
            if isempty(order)
                order = 4;
            end
        end

        function tf = valid_utf8(data)
            try
                native2unicode(uint8(data), 'UTF-8');
                tf = true;
            catch
                tf = false;
            end
        end

        function status = scan(data)
            status = struct('duplicate', false, 'trailing', false, 'null', false);
            n = numel(data);
            index = 1;
            stack = {};
            finished = false;
            while index <= n
                ch = data(index);
                if finished
                    if ~portable_config.isspace_char(ch)
                        status.trailing = true;
                        return;
                    end
                    index = index + 1;
                    continue;
                end
                if ch == '"'
                    start = index;
                    finish = index + 1;
                    while finish <= n
                        current = data(finish);
                        if current == '\'
                            finish = finish + 2;
                            continue;
                        end
                        if current == '"'
                            break;
                        end
                        finish = finish + 1;
                    end
                    if finish > n
                        return;
                    end
                    raw = data(start:finish);
                    try
                        key = jsondecode(raw);
                    catch
                        return;
                    end
                    index = finish + 1;
                    if ~isempty(stack)
                        top = stack{end};
                        if top.object && top.expect
                            lookahead = index;
                            while lookahead <= n && portable_config.isspace_char(data(lookahead))
                                lookahead = lookahead + 1;
                            end
                            if lookahead <= n && data(lookahead) == ':'
                                if any(strcmp(top.keys, key))
                                    status.duplicate = true;
                                    return;
                                end
                                top.keys{end + 1} = key;
                                top.expect = false;
                                stack{end} = top;
                            end
                        end
                    end
                    continue;
                end
                if ch == 'n' && index + 3 <= n && strcmp(data(index:index + 3), 'null')
                    status.null = true;
                    index = index + 4;
                    continue;
                end
                if ch == '{'
                    context = struct();
                    context.object = true;
                    context.keys = {};
                    context.expect = true;
                    stack{end + 1} = context;
                elseif ch == '['
                    context = struct();
                    context.object = false;
                    context.keys = {};
                    context.expect = false;
                    stack{end + 1} = context;
                elseif ch == '}' || ch == ']'
                    if ~isempty(stack)
                        stack(end) = [];
                    end
                    if isempty(stack)
                        finished = true;
                    end
                elseif ch == ',' && ~isempty(stack) && stack{end}.object
                    top = stack{end};
                    top.expect = true;
                    stack{end} = top;
                end
                index = index + 1;
            end
        end

        function [document, status] = parse_document(data)
            if ~portable_config.valid_utf8(data)
                error('portable:utf8', 'invalid UTF-8');
            end
            status = portable_config.scan(data);
            if status.duplicate
                error('portable:duplicate', 'duplicate key');
            end
            if status.trailing
                error('portable:trailing', 'trailing data');
            end
            try
                document = jsondecode(data);
            catch
                error('portable:invalid', 'invalid JSON');
            end
            if portable_config.has_nonfinite(document)
                error('portable:invalid', 'non-finite numbers');
            end
            if ~isstruct(document)
                error('portable:not_object', 'not an object');
            end
        end

        function diagnostics = schema(document)
            diagnostics = [];
            diagnostics = portable_config.unknown(diagnostics, document, ...
                {'apiVersion', 'contractVersion', 'agent', 'extensions'}, {});
            if ~isfield(document, 'apiVersion') || ~strcmp(document.apiVersion, 'praxo.config/v1')
                diagnostics = portable_config.append(diagnostics, 'schema', ...
                    'CONFIG_SCHEMA_INVALID', {'apiVersion'}, 'unsupported apiVersion');
            end
            if ~isfield(document, 'contractVersion') || ~portable_config.matches( ...
                    '^[0-9]+\.[0-9]+\.[0-9]+$', document.contractVersion)
                diagnostics = portable_config.append(diagnostics, 'schema', ...
                    'CONFIG_SCHEMA_INVALID', {'contractVersion'}, ...
                    'contractVersion must be a semantic version');
            end
            if ~isfield(document, 'agent') || ~isstruct(document.agent)
                diagnostics = portable_config.append(diagnostics, 'schema', ...
                    'CONFIG_SCHEMA_INVALID', {'agent'}, 'agent is required');
                return;
            end
            agent = document.agent;
            diagnostics = portable_config.unknown(diagnostics, agent, ...
                {'model', 'governance', 'tools', 'limits', 'requirements'}, {'agent'});
            diagnostics = portable_config.model_schema(diagnostics, agent);
            diagnostics = portable_config.governance_schema(diagnostics, agent);
            diagnostics = portable_config.tools_schema(diagnostics, agent);
            diagnostics = portable_config.limits_schema(diagnostics, agent);
            diagnostics = portable_config.requirements_schema(diagnostics, agent);
            diagnostics = portable_config.extensions_schema(diagnostics, document);
        end

        function diagnostics = model_schema(diagnostics, agent)
            if ~isfield(agent, 'model') || ~isstruct(agent.model)
                diagnostics = portable_config.append(diagnostics, 'schema', ...
                    'CONFIG_SCHEMA_INVALID', {'agent', 'model'}, 'model is required');
                return;
            end
            model = agent.model;
            diagnostics = portable_config.unknown(diagnostics, model, ...
                {'adapter', 'model', 'baseUrl', 'credentials', 'timeoutMs'}, ...
                {'agent', 'model'});
            diagnostics = portable_config.required_string(diagnostics, model, ...
                'adapter', {'agent', 'model', 'adapter'}, 'adapter is required');
            diagnostics = portable_config.required_string(diagnostics, model, ...
                'model', {'agent', 'model', 'model'}, 'model is required');
            if isfield(model, 'baseUrl')
                value = model.baseUrl;
                if ~portable_config.nonempty(value) || ...
                        ~(strncmp(value, 'http://', 7) || strncmp(value, 'https://', 8))
                    diagnostics = portable_config.append(diagnostics, 'schema', ...
                        'CONFIG_SCHEMA_INVALID', {'agent', 'model', 'baseUrl'}, ...
                        'baseUrl must be an HTTP(S) URL');
                end
            end
            if isfield(model, 'credentials')
                if ~isstruct(model.credentials)
                    diagnostics = portable_config.append(diagnostics, 'schema', ...
                        'CONFIG_SCHEMA_INVALID', {'agent', 'model', 'credentials'}, ...
                        'credentials must be an object');
                else
                    credentials = model.credentials;
                    diagnostics = portable_config.unknown(diagnostics, credentials, ...
                        {'apiKeyEnv'}, {'agent', 'model', 'credentials'});
                    env = '';
                    if isfield(credentials, 'apiKeyEnv')
                        env = credentials.apiKeyEnv;
                    end
                    if ~portable_config.matches('^[A-Za-z_][A-Za-z0-9_]*$', env)
                        diagnostics = portable_config.append(diagnostics, 'schema', ...
                            'CONFIG_SCHEMA_INVALID', ...
                            {'agent', 'model', 'credentials', 'apiKeyEnv'}, ...
                            'apiKeyEnv must be an environment variable name');
                    end
                end
            end
            if isfield(model, 'timeoutMs') && ~portable_config.portable_int(model.timeoutMs)
                diagnostics = portable_config.append(diagnostics, 'schema', ...
                    'CONFIG_SCHEMA_INVALID', {'agent', 'model', 'timeoutMs'}, ...
                    'timeoutMs is outside the portable range');
            end
        end

        function diagnostics = governance_schema(diagnostics, agent)
            if ~isfield(agent, 'governance') || ~isstruct(agent.governance)
                diagnostics = portable_config.append(diagnostics, 'schema', ...
                    'CONFIG_SCHEMA_INVALID', {'agent', 'governance'}, ...
                    'governance is required');
                return;
            end
            governance = agent.governance;
            diagnostics = portable_config.unknown(diagnostics, governance, ...
                {'policy', 'toolScope'}, {'agent', 'governance'});
            if isfield(governance, 'policy')
                if ~isstruct(governance.policy)
                    diagnostics = portable_config.append(diagnostics, 'schema', ...
                        'CONFIG_SCHEMA_INVALID', {'agent', 'governance', 'policy'}, ...
                        'policy must be an object');
                else
                    policy = governance.policy;
                    diagnostics = portable_config.unknown(diagnostics, policy, ...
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
                        if ~portable_config.nonempty(binding)
                            diagnostics = portable_config.append(diagnostics, 'schema', ...
                                'CONFIG_SCHEMA_INVALID', ...
                                {'agent', 'governance', 'policy', 'binding'}, ...
                                'required policy needs a binding');
                        end
                    elseif strcmp(mode, 'none')
                        if portable_config.nonempty(binding)
                            diagnostics = portable_config.append(diagnostics, 'schema', ...
                                'CONFIG_SCHEMA_INVALID', ...
                                {'agent', 'governance', 'policy', 'binding'}, ...
                                'no-policy mode must not set a binding');
                        end
                    else
                        diagnostics = portable_config.append(diagnostics, 'schema', ...
                            'CONFIG_SCHEMA_INVALID', ...
                            {'agent', 'governance', 'policy', 'mode'}, ...
                            'unsupported policy mode');
                    end
                end
            end
            if ~isfield(governance, 'toolScope') || ~isstruct(governance.toolScope)
                diagnostics = portable_config.append(diagnostics, 'schema', ...
                    'CONFIG_SCHEMA_INVALID', {'agent', 'governance', 'toolScope'}, ...
                    'toolScope is required');
                return;
            end
            scope = governance.toolScope;
            diagnostics = portable_config.unknown(diagnostics, scope, ...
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
                    diagnostics = portable_config.append(diagnostics, 'schema', ...
                        'CONFIG_SCHEMA_INVALID', ...
                        {'agent', 'governance', 'toolScope', 'names'}, ...
                        'names are not valid for this scope mode');
                end
            elseif strcmp(mode, 'named')
                valid = iscell(names) && ~isempty(names);
                if valid
                    for name_index = 1:numel(names)
                        if ~portable_config.nonempty(names{name_index})
                            valid = false;
                            break;
                        end
                    end
                end
                if valid
                    valid = numel(unique(names)) == numel(names);
                end
                if ~valid
                    diagnostics = portable_config.append(diagnostics, 'schema', ...
                        'CONFIG_SCHEMA_INVALID', ...
                        {'agent', 'governance', 'toolScope', 'names'}, ...
                        'named scope needs non-empty unique names');
                end
            else
                diagnostics = portable_config.append(diagnostics, 'schema', ...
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
                diagnostics = portable_config.append(diagnostics, 'schema', ...
                    'CONFIG_SCHEMA_INVALID', {'agent', 'tools'}, ...
                    'tools must be an array');
                return;
            end
            for index = 1:numel(tools)
                path = {'agent', 'tools', num2str(index - 1)};
                if ~isstruct(tools{index})
                    diagnostics = portable_config.append(diagnostics, 'schema', ...
                        'CONFIG_SCHEMA_INVALID', path, 'tool entry must be an object');
                    continue;
                end
                item = tools{index};
                diagnostics = portable_config.unknown(diagnostics, item, ...
                    {'name', 'binding'}, path);
                diagnostics = portable_config.required_string(diagnostics, item, ...
                    'name', [path, {'name'}], 'tool name is required');
                diagnostics = portable_config.required_string(diagnostics, item, ...
                    'binding', [path, {'binding'}], 'tool binding is required');
            end
        end

        function diagnostics = limits_schema(diagnostics, agent)
            if ~isfield(agent, 'limits')
                return;
            end
            limits = agent.limits;
            if ~isstruct(limits)
                diagnostics = portable_config.append(diagnostics, 'schema', ...
                    'CONFIG_SCHEMA_INVALID', {'agent', 'limits'}, ...
                    'limits must be an object');
                return;
            end
            diagnostics = portable_config.unknown(diagnostics, limits, ...
                {'maxSteps'}, {'agent', 'limits'});
            if isfield(limits, 'maxSteps') && ~portable_config.portable_int(limits.maxSteps)
                diagnostics = portable_config.append(diagnostics, 'schema', ...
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
                diagnostics = portable_config.append(diagnostics, 'schema', ...
                    'CONFIG_SCHEMA_INVALID', {'agent', 'requirements'}, ...
                    'requirements must be an array');
                return;
            end
            seen = {};
            for index = 1:numel(requirements)
                path = {'agent', 'requirements', num2str(index - 1)};
                requirement = requirements{index};
                if ~portable_config.matches('^[a-z0-9][a-z0-9.\-]*$', requirement)
                    diagnostics = portable_config.append(diagnostics, 'schema', ...
                        'CONFIG_SCHEMA_INVALID', path, 'invalid capability identifier');
                    continue;
                end
                if any(strcmp(seen, requirement))
                    diagnostics = portable_config.append(diagnostics, 'schema', ...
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
                diagnostics = portable_config.append(diagnostics, 'schema', ...
                    'CONFIG_SCHEMA_INVALID', {'extensions'}, ...
                    'extensions must be an array');
                return;
            end
            for index = 1:numel(extensions)
                path = {'extensions', num2str(index - 1)};
                if ~isstruct(extensions{index})
                    diagnostics = portable_config.append(diagnostics, 'schema', ...
                        'CONFIG_SCHEMA_INVALID', path, 'extension entry must be an object');
                    continue;
                end
                item = extensions{index};
                diagnostics = portable_config.unknown(diagnostics, item, ...
                    {'id', 'required', 'config'}, path);
                id = '';
                if isfield(item, 'id')
                    id = item.id;
                end
                if ~portable_config.matches( ...
                        '^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.[v][0-9]+$', id)
                    diagnostics = portable_config.append(diagnostics, 'schema', ...
                        'CONFIG_SCHEMA_INVALID', [path, {'id'}], ...
                        'extension id must be a versioned stable identifier');
                end
                if isfield(item, 'required') && ~islogical(item.required)
                    diagnostics = portable_config.append(diagnostics, 'schema', ...
                        'CONFIG_SCHEMA_INVALID', [path, {'required'}], ...
                        'required must be a boolean');
                end
                if isfield(item, 'config') && ~isstruct(item.config)
                    diagnostics = portable_config.append(diagnostics, 'schema', ...
                        'CONFIG_SCHEMA_INVALID', [path, {'config'}], ...
                        'extension config must be a JSON object');
                end
            end
        end

        function diagnostics = semantics(document, allow_no_policy)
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
                diagnostics = portable_config.append(diagnostics, 'semantics', ...
                    'CONFIG_POLICY_REQUIRED', {'agent', 'governance', 'policy'}, ...
                    'policy must be explicitly configured or explicitly opted out');
            else
                policy = governance.policy;
                if isfield(policy, 'mode') && strcmp(policy.mode, 'none') && ~allow_no_policy
                    diagnostics = portable_config.append(diagnostics, 'semantics', ...
                        'CONFIG_POLICY_NOT_PERMITTED', ...
                        {'agent', 'governance', 'policy', 'mode'}, ...
                        'no-policy mode requires a trusted host opt-in');
                end
                if isfield(policy, 'binding') && ...
                        portable_config.nonempty(policy.binding) && ...
                        ~portable_config.binding_safe(policy.binding)
                    diagnostics = portable_config.append(diagnostics, 'semantics', ...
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
                    if isfield(item, 'name') && portable_config.nonempty(item.name)
                        declared{end + 1} = item.name;
                    end
                    if isfield(item, 'binding') && ...
                            portable_config.nonempty(item.binding) && ...
                            ~portable_config.binding_safe(item.binding)
                        diagnostics = portable_config.append(diagnostics, 'semantics', ...
                            'CONFIG_BINDING_INVALID', ...
                            {'agent', 'tools', num2str(index - 1), 'binding'}, ...
                            'binding must be a stable identifier, not a URL or path');
                    end
                end
                if numel(unique(declared)) ~= numel(declared)
                    diagnostics = portable_config.append(diagnostics, 'semantics', ...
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
                        diagnostics = portable_config.append(diagnostics, 'semantics', ...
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
                    if isstruct(item) && isfield(item, 'id') && portable_config.nonempty(item.id)
                        ids{end + 1} = item.id;
                    end
                end
            end
            if numel(unique(ids)) ~= numel(ids)
                diagnostics = portable_config.append(diagnostics, 'semantics', ...
                    'CONFIG_DUPLICATE_EXTENSION', {'extensions'}, 'duplicate extension id');
            end
        end

        function result = assemble(document, bindings, allow_no_policy, max_steps_ceiling)
            agent_spec = document.agent;
            extensions = {};
            skipped = {};
            requirements = {};
            if isfield(agent_spec, 'requirements')
                requirements = agent_spec.requirements;
            end
            for index = 1:numel(requirements)
                if ~bindings.supportsCapability(requirements{index})
                    result = portable_config.failure('CONFIG_CAPABILITY_UNSUPPORTED', ...
                        {'agent', 'requirements'}, ...
                        'mandatory capability is not supported by the selected implementation');
                    return;
                end
            end
            extension_specs = {};
            if isfield(document, 'extensions')
                extension_specs = document.extensions;
                if isstruct(extension_specs)
                    extension_specs = num2cell(extension_specs);
                end
            end
            for index = 1:numel(extension_specs)
                item = extension_specs{index};
                id = item.id;
                required = true;
                if isfield(item, 'required')
                    required = item.required;
                end
                if ~bindings.supportsExtension(id)
                    if required
                        result = portable_config.failure('CONFIG_EXTENSION_UNSUPPORTED', ...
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
                try
                    bindings.extension(id, config);
                catch
                    result = portable_config.failure('CONFIG_EXTENSION_UNRESOLVED', ...
                        {'extensions'}, 'extension binding is not supplied by the host');
                    return;
                end
                extensions{end + 1} = id;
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
                        result = portable_config.failure('CONFIG_BINDING_UNRESOLVED', ...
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
                    result = portable_config.failure('CONFIG_BINDING_UNRESOLVED', ...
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
                    result = portable_config.failure('CONFIG_LIMIT_EXCEEDS_CEILING', ...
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
            result = struct();
            result.ok = true;
            result.agent = agent;
            result.extensions = extensions;
            result.skippedExtensions = skipped;
        end

        function result = failure(code, path, message)
            result = struct();
            result.ok = false;
            result.diagnostics = portable_config.diagnostic('semantics', code, path, message);
        end

        function diagnostics = unknown(diagnostics, value, allowed, path)
            if ~isstruct(value)
                return;
            end
            fields = fieldnames(value);
            for index = 1:numel(fields)
                if ~any(strcmp(allowed, fields{index}))
                    diagnostics = portable_config.append(diagnostics, 'schema', ...
                        'CONFIG_SCHEMA_INVALID', [path, {fields{index}}], 'unknown field');
                end
            end
        end

        function diagnostics = required_string(diagnostics, value, name, path, message)
            valid = isfield(value, name) && portable_config.nonempty(value.(name));
            if ~valid
                diagnostics = portable_config.append(diagnostics, 'schema', ...
                    'CONFIG_SCHEMA_INVALID', path, message);
            end
        end

        function tf = has_nonfinite(value)
            if isnumeric(value)
                tf = any(isnan(value(:))) || any(isinf(value(:)));
                return;
            end
            if isstruct(value)
                for element = 1:numel(value)
                    fields = fieldnames(value(element));
                    for index = 1:numel(fields)
                        if portable_config.has_nonfinite(value(element).(fields{index}))
                            tf = true;
                            return;
                        end
                    end
                end
                tf = false;
                return;
            end
            if iscell(value)
                for index = 1:numel(value)
                    if portable_config.has_nonfinite(value{index})
                        tf = true;
                        return;
                    end
                end
                tf = false;
                return;
            end
            tf = false;
        end

        function tf = nonempty(value)
            tf = ischar(value) && ~isempty(value);
        end

        function tf = portable_int(value)
            tf = isnumeric(value) && isscalar(value) && ~islogical(value) && ...
                value == fix(value) && value >= 1 && value <= 2147483647;
        end

        function tf = binding_safe(value)
            tf = portable_config.nonempty(value) && value(1) ~= '.' && ...
                isempty(strfind(value, '://')) && isempty(strfind(value, '/')) && ...
                isempty(strfind(value, '\')) && isempty(strfind(value, ' ')) && ...
                isempty(strfind(value, sprintf('\t'))) && ...
                isempty(strfind(value, sprintf('\n')));
        end

        function tf = matches(pattern, value)
            tf = ischar(value) && ~isempty(regexp(value, pattern, 'once'));
        end

        function tf = isspace_char(ch)
            tf = ch == ' ' || ch == sprintf('\t') || ch == sprintf('\n') || ch == sprintf('\r');
        end
    end
end
