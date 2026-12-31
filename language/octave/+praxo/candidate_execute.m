function result = candidate_execute(prompt, options, scope_present, governed, onDelta)
if ~ischar(prompt)
    invalid();
end
max_steps = option(options, 'maxSteps', 8);
max_tokens = option(options, 'maxTokens', 0);
if ~valid_limit(max_steps) || max_steps < 1 || ~valid_limit(max_tokens)
    invalid();
end
session_id = option(options, 'sessionId', 's1');
if ~ischar(session_id) || isempty(session_id)
    session_id = 's1';
end
run_id = next_run_id();
tools = option(options, 'tools', {});
if ~iscell(tools)
    tools = {};
end
tools = validate_tools(tools);
legacy = option(options, 'allowedTools', {});
if ~iscell(legacy)
    legacy = {};
end
selection = option(options, 'toolSelection', []);
pii = logical(option(options, 'pii', false));
structured = option(options, 'structuredOutput', []);
interrupt_on = option(options, 'interruptOn', {});
if ischar(interrupt_on)
    interrupt_on = {interrupt_on};
end
if ~iscell(interrupt_on)
    invalid();
end
on_decision = option(options, 'onInterruptDecision', []);
on_interrupt = option(options, 'onInterrupt', []);
on_stream = option(options, 'onStream', []);
if ~isempty(on_stream) && ~isa(on_stream, 'function_handle')
    invalid();
end
cancellation = option(options, 'cancellation', []);
deadline_ms = option(options, 'deadlineMs', []);
if ~isempty(deadline_ms) && (~isnumeric(deadline_ms) || ~isreal(deadline_ms) || ...
        ~isscalar(deadline_ms) || ~isfinite(deadline_ms))
    invalid();
end
outcome_ledger = option(options, 'outcomeLedger', []);
if ~isempty(outcome_ledger) && ~isa(outcome_ledger, 'function_handle') && ...
        ~(isstruct(outcome_ledger) && isscalar(outcome_ledger) && ...
          isfield(outcome_ledger, 'recordOutcome') && ...
          isa(outcome_ledger.recordOutcome, 'function_handle'))
    invalid();
end
limit = [];
if isfield(options, 'callLimit') && ~isempty(options.callLimit) && isstruct(options.callLimit)
    limit = options.callLimit;
    limit.models = 0;
    limit.tools = 0;
end
messages = option(options, 'messages', {});
if ~iscell(messages)
    invalid();
end
messages{end + 1} = struct('role', 'user', 'content', prompt);
result = struct('output', '', 'steps', 0, 'inputTokens', 0, 'outputTokens', 0, ...
    'runId', run_id, 'sessionId', session_id, 'events', {{}}, ...
    'toolInvocations', 0, 'errorCode', '', 'errorMessage', '', ...
    'secondaryFailures', {{}}, 'messages', {messages});
global PRAXO_EXECUTION_CORRELATION
previous_correlation = PRAXO_EXECUTION_CORRELATION;
if isempty(previous_correlation) || ~isstruct(previous_correlation)
    root_run_id = run_id;
    parent_run_id = '';
else
    root_run_id = previous_correlation.rootRunId;
    if isempty(root_run_id)
        root_run_id = run_id;
    end
    parent_run_id = previous_correlation.runId;
end
PRAXO_EXECUTION_CORRELATION = struct('runId', run_id, ...
    'rootRunId', root_run_id, 'parentRunId', parent_run_id, ...
    'sessionId', session_id);
correlation_cleanup = onCleanup(@() restore_correlation(previous_correlation));
lifecycle_observer = praxo.lifecycle.core('observer', options);
lifecycle_scope = praxo.lifecycle.core('scope', run_id, root_run_id, ...
    parent_run_id, session_id, lifecycle_observer);
lifecycle_cleanup = onCleanup(@() praxo.lifecycle.core('cleanup_run', run_id));
mw = praxo.candidate_middleware(options);
started = false; after_run_done = false; terminal_attempted = false;
deadline_previous = [];
if ~isempty(deadline_ms)
    deadline_previous = praxo.candidate_execution_helpers('deadline_enter',  ...
        max(0, double(deadline_ms)));
