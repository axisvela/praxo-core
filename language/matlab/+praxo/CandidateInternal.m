classdef CandidateInternal
methods (Static)
    function [response, failure] = call_model(model, request, streaming, callback, middleware)
    response = [];
    failure = [];
    operation = 'model.generate';
    if ~isempty(streaming)
        operation = 'model.stream';
    end
    handler = @(req) praxo.CandidateInternal.base_generate(model, streaming, req, callback);
    if nargin >= 5 && ~isempty(middleware)
        try
            for i = numel(middleware):-1:1
                handler = middleware{i}(handler);
            end
        catch err
            failure = praxo.candidate_classify(err, 'middleware.invoke');
            return;
        end
    end
    try
        response = handler(request);
    catch err
        failure = praxo.candidate_classify(err, operation);
        return;
    end
    if ~isstruct(response) || ~isscalar(response) || ~isfield(response, 'content') || ...
            ~ischar(response.content)
        failure = praxo.CandidateInternal.boundary_failure('MODEL_RESPONSE', operation, []);
    end
    end

    function response = base_generate(model, streaming, request, callback)
    if ~isempty(streaming)
        response = streaming(request, callback);
    else
        response = model(request);
    end
    end

    function effective = prepare(source)
    if ~isstruct(source) || ~isscalar(source)
        praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
            'candidate: options required');
    end
    model = praxo.CandidateInternal.opt(source, 'model', []);
    if isempty(model)
        praxo.candidate_error('AGENT_MODEL_REQUIRED', 'run.validate', ...
            'candidate: model required');
    end
    if ~isa(model, 'function_handle')
        praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
            'candidate: model must be a function handle');
    end
    allow_no_policy = praxo.CandidateInternal.flag(source, 'allowNoPolicy');
    allow_all_tools = praxo.CandidateInternal.flag(source, 'allowAllTools');
    require_policy = praxo.CandidateInternal.flag(source, 'requirePolicy');
    require_tool_scope = praxo.CandidateInternal.flag(source, 'requireToolScope');
    if isfield(source, 'toolSnapshot')
        tools = source.toolSnapshot;
    else
        tools = praxo.CandidateInternal.opt(source, 'tools', {});
    end
    if ~iscell(tools)
        praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
            'candidate: tools must be a cell array');
    end
    policy = praxo.CandidateInternal.opt(source, 'policy', []);
    if ~isempty(policy) && ~isa(policy, 'function_handle')
        praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
            'candidate: policy must be a function handle');
    end
    for name = {'onInterruptDecision', 'onInterrupt', 'onDelta', 'onStream', 'onEvent', ...
            'streamingModel', 'cancellation', 'onToolResult', 'onBeforeComplete', 'cleanup'}
        handler = praxo.CandidateInternal.opt(source, name{1}, []);
        if ~isempty(handler) && ~isa(handler, 'function_handle')
            praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
                ['candidate: ' name{1} ' must be a function handle']);
        end
    end
    deadline_ms = praxo.CandidateInternal.opt(source, 'deadlineMs', []);
    if ~isempty(deadline_ms) && (~isnumeric(deadline_ms) || ~isreal(deadline_ms) || ...
            ~isscalar(deadline_ms) || ~isfinite(deadline_ms))
        praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
            'candidate: deadlineMs must be a finite number');
    end
    outcome_ledger = praxo.CandidateInternal.opt(source, 'outcomeLedger', []);
    if ~isempty(outcome_ledger) && ~isa(outcome_ledger, 'function_handle') && ...
            ~(isstruct(outcome_ledger) && isscalar(outcome_ledger) && ...
              isfield(outcome_ledger, 'recordOutcome') && ...
              isa(outcome_ledger.recordOutcome, 'function_handle'))
        praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
            'candidate: outcomeLedger must be a function handle or struct with recordOutcome');
    end
    praxo.CandidateInternal.validate_middleware( ...
        praxo.CandidateInternal.opt(source, 'modelMiddleware', {}), 'modelMiddleware');
    praxo.CandidateInternal.validate_middleware( ...
        praxo.CandidateInternal.opt(source, 'toolMiddleware', {}), 'toolMiddleware');
    max_steps = praxo.CandidateInternal.opt(source, 'maxSteps', 8);
    max_tokens = praxo.CandidateInternal.opt(source, 'maxTokens', 0);
    if ~praxo.CandidateInternal.valid_limit(max_steps) || max_steps < 1 || ...
            ~praxo.CandidateInternal.valid_limit(max_tokens)
        praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
            'candidate: invalid agent budget');
    end
    praxo.CandidateInternal.validate_tools(tools);
    scope = praxo.CandidateInternal.opt(source, 'scope', praxo.candidate_scope_omitted());
    [scope_names, explicit] = praxo.CandidateInternal.scope_names_of(scope);
    if allow_all_tools && explicit
        praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
            'candidate: scope conflicts with all-tools opt-out');
    end
    if isempty(policy) && (~allow_no_policy || require_policy)
        praxo.candidate_error('AGENT_POLICY_REQUIRED', 'run.validate', ...
            'candidate: policy required');
    end
    if ~explicit && (~allow_all_tools || require_tool_scope)
        praxo.candidate_error('AGENT_TOOL_SCOPE_REQUIRED', 'run.validate', ...
            'candidate: tool scope required');
    end
    if explicit
        resolved = scope_names;
    elseif allow_all_tools
        if isfield(source, 'registeredSnapshot')
            resolved = source.registeredSnapshot;
        else
            resolved = praxo.candidate_tool_names(tools);
        end
    else
        resolved = {};
    end
    legacy = praxo.CandidateInternal.legacy_names( ...
        praxo.CandidateInternal.opt(source, 'allowedTools', {}));
    if ~isempty(legacy)
        resolved = resolved(ismember(resolved, legacy));
    end
    resolved = praxo.CandidateInternal.unique_stable(resolved);
    effective = source;
    effective.tools = tools;
    effective.scope = resolved;
    effective.allowedTools = resolved;
    effective.requirePolicy = false;
    effective.requireToolScope = false;
    effective.allowNoPolicy = allow_no_policy;
    effective.allowAllTools = allow_all_tools;
    end

    function validate_middleware(middleware, name)
    if isempty(middleware)
        return;
    end
    if ~iscell(middleware)
        praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
            ['candidate: ' name ' must be a cell array']);
    end
    for i = 1:numel(middleware)
        if ~isa(middleware{i}, 'function_handle')
            praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
                ['candidate: ' name ' entries must be function handles']);
        end
    end
    end

    function [call, failure] = apply_tool_middleware(middleware, call)
    failure = [];
    if isempty(middleware)
        return;
    end
    for i = 1:numel(middleware)
        try
            updated = middleware{i}(call);
        catch err
            failure = praxo.candidate_classify(err, 'middleware.invoke');
            return;
        end
        if ~isstruct(updated) || ~isscalar(updated)
            failure = praxo.CandidateInternal.boundary_failure('MIDDLEWARE_FAILED', ...
                'middleware.invoke', []);
            return;
        end
        call = updated;
    end
    end

    function [result, failure] = run_cleanup(cleanup, result, failure)
    if isempty(cleanup)
        return;
    end
    try
        secondary = cleanup(result, failure);
    catch err
        secondary = err;
    end
    if isempty(secondary)
        return;
    end
    classified = praxo.candidate_classify(secondary, 'run.cleanup');
    if isempty(failure)
        failure = classified;
    else
        result.secondaryFailures{end + 1} = classified;
    end
    end

    function state = deadline_enter(timeout_ms)
    state = praxo.candidate_execution_helpers('deadline_enter', timeout_ms);
    end

    function deadline_leave(state)
    praxo.candidate_execution_helpers('deadline_leave', state);
    end

    function expired = deadline_expired()
    expired = praxo.candidate_execution_helpers('deadline_expired');
    end

    function result = finalize_run_outcome(result, ledger)
    if isempty(ledger)
        return;
    end
    if ~isempty(result.failure)
        failure = result.failure;
        if ~isempty(result.secondaryFailures)
            for i = 1:numel(result.secondaryFailures)
                failure = praxo.candidate_execution_helpers('attach_secondary',  ...
                    failure, result.secondaryFailures{i});
            end
            result.failure = failure;
        end
        code = failure.code;
        if strcmp(code, 'AGENT_CANCELLED')
            state = 'cancelled'; reason = 'AGENT_CANCELLED';
        elseif strcmp(code, 'AGENT_DEADLINE_EXCEEDED')
            state = 'failed'; reason = 'AGENT_DEADLINE_EXCEEDED';
        else
            state = 'failed';
            if isempty(code)
                reason = 'EXECUTION_INTERNAL';
            else
                reason = code;
            end
        end
    else
        state = 'succeeded'; reason = 'OK';
    end
    try
        record = praxo.candidate_execution_helpers('outcome_record',  ...
            result.runId, result.sessionId, state, reason);
        praxo.candidate_execution_helpers('record_outcome', ledger, record);
    catch err
        classified = praxo.candidate_classify(err, 'run.execute');
        if ~isempty(result.failure)
            result.failure = praxo.candidate_execution_helpers('attach_secondary',  ...
                result.failure, classified);
        else
            result.secondaryFailures{end + 1} = classified;
        end
    end
    end

    function message = call_message(call)
    message = struct('id', call.id, 'name', call.name, 'arguments', call.arguments);
    end

    function deliver_delta(on_delta, delta)
    try
        on_delta(delta);
    catch err
        failure = praxo.candidate_classify(err, 'stream.deliver');
        praxo.candidate_error(failure.code, failure.operation, praxo.CandidateInternal.failure_message(failure));
    end
    end

    function emit_stream(handler, run_id, session_id, kind, step, data)
    if isempty(handler)
        return;
    end
    part = struct('runId', run_id, 'sessionId', session_id, 'kind', kind, ...
        'step', int32(step), 'data', data, ...
        'at', datestr(now, 'yyyy-mm-ddTHH:MM:SSZ'));
    try
        handler(part);
    catch err
        failure = praxo.candidate_classify(err, 'stream.deliver');
        praxo.candidate_error(failure.code, failure.operation, ...
            praxo.CandidateInternal.failure_message(failure));
    end
    end

    function [allowed, reason, failure] = authorize(policy, kind, session_id, tool_name, arguments)
    allowed = true;
    reason = '';
    failure = [];
    if isempty(policy)
        return;
    end
    action = struct('kind', kind, 'sessionId', session_id, 'toolName', tool_name, ...
        'arguments', arguments);
    try
        decision = policy(action);
    catch err
        failure = praxo.candidate_classify(err, 'policy.authorize');
        return;
    end
    if islogical(decision) && isscalar(decision) && ~isempty(decision)
        allowed = decision;
    elseif isstruct(decision) && isscalar(decision) && isfield(decision, 'allowed') && ...
            islogical(decision.allowed) && isscalar(decision.allowed) && ~isempty(decision.allowed)
        if isfield(decision, 'reason')
            if ~ischar(decision.reason)
                failure = praxo.CandidateInternal.boundary_failure('AGENT_POLICY_FAILED', 'policy.authorize', []);
                return;
            end
            reason = decision.reason;
        end
        allowed = decision.allowed;
    else
        failure = praxo.CandidateInternal.boundary_failure('AGENT_POLICY_FAILED', 'policy.authorize', []);
    end
    end

    function failure = check_cancel(cancellation)
    failure = [];
    try
        state = cancellation();
    catch err
        failure = praxo.candidate_classify(err, 'run.execute');
        return;
    end
    if islogical(state) && isscalar(state)
        if state
            failure = praxo.CandidateInternal.boundary_failure('AGENT_CANCELLED', 'run.execute', []);
        end
    else
        failure = praxo.CandidateInternal.boundary_failure('AGENT_INVALID_OPTIONS', 'run.validate', []);
    end
    end

    function [result, sink_failure] = emit_event(on_event, result, type, data, primary)
    result.events{end + 1} = type;
    sink_failure = [];
    if isempty(on_event)
        return;
    end
    try
        on_event(struct('type', type, 'data', data));
    catch err
        if isempty(primary)
            sink_failure = praxo.candidate_classify(err, 'sink.emit');
        end
    end
    end

    function result = fail_primary(on_event, result, failure)
    result.failure = failure;
    result.errorCode = failure.code;
    result.errorMessage = praxo.CandidateInternal.failure_message(failure);
    result.outcome = praxo.candidate_outcome(failure);
    projection = praxo.candidate_project(failure);
    [result, ~] = praxo.CandidateInternal.emit_event(on_event, result, 'run.failed', projection, failure);
    end

    function message = failure_message(failure)
    message = failure.code;
    if isempty(failure.cause)
        return;
    end
    cause = failure.cause;
    if isstruct(cause) && isfield(cause, 'message')
        message = cause.message;
    elseif isobject(cause)
        try
            message = cause.message;
        catch
            message = failure.code;
        end
    end
    end

    function failure = boundary_failure(code, operation, cause)
    if nargin < 3
        cause = [];
    end
    synthetic = struct('identifier', ['praxo:' code], 'message', code);
    failure = praxo.candidate_classify(synthetic, operation);
    failure.cause = cause;
    end

    function tools = snapshot_tools(source)
    if iscell(source)
        tools = cell(size(source));
        for i = 1:numel(source)
            tools{i} = source{i};
        end
    else
        tools = source;
    end
    end

    function [names, tools, specs] = snapshot_registry(source_tools)
    tools = source_tools;
    names = cell(1, numel(source_tools));
    specs = cell(1, numel(source_tools));
    for i = 1:numel(source_tools)
        tool = source_tools{i};
        names{i} = tool.name;
        specs{i} = praxo.provided_spec(tool);
    end
    if numel(names) > 1
        [names, order] = sort(names);
        tools = tools(order);
        specs = specs(order);
    end
    end

    function validate_tools(tools)
    names = {};
    for i = 1:numel(tools)
        tool = tools{i};
        if ~isstruct(tool) || ~isscalar(tool) || ~isfield(tool, 'name') || ...
                ~ischar(tool.name) || isempty(tool.name) || ~isfield(tool, 'invoke') || ...
                ~isa(tool.invoke, 'function_handle') || any(strcmp(names, tool.name))
            praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
                'candidate: invalid or duplicate tool');
        end
        names{end + 1} = tool.name;
    end
    end

    function [names, explicit] = scope_names_of(scope)
    names = {};
    explicit = false;
    if praxo.CandidateInternal.is_omitted(scope)
        return;
    end
    explicit = true;
    if isempty(scope) && ~ischar(scope)
        names = {};
        return;
    end
    if ischar(scope)
        scope = {scope};
    end
    if ~iscell(scope)
        praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
            'candidate: scope must be a cell array of tool names');
    end
    names = cell(1, numel(scope));
    for i = 1:numel(scope)
        if ~ischar(scope{i}) || isempty(scope{i})
            praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
                'candidate: scope names must be nonempty strings');
        end
        names{i} = scope{i};
    end
    end

    function names = legacy_names(value)
    names = {};
    if isempty(value)
        return;
    end
    if ischar(value)
        value = {value};
    end
    if ~iscell(value)
        praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
            'candidate: legacy allowedTools must be tool names');
    end
    names = cell(1, numel(value));
    for i = 1:numel(value)
        if ~ischar(value{i}) || isempty(value{i})
            praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
                'candidate: legacy allowedTools must be tool names');
        end
        names{i} = value{i};
    end
    end

    function values = unique_stable(values)
    result = {};
    for i = 1:numel(values)
        if ~any(strcmp(result, values{i}))
            result{end + 1} = values{i};
        end
    end
    values = result;
    end

    function output = redact_messages(messages)
    output = messages;
    for i = 1:numel(output)
        output{i}.content = praxo.pii_redact(output{i}.content);
        if isfield(output{i}, 'contentBlocks')
            for j = 1:numel(output{i}.contentBlocks)
                if isfield(output{i}.contentBlocks{j}, 'text') && ...
                        ~isempty(output{i}.contentBlocks{j}.text)
                    output{i}.contentBlocks{j}.text = ...
                        praxo.pii_redact(output{i}.contentBlocks{j}.text);
                end
            end
        end
        if isfield(output{i}, 'toolCalls')
            for j = 1:numel(output{i}.toolCalls)
                if isfield(output{i}.toolCalls{j}, 'arguments')
                    output{i}.toolCalls{j}.arguments = ...
                        praxo.redact_value(output{i}.toolCalls{j}.arguments);
                end
            end
        end
    end
    end

    function value = opt(record, name, fallback)
    if isstruct(record) && isfield(record, name)
        value = record.(name);
    else
        value = fallback;
    end
    end

    function result = flag(record, name)
    value = praxo.CandidateInternal.opt(record, name, false);
    if ~islogical(value) || ~isscalar(value)
        praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
            ['candidate: ' name ' must be boolean']);
    end
    result = value;
    end

    function result = is_omitted(value)
    result = isstruct(value) && isscalar(value) && isfield(value, 'candidateOmitted');
    end

    function valid = valid_limit(value)
    valid = isnumeric(value) && isreal(value) && isscalar(value) && isfinite(value) && ...
        value >= 0 && value == fix(value);
    end

    function identifier = error_identifier(error)
    identifier = '';
    if isstruct(error) && isfield(error, 'identifier')
        identifier = error.identifier;
    elseif isobject(error)
        try
            identifier = error.identifier;
        catch
            identifier = '';
        end
    end
    if ~ischar(identifier)
        identifier = '';
    end
    end

    function message = error_message(error)
    message = '';
    if isstruct(error) && isfield(error, 'message')
        message = error.message;
    elseif isobject(error)
        try
            message = error.message;
        catch
            message = '';
        end
    end
    if ~ischar(message)
        message = '';
    end
    end
end
end
