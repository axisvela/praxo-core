function node = delegation_node_make(model, scope_names, scope_tools, delegable, ...
    ceiling, policies, ledger, limits, parent, depth, node_id)
cancelled_flag = false;
child_sequence = 0;
node = struct();
node.id = node_id;
node.depth = depth;
node.parent = parent;
node.limits = limits;
node.ledger = ledger;
node.isCancelled = @is_cancelled;
node.cancel = @cancel;
node.child = @child;
node.authorize = @authorize;
node.prepareModel = @prepare_model;
node.prepareTool = @prepare_tool;
node.reserveNamed = @reserve_named;
node.call = @call_unit;
node.run = @run_agent;
node.usage = @usage;
node.scopeNames = @get_scope_names;
node.model = model;
node.modelDispatch = @dispatch_delegated_model;
node.toolDispatch = @dispatch_delegated_tool;
node.policyHook = @delegation_policy;
node.cancelCheck = @is_cancelled;

    function tf = is_cancelled()
        tf = cancelled_flag || (~isempty(parent) && parent.isCancelled());
    end

    function value = cancel()
        cancelled_flag = true;
        ledger.releaseCanceled();
        value = true;
    end

    function names = get_scope_names()
        names = scope_names;
    end

    function owner = owner_info()
        owner = struct('token', node_id, 'cancelledFn', @is_cancelled);
    end

    function tf = invoke_policy(hook, action)
        if isa(hook, 'function_handle')
            raw = hook(action);
        elseif isstruct(hook) && isscalar(hook) && isfield(hook, 'authorize') && ...
                isa(hook.authorize, 'function_handle')
            raw = hook.authorize(action);
        else
            fail('policy-error');
        end
        if islogical(raw) && isscalar(raw) && ~isempty(raw)
            tf = raw;
        elseif isstruct(raw) && isscalar(raw) && isfield(raw, 'allowed') && ...
                islogical(raw.allowed) && isscalar(raw.allowed) && ~isempty(raw.allowed)
            if isfield(raw, 'reason') && ~ischar(raw.reason)
                fail('policy-error');
            end
            tf = raw.allowed;
        else
            fail('policy-error');
        end
    end

    function value = authorize(action)
        if is_cancelled()
            fail('cancelled');
        end
        if strcmp(action.kind, 'tool.invoke') && ...
                ~any(strcmp(scope_names, action.toolName))
            fail('scope-denied');
        end
        for index = 1:numel(policies)
            owned = struct('kind', action.kind, 'sessionId', action.sessionId, ...
                'toolName', action.toolName, ...
                'arguments', copy_node(action.arguments));
            try
                allowed = invoke_policy(policies{index}, owned);
            catch caught
                reason = caught.message;
                if strncmp(caught.identifier, 'praxo:delegation', 17)
                    rethrow(caught);
                end
                if any(strcmp(reason, {'budget-denied', 'scope-denied', ...
                        'depth-denied', 'policy-denied', 'policy-error', ...
                        'cancelled', 'parent-denied', 'reset-denied', ...
                        'reservation-denied', 'unit-denied', 'input-denied'}))
                    fail(reason);
                end
                fail('policy-error');
            end
            if ~allowed
                fail('policy-denied');
            end
        end
        value = true;
    end

    function prepared = prepare_common(unit, tool_name, arguments, key, request, session_id)
        if ~ischar(unit) || ~any(strcmp({'modelCalls', 'toolCalls'}, unit))
            fail('unit-denied');
        end
        if strcmp(unit, 'toolCalls')
            if ~is_typed_object(arguments)
                fail('input-denied');
            end
            owned = copy_node(arguments);
            action = struct('kind', 'tool.invoke', 'sessionId', session_id, ...
                'toolName', tool_name, 'arguments', owned);
            authorize(action);
            authorize_fn = struct('node', node, 'action', action);
            tool_index = find(strcmp(scope_names, tool_name), 1);
            if isempty(tool_index)
                fail('scope-denied');
            end
            invoke_target = struct('handle', scope_tools{tool_index}.invoke, ...
                'argument', owned);
        else
            owned = [];
            action = struct('kind', 'model.generate', 'sessionId', session_id, ...
                'toolName', '', 'arguments', praxo.json_make_null());
            authorize(action);
            authorize_fn = struct('node', node, 'action', action);
            invoke_target = struct('handle', model, 'argument', request);
        end
        if isempty(key)
            reservation = ledger.reserve(owner_info(), unit);
        else
            reservation = ledger.reserveNamed(owner_info(), unit, key);
        end
        prepared = praxo.contract04.delegation_prepared(reservation, ...
            ledger, authorize_fn, invoke_target);
    end

    function prepared = prepare_model(request)
        prepared = prepare_common('modelCalls', '', [], '', request, 's1');
    end

    function prepared = prepare_tool(name, arguments, session_id)
        if nargin < 3 || isempty(session_id)
            session_id = 's1';
        end
        if nargin < 2 || isempty(arguments)
            arguments = empty_object();
        end
        prepared = prepare_common('toolCalls', name, arguments, '', [], session_id);
    end

    function prepared = reserve_named(unit, tool_name, arguments, key)
        if nargin < 3 || isempty(arguments)
            arguments = empty_object();
        end
        prepared = prepare_common(unit, tool_name, arguments, key, [], 's1');
    end

    function value = call_unit(unit, tool_name, arguments)
        if nargin < 3 || isempty(arguments)
            arguments = empty_object();
        end
        prepared = prepare_common(unit, tool_name, arguments, '', [], 's1');
        value = prepared.dispatch();
    end

    function child_node = child(requested, additional_policy)
        if nargin < 2
            additional_policy = [];
        end
        if is_cancelled()
            fail('cancelled');
        end
        if ~isempty(additional_policy) && ~policy_callable(additional_policy)
            fail('input-denied');
        end
        if depth >= limits.maxDepth
            fail('depth-denied');
        end
        if isempty(requested) && ~iscell(requested)
            requested = {};
        end
        if ~iscell(requested)
            fail('scope-denied');
        end
        child_names = {};
        child_tools = {};
        for index = 1:numel(requested)
            name = requested{index};
            if ~ischar(name)
                fail('scope-denied');
            end
            if ~any(strcmp(delegable, name)) || ~any(strcmp(ceiling, name)) || ...
                    ~any(strcmp(scope_names, name))
                fail('scope-denied');
            end
            if ~any(strcmp(child_names, name))
                child_names{end + 1} = name;
                tool_index = find(strcmp(scope_names, name), 1);
                child_tools{end + 1} = scope_tools{tool_index};
            end
        end
        reservation = ledger.reserve(owner_info(), 'childRuns');
        ledger.dispatch(reservation);
        next_policies = policies;
        if ~isempty(additional_policy)
            next_policies{end + 1} = additional_policy;
        end
        child_sequence = child_sequence + 1;
        child_id = sprintf('%s-c%d', node_id, child_sequence);
        child_node = praxo.contract04.delegation_node_make(model, child_names, child_tools, child_names, ...
            ceiling, next_policies, ledger, limits, node, depth + 1, child_id);
    end

    function value = dispatch_delegated_model(request)
        prepared = prepare_model(request);
        value = prepared.dispatch();
    end

    function value = dispatch_delegated_tool(name, arguments, session_id)
        prepared = prepare_tool(name, arguments, session_id);
        value = prepared.dispatch();
    end

    function decision = delegation_policy(action)
        try
            node.authorize(action);
            decision = struct('allowed', true, 'reason', 'ok');
        catch caught
            reason = caught.message;
            if strcmp(reason, 'policy-denied')
                decision = struct('allowed', false, 'reason', 'delegation policy denied');
            elseif strcmp(reason, 'cancelled')
                fail('cancelled');
            elseif strcmp(reason, 'scope-denied')
                error('praxo:AGENT_TOOL_NOT_ALLOWED', '%s', 'AGENT_TOOL_NOT_ALLOWED');
            elseif strcmp(reason, 'policy-error')
                error('praxo:POLICY_ERROR', '%s', 'policy backend unavailable');
            else
                rethrow(caught);
            end
        end
    end

    function result = run_agent(prompt, session_id)
        if nargin < 2 || isempty(session_id)
            session_id = 's1';
        end
        if is_cancelled()
            fail('cancelled');
        end
        names = sort(scope_names);
        wrapped = cell(1, numel(names));
        dispatch_tool = node.toolDispatch;
        for index = 1:numel(names)
            name = names{index};
            wrapped{index} = praxo.tool(name, name, ...
                @(arguments) dispatch_tool(name, arguments, session_id));
        end
        spec = struct();
        spec.model = node.modelDispatch;
        spec.tools = wrapped;
        spec.policy = node.policyHook;
        spec.scope = names;
        spec.allowNoPolicy = false;
        spec.maxSteps = 8;
        spec.cancellation = node.cancelCheck;
        spec.sessionId = session_id;
        agent = praxo.contract04.candidate_adapter(spec);
        result = agent.run(prompt, session_id);
        if ~result.ok
            if is_cancelled() || strcmp(result.errorCode, 'AGENT_CANCELLED')
                fail('cancelled');
            end
            fail(result.errorCode);
        end
    end

    function result = usage()
        result = ledger.usage();
    end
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