end
try
    run_before_run(mw, run_id, session_id);
    check_cancelled(cancellation);
    emit_stream(on_stream, run_id, session_id, 'values', 0, ...
        struct('prompt', prompt, 'messages', numel(messages)));
    started = true;
    result.events{end + 1} = 'run.started';
    praxo.lifecycle.core('start_run', run_id, lifecycle_scope, lifecycle_observer);
    emit(options, 'run.started', session_id, run_id, []);
    for step = 1:max_steps
        check_cancelled(cancellation);
        check_deadline();
        model_action = [run_id ':model:' num2str(step)];
        praxo.lifecycle.core('emit_start', lifecycle_observer, 'modelAction', ...
            lifecycle_scope, model_action, '');
        policy_attempt = praxo.lifecycle.core('next_attempt', run_id, ...
            model_action, 'policy');
        praxo.lifecycle.core('emit_start', lifecycle_observer, 'policy', ...
            lifecycle_scope, model_action, policy_attempt);
        try
            [allowed, reason] = authorize(options, 'model.generate', session_id, '', ...
                praxo.json_make_null());
        catch err
            policy_info = praxo.candidate_failure('info', err);
            policy_error = praxo.lifecycle.core('error_info', policy_info);
            praxo.lifecycle.core('emit_end', lifecycle_observer, 'policy', ...
                lifecycle_scope, model_action, policy_attempt, policy_error);
            praxo.lifecycle.core('emit_end', lifecycle_observer, 'modelAction', ...
                lifecycle_scope, model_action, '', policy_error);
            rethrow(err);
        end
        if ~allowed
            policy_error = praxo.lifecycle.core('error_info', 'AGENT_POLICY_DENIED', 'policy.authorize');
            praxo.lifecycle.core('emit_end', lifecycle_observer, 'policy', ...
                lifecycle_scope, model_action, policy_attempt, policy_error);
            praxo.lifecycle.core('emit_end', lifecycle_observer, 'modelAction', ...
                lifecycle_scope, model_action, '', policy_error);
            denied('model.generate', reason);
        end
        praxo.lifecycle.core('emit_end', lifecycle_observer, 'policy', ...
            lifecycle_scope, model_action, policy_attempt, []);
        if ~isempty(limit)
            [limit, code] = praxo.call_limit_model(limit);
            if ~isempty(code)
                model_error = praxo.lifecycle.core('error_info', code, 'model.generate');
                praxo.lifecycle.core('emit_end', lifecycle_observer, 'modelAction', ...
                    lifecycle_scope, model_action, '', model_error);
                praxo.candidate_failure('throw', code, 'resource', 'model.generate', []);
            end
        end
        advertised = praxo.candidate_specs(tools, governed, scope_present, legacy);
        if ~isempty(selection)
            advertised = praxo.select_tools(selection, advertised);
        end
        request_messages = messages;
        if pii
            request_messages = redact_messages(messages);
        end
        model_attempt = praxo.lifecycle.core('next_attempt', run_id, ...
            model_action, 'model');
        praxo.lifecycle.core('emit_start', lifecycle_observer, 'modelAttempt', ...
            lifecycle_scope, model_action, model_attempt);
        try
            [response, input_tokens, output_tokens, calls] = praxo.candidate_model_call( ...
                options, request_messages, advertised, onDelta, mw.model);
        catch err
            model_info = praxo.candidate_failure('info', err);
            model_error = praxo.lifecycle.core('error_info', model_info);
            praxo.lifecycle.core('emit_end', lifecycle_observer, 'modelAttempt', ...
                lifecycle_scope, model_action, model_attempt, model_error);
            praxo.lifecycle.core('emit_end', lifecycle_observer, 'modelAction', ...
                lifecycle_scope, model_action, '', model_error);
            rethrow(err);
        end
        praxo.lifecycle.core('emit_end', lifecycle_observer, 'modelAttempt', ...
            lifecycle_scope, model_action, model_attempt, []);
        praxo.lifecycle.core('emit_end', lifecycle_observer, 'modelAction', ...
            lifecycle_scope, model_action, '', []);
        check_deadline();
        emit_stream(on_stream, run_id, session_id, 'messages', step, response);
        result.steps = step;
        result.inputTokens = result.inputTokens + input_tokens;
        result.outputTokens = result.outputTokens + output_tokens;
        if max_tokens > 0 && result.inputTokens + result.outputTokens > max_tokens
            praxo.candidate_failure('throw', 'AGENT_MAX_TOKENS', 'resource', 'run.execute', []);
        end
        messages{end + 1} = struct('role', 'assistant', 'content', response.content, ...
            'toolCalls', {calls});
        result.messages = messages;
        if isempty(calls)
            output = response.content;
            if ~isempty(structured)
                [output, code] = praxo.structured_apply(structured, response.content);
                if ~isempty(code)
                    praxo.candidate_failure('throw', code, 'model', 'model.generate', []);
                end
            end
            result.output = output;
            after_run_done = true;
            run_after_run(mw, result, []);
            check_cancelled(cancellation);
            emit_stream(on_stream, run_id, session_id, 'checkpoint', result.steps, result);
            terminal_attempted = true;
            result.events{end + 1} = 'run.completed';
            emit(options, 'run.completed', session_id, run_id, []);
            if ~isempty(outcome_ledger)
                try
                    record = praxo.candidate_execution_helpers('outcome_record',  ...
                        run_id, session_id, 'succeeded', 'OK');
                    praxo.candidate_execution_helpers('record_outcome', outcome_ledger, record);
                catch ledger_err
                    result.secondaryFailures{end + 1} = ...
                        praxo.candidate_failure('info', ledger_err);
                end
            end
            if ~isempty(deadline_ms)
                praxo.candidate_execution_helpers('deadline_leave', deadline_previous);
            end
            praxo.lifecycle.core('end_run', run_id, []);
            return;
        end
        [messages, result, effective_calls, primary, limit] = run_batch(calls, messages, ...
            result, tools, governed, legacy, selection, interrupt_on, on_decision, ...
            on_interrupt, options, pii, limit, mw, session_id, run_id, step, ...
            on_stream, lifecycle_scope);
        for j = numel(messages):-1:1
            if strcmp(messages{j}.role, 'assistant') && isfield(messages{j}, 'toolCalls') && ...
                    numel(messages{j}.toolCalls) == numel(calls)
                messages{j}.toolCalls = effective_calls;
                break;
            end
        end
        result.messages = messages;
        if ~isempty(primary)
            error(primary);
        end
    end
    praxo.candidate_failure('throw', 'AGENT_MAX_STEPS', 'resource', 'run.execute', []);
catch err
    if ~after_run_done
        after_run_done = true;
        try
            run_after_run(mw, [], err);
        catch cleanup_err
            err = praxo.candidate_execution_helpers('attach_secondary', err, cleanup_err);
        end
    end
    info = praxo.candidate_failure('info', err);
    if started && ~terminal_attempted
        terminal_attempted = true;
        projection = praxo.candidate_failure('project', err);
        if strcmp(projection.code, 'AGENT_CANCELLED')
            try
                emit_stream(on_stream, run_id, session_id, 'values', 0, ...
                    struct('status', 'cancelled', 'reason', 'AGENT_CANCELLED'));
            catch stream_err
                err = praxo.candidate_execution_helpers('attach_secondary', err, stream_err);
            end
        end
        result.events{end + 1} = 'run.failed';
        try
            emit(options, 'run.failed', session_id, run_id, projection);
        catch report_err
            err = praxo.candidate_execution_helpers('attach_secondary', err, report_err);
        end
    end
    if ~isempty(outcome_ledger)
        if strcmp(info.code, 'AGENT_CANCELLED')
            run_state = 'cancelled'; run_reason = 'AGENT_CANCELLED';
        elseif strcmp(info.code, 'AGENT_DEADLINE_EXCEEDED')
            run_state = 'failed'; run_reason = 'AGENT_DEADLINE_EXCEEDED';
        else
            run_state = 'failed';
            if isempty(info.code)
                run_reason = 'EXECUTION_INTERNAL';
            else
                run_reason = info.code;
            end
        end
        try
            record = praxo.candidate_execution_helpers('outcome_record',  ...
                run_id, session_id, run_state, run_reason);
            praxo.candidate_execution_helpers('record_outcome', outcome_ledger, record);
        catch ledger_err
            err = praxo.candidate_execution_helpers('attach_secondary', err, ledger_err);
        end
    end
    if ~isempty(deadline_ms)
        praxo.candidate_execution_helpers('deadline_leave', deadline_previous);
    end
    praxo.lifecycle.core('end_run', run_id, info);
    error(err);
end
end

function check_deadline()
if praxo.candidate_execution_helpers('deadline_expired')
    praxo.candidate_failure('throw', 'AGENT_DEADLINE_EXCEEDED', ...
        'lifecycle', 'run.execute', []);
end
end

function [messages, result, effective, primary, limit] = run_batch(calls, messages, result, ...
        tools, governed, legacy, selection, interrupt_on, on_decision, on_interrupt, ...
        options, pii, limit, mw, session_id, run_id, step, on_stream, lifecycle_scope)
lifecycle_observer = lifecycle_scope.observer;
effective = calls;
primary = [];
for i = 1:numel(calls)
    call = calls{i};
    validate_call(call);
    try
        praxo.encode_json(call.arguments);
    catch err
        praxo.candidate_failure('at', 'model.generate', err);
    end
    [call, skip, synthetic, has_synthetic] = run_before_tool(mw, call);
    if ~skip
        validate_call(call);
        try
            praxo.encode_json(call.arguments);
        catch err
            praxo.candidate_failure('at', 'model.generate', err);
        end
    end
    if ~isempty(selection)
        code = praxo.check_tool_selected(selection, call.name);
        if ~isempty(code)
            praxo.candidate_failure('throw', code, 'governance', 'tool.authorize', []);
        end
    end
    if ~praxo.candidate_tool_allowed(governed, legacy, call.name)
        praxo.candidate_failure('throw', 'AGENT_TOOL_NOT_ALLOWED', ...
            'governance', 'tool.authorize', []);
    end
    index = find(strcmp(tool_names(tools), call.name), 1);
    if isempty(index)
        praxo.candidate_failure('throw', 'TOOL_NOT_FOUND', 'tool', 'tool.resolve', []);
    end
    tool_action = [run_id ':tool:' num2str(step) ':' num2str(i)];
    policy_attempt = praxo.lifecycle.core('next_attempt', run_id, ...
        tool_action, 'policy');
    praxo.lifecycle.core('emit_start', lifecycle_observer, 'policy', ...
        lifecycle_scope, tool_action, policy_attempt);
    try
        [allowed, reason] = authorize(options, 'tool.invoke', session_id, ...
            call.name, call.arguments);
    catch err
        policy_info = praxo.candidate_failure('info', err);
        policy_error = praxo.lifecycle.core('error_info', policy_info);
        praxo.lifecycle.core('emit_end', lifecycle_observer, 'policy', ...
            lifecycle_scope, tool_action, policy_attempt, policy_error);
        rethrow(err);
    end
    if ~allowed
        policy_error = praxo.lifecycle.core('error_info', 'AGENT_POLICY_DENIED', 'policy.authorize');
        praxo.lifecycle.core('emit_end', lifecycle_observer, 'policy', ...
            lifecycle_scope, tool_action, policy_attempt, policy_error);
        denied('tool.invoke', reason);
    end
    praxo.lifecycle.core('emit_end', lifecycle_observer, 'policy', ...
        lifecycle_scope, tool_action, policy_attempt, []);
    if ~isempty(limit)
        [limit, code] = praxo.call_limit_tool(limit);
        if ~isempty(code)
            praxo.candidate_failure('throw', code, 'resource', 'tool.invoke', []);
        end
    end
    if ~skip && any(strcmp(interrupt_on, call.name))
        result.events{end + 1} = 'tool.interrupt';
        emit(options, 'tool.interrupt', session_id, run_id, []);
        [skipped, content, call] = apply_interrupt(options, call, run_id, ...
            session_id, on_decision, on_interrupt);
        if skipped
            skip = true;
            synthetic = content;
            has_synthetic = true;
        end
    end
    effective{i} = call;
    if skip
        if has_synthetic
            content = encode_result(synthetic);
        else
            content = encode_result(praxo.json_make_null());
        end
        messages{end + 1} = struct('role', 'tool', 'content', content, 'toolId', call.id);
        result.messages = messages;
        continue;
    end
    result.events{end + 1} = 'tool.call';
    emit(options, 'tool.call', session_id, run_id, []);
    emit_stream(on_stream, run_id, session_id, 'tasks', step, ...
        struct('status', 'start', 'name', call.name, 'arguments', call.arguments));
    result.toolInvocations = result.toolInvocations + 1;
    failed = false;
    check_deadline();
    praxo.lifecycle.core('emit_start', lifecycle_observer, 'toolAction', ...
        lifecycle_scope, tool_action, '');
    tool_attempt = praxo.lifecycle.core('next_attempt', run_id, tool_action, 'tool');
    praxo.lifecycle.core('emit_start', lifecycle_observer, 'toolAttempt', ...
        lifecycle_scope, tool_action, tool_attempt);
    try
        value = invoke_tool(tools{index}, call);
        check_deadline();
        if pii
            value = praxo.redact_value(value);
        end
        content = encode_result(value);
        praxo.lifecycle.core('emit_end', lifecycle_observer, 'toolAttempt', ...
            lifecycle_scope, tool_action, tool_attempt, []);
        praxo.lifecycle.core('emit_end', lifecycle_observer, 'toolAction', ...
            lifecycle_scope, tool_action, '', []);
        emit_stream(on_stream, run_id, session_id, 'tasks', step, ...
            struct('status', 'end', 'name', call.name, 'result', value));
        observe(mw.observer, call, value, []);
    catch err
        failed = true;
        tool_info = praxo.candidate_failure('info', err);
        tool_error = praxo.lifecycle.core('error_info', tool_info);
        praxo.lifecycle.core('emit_end', lifecycle_observer, 'toolAttempt', ...
            lifecycle_scope, tool_action, tool_attempt, tool_error);
        praxo.lifecycle.core('emit_end', lifecycle_observer, 'toolAction', ...
            lifecycle_scope, tool_action, '', tool_error);
        emit_stream(on_stream, run_id, session_id, 'tasks', step, ...
            struct('status', 'end', 'name', call.name, ...
            'result', praxo.json_make_null(), 'error', err.message));
        observe(mw.observer, call, [], tool_info);
        if isempty(primary)
            primary = err;
        end
    end
    if ~failed
        messages{end + 1} = struct('role', 'tool', 'content', content, 'toolId', call.id);
        result.messages = messages;
        emit_stream(on_stream, run_id, session_id, 'updates', step, ...
            struct('messages', numel(messages), 'tool', call.name));
    end
end
end

function emit_stream(handler, run_id, session_id, kind, step, data)
if isempty(handler)
    return;
end
part = struct('runId', run_id, 'sessionId', session_id, 'kind', kind, ...
    'step', int32(step), 'data', data);
try
    handler(part);
catch err
    praxo.candidate_failure('at', 'stream.deliver', err);
end
end

function [call, skip, synthetic, has_synthetic] = run_before_tool(mw, call)
skip = false; synthetic = []; has_synthetic = false;
for i = 1:numel(mw.beforeTool)
    try
        call = middleware_boundary(mw.beforeTool{i}, call);
    catch err
        praxo.candidate_failure('at', 'middleware.invoke', err);
    end
    if ~isstruct(call) || ~isscalar(call)
        praxo.candidate_failure('throw', 'MIDDLEWARE_FAILED', 'internal', 'middleware.invoke', []);
    end
    if isfield(call, 'skip') && islogical(call.skip) && isscalar(call.skip) && call.skip
        skip = true;
    end
    if isfield(call, 'result')
        synthetic = call.result;
        has_synthetic = true;
    end
end
if isfield(call, 'skip')
    call = rmfield(call, 'skip');
end
if isfield(call, 'result')
    call = rmfield(call, 'result');
end
end

function run_before_run(mw, run_id, session_id)
state = struct('runId', run_id, 'sessionId', session_id);
for i = 1:numel(mw.beforeRun)
    middleware_invoke(mw.beforeRun{i}, state);
end
end

function run_after_run(mw, result, err)
for i = 1:numel(mw.afterRun)
    middleware_invoke(mw.afterRun{i}, result, err);
end
end

function middleware_invoke(fn, varargin)
try
    fn(varargin{:});
catch err
    praxo.candidate_failure('at', 'middleware.invoke', err);
end
end

function value = middleware_boundary(fn, varargin)
try
    value = fn(varargin{:});
catch err
    praxo.candidate_failure('at', 'middleware.invoke', err);
end
end

function observe(observer, call, value, info)
if isempty(observer)
    return;
end
try
    observer(call, value, info);
catch err
    praxo.candidate_failure('at', 'hook.invoke', err);
end
end

function [skipped, content, call] = apply_interrupt(options, call, run_id, session_id, ...
        on_decision, on_interrupt)
skipped = false;
content = [];
if isempty(on_decision) && isempty(on_interrupt)
    praxo.candidate_failure('throw', 'AGENT_INTERRUPT_UNHANDLED', 'configuration', 'approval.decide', []);
end
original_name = call.name;
original_args = praxo.encode_json(call.arguments);
interrupt = struct('runId', run_id, 'sessionId', session_id, 'call', call);
if ~isempty(on_decision)
    decision = call_hook(on_decision, interrupt);
    if ~isstruct(decision) || ~isscalar(decision) || ~isfield(decision, 'action') || ...
            ~ischar(decision.action)
        praxo.candidate_failure('throw', 'AGENT_INTERRUPT_DECISION_INVALID', ...
            'governance', 'approval.decide', []);
    end
    switch decision.action
        case 'approve'
            verify_approval_unchanged(call, original_name, original_args);
        case 'edit'
            if ~isfield(decision, 'arguments') || ~isstruct(decision.arguments) || ...
                    ~isscalar(decision.arguments) || ~isfield(decision.arguments, 'kind') || ...
                    ~ischar(decision.arguments.kind) || ...
                    ~strcmp(decision.arguments.kind, 'object') || ...
                    ~isfield(decision.arguments, 'value')
                praxo.candidate_failure('throw', 'AGENT_INTERRUPT_DECISION_INVALID', ...
                    'governance', 'approval.decide', []);
            end
            try
                praxo.encode_json(decision.arguments);
            catch err
                praxo.candidate_failure('at', 'tool.result', err);
            end
            call.arguments = decision.arguments;
            [allowed, reason] = authorize(options, 'tool.invoke', session_id, ...
                call.name, call.arguments);
            if ~allowed
                denied('tool.invoke', reason);
            end
        case 'reject'
            praxo.candidate_failure('throw', 'AGENT_APPROVAL_DENIED', ...
                'governance', 'approval.decide', ...
                struct('identifier', 'praxo:candidate', 'message', 'denied by approval'));
        case 'respond'
            response_text = '';
            if isfield(decision, 'response') && ischar(decision.response)
                response_text = decision.response;
            end
            skipped = true;
            content = praxo.json_make_string(response_text);
        otherwise
            praxo.candidate_failure('throw', 'AGENT_INTERRUPT_DECISION_INVALID', ...
                'governance', 'approval.decide', []);
    end
else
    approved = call_hook(on_interrupt, interrupt);
    if ~islogical(approved) || ~isscalar(approved)
        praxo.candidate_failure('throw', 'AGENT_INVALID_OPTIONS', 'configuration', 'approval.decide', []);
    end
    if ~approved
        praxo.candidate_failure('throw', 'AGENT_APPROVAL_DENIED', 'governance', 'approval.decide', ...
            struct('identifier', 'praxo:candidate', 'message', 'denied by approval'));
    end
    verify_approval_unchanged(call, original_name, original_args);
end
end

function verify_approval_unchanged(call, original_name, original_args)
if ~strcmp(call.name, original_name) || ...
        ~strcmp(praxo.encode_json(call.arguments), original_args)
    message = 'arguments changed after approval';
    if ~strcmp(call.name, original_name)
        message = 'tool changed after approval';
    end
    praxo.candidate_failure('throw', 'AGENT_APPROVAL_DENIED', 'governance', ...
        'approval.decide', struct('identifier', 'praxo:candidate', 'message', message));
end
end

function [allowed, reason] = authorize(options, kind, session_id, tool_name, arguments)
allowed = true;
reason = '';
if ~isfield(options, 'policy') || isempty(options.policy)
    return;
end
action = struct('kind', kind, 'sessionId', session_id, 'toolName', tool_name, ...
    'arguments', arguments);
try
    decision = options.policy(action);
catch err
    praxo.candidate_failure('at', 'policy.authorize', err);
end
if islogical(decision) && isscalar(decision) && ~isempty(decision)
    allowed = decision;
elseif isstruct(decision) && isscalar(decision) && isfield(decision, 'allowed') && ...
        islogical(decision.allowed) && isscalar(decision.allowed) && ~isempty(decision.allowed)
    if isfield(decision, 'reason')
        if ~ischar(decision.reason)
            praxo.candidate_failure('throw', 'AGENT_POLICY_FAILED', 'governance', 'policy.authorize', []);
        end
        reason = decision.reason;
    end
    allowed = decision.allowed;
else
    praxo.candidate_failure('throw', 'AGENT_POLICY_FAILED', 'governance', 'policy.authorize', []);
end
end

function denied(kind, reason)
message = kind;
if ~isempty(reason)
    message = reason;
end
praxo.candidate_failure('throw', 'AGENT_POLICY_DENIED', 'governance', 'policy.authorize', ...
    struct('identifier', 'praxo:candidate', 'message', message));
end

function check_cancelled(cancellation)
if isempty(cancellation)
    return;
end
if ~isa(cancellation, 'function_handle')
    invalid();
end
if cancellation()
    praxo.candidate_failure('throw', 'AGENT_CANCELLED', 'lifecycle', 'run.execute', []);
end
end

function emit(options, kind, session_id, run_id, data)
if ~isfield(options, 'events') || isempty(options.events)
    return;
end
sink = options.events;
if ~isa(sink, 'function_handle')
    invalid();
end
if isempty(data)
    data = praxo.json_make_null();
end
event = praxo.event(kind, session_id, run_id, data);
try
    sink(event);
catch err
    praxo.candidate_failure('at', 'sink.emit', err);
end
end

function value = call_hook(fn, interrupt)
try
    value = fn(interrupt);
catch err
    praxo.candidate_failure('at', 'hook.invoke', err);
end
end

function value = invoke_tool(tool, call)
try
    value = tool.invoke(call.arguments);
catch err
    praxo.candidate_failure('at', 'tool.invoke', err);
end
end

function content = encode_result(value)
try
    content = praxo.encode_json(value);
catch err
    praxo.candidate_failure('at', 'tool.result', err);
end
end

function tools = validate_tools(tools)
names = {};
for i = 1:numel(tools)
    tool = tools{i};
    valid = isstruct(tool) && isscalar(tool) && isfield(tool, 'name') && ...
        ischar(tool.name) && ~isempty(tool.name) && isfield(tool, 'invoke') && ...
        isa(tool.invoke, 'function_handle') && ~any(strcmp(names, tool.name));
    if ~valid
        invalid();
    end
    names{end + 1} = tool.name;
end
end

function names = tool_names(tools)
names = cell(1, numel(tools));
for i = 1:numel(tools)
    names{i} = tools{i}.name;
end
end

function validate_call(call)
valid = isstruct(call) && isscalar(call) && isfield(call, 'id') && ischar(call.id) && ...
    isfield(call, 'name') && ischar(call.name) && isfield(call, 'arguments') && ...
    isstruct(call.arguments) && isscalar(call.arguments) && ...
    isfield(call.arguments, 'kind') && ischar(call.arguments.kind) && ...
    strcmp(call.arguments.kind, 'object') && isfield(call.arguments, 'value');
if ~valid
    praxo.candidate_failure('throw', 'MODEL_RESPONSE', 'model', 'model.generate', []);
end
end

function value = option(record, name, fallback)
if isfield(record, name)
    value = record.(name);
else
    value = fallback;
end
end

function valid = valid_limit(value)
valid = isnumeric(value) && isreal(value) && isscalar(value) && isfinite(value) && ...
    value >= 0 && value == fix(value);
end

function invalid()
praxo.candidate_failure('throw', 'AGENT_INVALID_OPTIONS', 'configuration', 'run.validate', []);
end

function output = redact_messages(messages)
output = messages;
for i = 1:numel(output)
    if isfield(output{i}, 'content') && ~isempty(output{i}.content)
        output{i}.content = praxo.pii_redact(output{i}.content);
    end
    if isfield(output{i}, 'contentBlocks')
        for j = 1:numel(output{i}.contentBlocks)
            if isfield(output{i}.contentBlocks{j}, 'text') && ~isempty(output{i}.contentBlocks{j}.text)
                output{i}.contentBlocks{j}.text = praxo.pii_redact(output{i}.contentBlocks{j}.text);
            end
        end
    end
    if isfield(output{i}, 'toolCalls')
        for j = 1:numel(output{i}.toolCalls)
            if isfield(output{i}.toolCalls{j}, 'arguments')
                output{i}.toolCalls{j}.arguments = praxo.redact_value(output{i}.toolCalls{j}.arguments);
            end
        end
    end
end
end

function restore_correlation(previous)
global PRAXO_EXECUTION_CORRELATION
PRAXO_EXECUTION_CORRELATION = previous;
end

function run_id = next_run_id()
persistent sequence
if isempty(sequence)
    sequence = 0;
end
sequence = sequence + 1;
run_id = sprintf('run-%.0f-%d', datenum(clock) * 86400000 * 1000, sequence);
end
