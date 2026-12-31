function result = candidate_run(source, prompt, sessionId)
if nargin < 3
    sessionId = [];
end
try
    effective = praxo.CandidateInternal.prepare(source);
catch err
    identifier = praxo.CandidateInternal.error_identifier(err);
    prefix = 'praxo:candidate:';
    if strncmp(identifier, prefix, numel(prefix))
        rethrow(err);
    end
    failure = praxo.candidate_classify(err, 'run.validate');
    praxo.candidate_error(failure.code, failure.operation, praxo.CandidateInternal.error_message(err));
end
if ~isempty(sessionId)
    effective.sessionId = sessionId;
end
result = execute(effective, prompt);
end

function result = execute(effective, prompt)
deadline_ms = praxo.CandidateInternal.opt(effective, 'deadlineMs', []);
ledger = praxo.CandidateInternal.opt(effective, 'outcomeLedger', []);
run_id = next_run_id();
session_id = praxo.CandidateInternal.opt(effective, 'sessionId', 's1');
previous = [];
if ~isempty(deadline_ms)
    previous = praxo.CandidateInternal.deadline_enter(max(0, double(deadline_ms)));
end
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
lifecycle_observer = praxo.lifecycle.core('observer', effective);
lifecycle_scope = praxo.lifecycle.core('scope', run_id, root_run_id, ...
    parent_run_id, session_id, lifecycle_observer);
lifecycle_cleanup = onCleanup(@() praxo.lifecycle.core('cleanup_run', run_id));
praxo.lifecycle.core('start_run', run_id, lifecycle_scope, lifecycle_observer);
try
    result = execute_inner(effective, prompt, run_id, lifecycle_scope);
catch err
    praxo.lifecycle.core('end_run', run_id, ...
        praxo.candidate_classify(err, 'run.execute'));
    if ~isempty(deadline_ms)
        praxo.CandidateInternal.deadline_leave(previous);
    end
    rethrow(err);
end
if ~isempty(deadline_ms)
    praxo.CandidateInternal.deadline_leave(previous);
end
if isfield(result, 'failure') && ~isempty(result.failure)
    praxo.lifecycle.core('end_run', run_id, result.failure);
elseif isfield(result, 'errorCode') && ~isempty(result.errorCode)
    praxo.lifecycle.core('end_run', run_id, result.errorCode);
else
    praxo.lifecycle.core('end_run', run_id, []);
end
result = praxo.CandidateInternal.finalize_run_outcome(result, ledger);
end

function result = execute_inner(effective, prompt, run_id, lifecycle_scope)
lifecycle_observer = lifecycle_scope.observer;
current_model_action = '';
model = effective.model;
policy = praxo.CandidateInternal.opt(effective, 'policy', []);
tools = praxo.CandidateInternal.opt(effective, 'tools', {});
scope = praxo.CandidateInternal.opt(effective, 'scope', {});
selection = praxo.CandidateInternal.opt(effective, 'toolSelection', []);
limit = praxo.CandidateInternal.opt(effective, 'callLimit', []);
pii = logical(praxo.CandidateInternal.opt(effective, 'pii', false));
structured = praxo.CandidateInternal.opt(effective, 'structuredOutput', []);
on_delta = praxo.CandidateInternal.opt(effective, 'onDelta', []);
on_stream = praxo.CandidateInternal.opt(effective, 'onStream', []);
streaming = praxo.CandidateInternal.opt(effective, 'streamingModel', []);
on_event = praxo.CandidateInternal.opt(effective, 'onEvent', []);
on_decision = praxo.CandidateInternal.opt(effective, 'onInterruptDecision', []);
on_interrupt = praxo.CandidateInternal.opt(effective, 'onInterrupt', []);
cancellation = praxo.CandidateInternal.opt(effective, 'cancellation', []);
interrupt_on = praxo.CandidateInternal.opt(effective, 'interruptOn', {});
model_middleware = praxo.CandidateInternal.opt(effective, 'modelMiddleware', {});
tool_middleware = praxo.CandidateInternal.opt(effective, 'toolMiddleware', {});
on_tool_result = praxo.CandidateInternal.opt(effective, 'onToolResult', []);
on_before_complete = praxo.CandidateInternal.opt(effective, 'onBeforeComplete', []);
cleanup = praxo.CandidateInternal.opt(effective, 'cleanup', []);
if ischar(interrupt_on)
    interrupt_on = {interrupt_on};
end
max_steps = praxo.CandidateInternal.opt(effective, 'maxSteps', 8);
max_tokens = praxo.CandidateInternal.opt(effective, 'maxTokens', 0);
session_id = praxo.CandidateInternal.opt(effective, 'sessionId', 's1');
messages = praxo.CandidateInternal.opt(effective, 'messages', {});
if ~iscell(messages)
    praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
        'candidate: invalid messages');
end
messages{end + 1} = struct('role', 'user', 'content', prompt);
[registry_names, registry_tools, registry_specs] = praxo.CandidateInternal.snapshot_registry(tools);
advertised = {};
for i = 1:numel(registry_names)
    if any(strcmp(scope, registry_names{i}))
        advertised{end + 1} = registry_specs{i};
    end
end
if ~isempty(selection)
    advertised = praxo.select_tools(selection, advertised);
end
result = struct('output', '', 'steps', 0, 'inputTokens', 0, 'outputTokens', 0, ...
    'runId', run_id, 'sessionId', session_id, 'events', {{}}, ...
    'toolInvocations', 0, 'errorCode', '', 'errorMessage', '', 'failure', [], ...
    'outcome', [], 'secondaryFailures', {{}}, 'messages', {messages});
praxo.CandidateInternal.emit_stream(on_stream, result.runId, session_id, 'values', 0, ...
    struct('prompt', prompt, 'messages', numel(messages)));
[result, sink_failure] = praxo.CandidateInternal.emit_event(on_event, result, ...
    'run.started', [], []);
if ~isempty(sink_failure)
    fail(sink_failure);
    return;
end
[failure, finished] = loop();
if ~finished
    failure = praxo.CandidateInternal.boundary_failure('EXECUTION_INTERNAL', 'run.execute', []);
end
[result, failure] = praxo.CandidateInternal.run_cleanup(cleanup, result, failure);
if ~isempty(failure)
    fail(failure);
    return;
end
if ~isempty(on_before_complete)
    try
        on_before_complete(result);
    catch err
        fail(praxo.candidate_classify(err, 'hook.invoke'));
        return;
    end
end
if ~isempty(cancellation)
    failure = praxo.CandidateInternal.check_cancel(cancellation);
    if ~isempty(failure)
        fail(failure);
        return;
    end
end
praxo.CandidateInternal.emit_stream(on_stream, result.runId, session_id, ...
    'checkpoint', result.steps, result);
result.outcome = praxo.candidate_outcome([]);
[result, sink_failure] = praxo.CandidateInternal.emit_event(on_event, result, ...
    'run.completed', [], []);
if ~isempty(sink_failure)
    result.failure = sink_failure;
    result.errorCode = sink_failure.code;
    result.errorMessage = praxo.CandidateInternal.failure_message(sink_failure);
    result.outcome = praxo.candidate_outcome(sink_failure);
end

    function stop_model_action(failure)
    if isempty(current_model_action)
        return;
    end
    info = [];
    if ~isempty(failure)
        info = praxo.lifecycle.core('error_info', failure);
    end
    praxo.lifecycle.core('emit_end', lifecycle_observer, 'modelAction', ...
        lifecycle_scope, current_model_action, '', info);
    current_model_action = '';
    end

    function fail(failure)
    if strcmp(failure.code, 'AGENT_CANCELLED')
        try
            praxo.CandidateInternal.emit_stream(on_stream, result.runId, ...
                session_id, 'values', 0, ...
                struct('status', 'cancelled', 'reason', 'AGENT_CANCELLED'));
        catch
        end
    end
    result = praxo.CandidateInternal.fail_primary(on_event, result, failure);
    end

    function [failure, finished] = loop()
    failure = [];
    finished = false;
    for step = 1:max_steps
        if praxo.CandidateInternal.deadline_expired()
            failure = praxo.CandidateInternal.boundary_failure( ...
                'AGENT_DEADLINE_EXCEEDED', 'run.execute', []);
            finished = true;
            return;
        end
        if ~isempty(cancellation)
            failure = praxo.CandidateInternal.check_cancel(cancellation);
            if ~isempty(failure)
                finished = true;
                return;
            end
        end
        current_model_action = [run_id ':model:' num2str(step)];
        praxo.lifecycle.core('emit_start', lifecycle_observer, 'modelAction', ...
            lifecycle_scope, current_model_action, '');
        policy_attempt = praxo.lifecycle.core('next_attempt', run_id, ...
            current_model_action, 'policy');
        praxo.lifecycle.core('emit_start', lifecycle_observer, 'policy', ...
            lifecycle_scope, current_model_action, policy_attempt);
        [allowed, reason, failure] = praxo.CandidateInternal.authorize(policy, ...
            'model.generate', session_id, '', praxo.json_make_null());
        if ~isempty(failure)
            info = praxo.lifecycle.core('error_info', failure);
            praxo.lifecycle.core('emit_end', lifecycle_observer, 'policy', ...
                lifecycle_scope, current_model_action, policy_attempt, info);
            stop_model_action(failure);
            finished = true;
            return;
        end
        if ~allowed
            failure = praxo.CandidateInternal.boundary_failure('AGENT_POLICY_DENIED', ...
                'policy.authorize', praxo.contract04.policy_cause(reason));
            info = praxo.lifecycle.core('error_info', failure);
            praxo.lifecycle.core('emit_end', lifecycle_observer, 'policy', ...
                lifecycle_scope, current_model_action, policy_attempt, info);
            stop_model_action(failure);
            finished = true;
            return;
        end
        praxo.lifecycle.core('emit_end', lifecycle_observer, 'policy', ...
            lifecycle_scope, current_model_action, policy_attempt, []);
        if ~isempty(limit)
            [limit, code] = praxo.call_limit_model(limit);
            if ~isempty(code)
                failure = praxo.CandidateInternal.boundary_failure(code, 'model.generate', []);
                stop_model_action(failure);
                finished = true;
                return;
            end
        end
        request_messages = messages;
        if pii
            request_messages = praxo.CandidateInternal.redact_messages(messages);
        end
        request = struct('messages', {request_messages}, 'tools', {advertised});
        callback = [];
        if ~isempty(on_delta)
            if isempty(streaming)
                failure = praxo.CandidateInternal.boundary_failure( ...
                    'MODEL_OPERATION_UNSUPPORTED', 'model.stream', []);
                stop_model_action(failure);
                finished = true;
                return;
            end
            callback = @(delta) praxo.CandidateInternal.deliver_delta(on_delta, delta);
            request.onDelta = callback;
        end
        model_attempt = praxo.lifecycle.core('next_attempt', run_id, ...
            current_model_action, 'model');
        praxo.lifecycle.core('emit_start', lifecycle_observer, 'modelAttempt', ...
            lifecycle_scope, current_model_action, model_attempt);
        [response, failure] = praxo.CandidateInternal.call_model(model, request, ...
            streaming, callback, model_middleware);
        if isempty(failure) && praxo.CandidateInternal.deadline_expired()
            failure = praxo.CandidateInternal.boundary_failure( ...
                'AGENT_DEADLINE_EXCEEDED', 'run.execute', []);
        end
        if ~isempty(failure)
            info = praxo.lifecycle.core('error_info', failure);
            praxo.lifecycle.core('emit_end', lifecycle_observer, 'modelAttempt', ...
                lifecycle_scope, current_model_action, model_attempt, info);
            stop_model_action(failure);
            finished = true;
            return;
        end
        input_tokens = praxo.CandidateInternal.opt(response, 'inputTokens', 0);
        output_tokens = praxo.CandidateInternal.opt(response, 'outputTokens', 0);
        calls = praxo.CandidateInternal.opt(response, 'toolCalls', {});
        if ~praxo.CandidateInternal.valid_limit(input_tokens) || ...
                ~praxo.CandidateInternal.valid_limit(output_tokens) || ~iscell(calls)
            failure = praxo.CandidateInternal.boundary_failure('MODEL_RESPONSE', ...
                'model.generate', []);
            info = praxo.lifecycle.core('error_info', failure);
            praxo.lifecycle.core('emit_end', lifecycle_observer, 'modelAttempt', ...
                lifecycle_scope, current_model_action, model_attempt, info);
            stop_model_action(failure);
            finished = true;
            return;
        end
        praxo.lifecycle.core('emit_end', lifecycle_observer, 'modelAttempt', ...
            lifecycle_scope, current_model_action, model_attempt, []);
        stop_model_action([]);
        praxo.CandidateInternal.emit_stream(on_stream, result.runId, session_id, ...
            'messages', step, response);
        result.steps = step;
        result.inputTokens = result.inputTokens + input_tokens;
        result.outputTokens = result.outputTokens + output_tokens;
        if max_tokens > 0 && result.inputTokens + result.outputTokens > max_tokens
            failure = praxo.CandidateInternal.boundary_failure('AGENT_MAX_TOKENS', ...
                'run.execute', []);
            finished = true;
            return;
        end
        if isempty(calls)
            output = response.content;
            if ~isempty(structured)
                [output, code] = praxo.structured_apply(structured, response.content);
                if ~isempty(code)
                    failure = praxo.CandidateInternal.boundary_failure(code, ...
                        'model.generate', []);
                    finished = true;
                    return;
                end
            end
            result.output = output;
            finished = true;
            return;
        end
        prepared = cell(1, numel(calls));
        for i = 1:numel(calls)
            [prepared{i}, failure] = prepare_call(calls{i}, i, step);
            if ~isempty(failure)
                finished = true;
                return;
            end
        end
        effective_calls = cell(1, numel(prepared));
        for i = 1:numel(prepared)
            effective_calls{i} = praxo.CandidateInternal.call_message(prepared{i}.call);
        end
        messages{end + 1} = struct('role', 'assistant', 'content', response.content, ...
            'toolCalls', {effective_calls});
        result.messages = messages;
        first_error = [];
        for i = 1:numel(prepared)
            item = prepared{i};
            tool_action = [run_id ':tool:' num2str(step) ':' num2str(i)];
            if item.skip
                value = item.result;
                tool_failure = [];
            else
                task_start = struct('status', 'start', 'name', item.call.name);
                task_start.arguments = item.call.arguments;
                praxo.CandidateInternal.emit_stream(on_stream, result.runId, ...
                    session_id, 'tasks', step, task_start);
                [result, sink_failure] = praxo.CandidateInternal.emit_event(on_event, ...
                    result, 'tool.call', [], []);
                if ~isempty(sink_failure)
                    failure = sink_failure;
                    finished = true;
                    return;
                end
                result.toolInvocations = result.toolInvocations + 1;
                if praxo.CandidateInternal.deadline_expired()
                    failure = praxo.CandidateInternal.boundary_failure( ...
                        'AGENT_DEADLINE_EXCEEDED', 'run.execute', []);
                    finished = true;
                    return;
                end
                praxo.lifecycle.core('emit_start', lifecycle_observer, 'toolAction', ...
                    lifecycle_scope, tool_action, '');
                tool_attempt = praxo.lifecycle.core('next_attempt', run_id, ...
                    tool_action, 'tool');
                praxo.lifecycle.core('emit_start', lifecycle_observer, 'toolAttempt', ...
                    lifecycle_scope, tool_action, tool_attempt);
                try
                    value = registry_tools{item.index}.invoke(item.call.arguments);
                    tool_failure = [];
                    praxo.lifecycle.core('emit_end', lifecycle_observer, 'toolAttempt', ...
                        lifecycle_scope, tool_action, tool_attempt, []);
                    praxo.lifecycle.core('emit_end', lifecycle_observer, 'toolAction', ...
                        lifecycle_scope, tool_action, '', []);
                    task_end = struct('status', 'end', 'name', item.call.name);
                    task_end.result = value;
                    praxo.CandidateInternal.emit_stream(on_stream, result.runId, ...
                        session_id, 'tasks', step, task_end);
                catch err
                    value = [];
                    tool_failure = praxo.candidate_classify(err, 'tool.invoke');
                    tool_error = praxo.lifecycle.core('error_info', tool_failure);
                    praxo.lifecycle.core('emit_end', lifecycle_observer, 'toolAttempt', ...
                        lifecycle_scope, tool_action, tool_attempt, tool_error);
                    praxo.lifecycle.core('emit_end', lifecycle_observer, 'toolAction', ...
                        lifecycle_scope, tool_action, '', tool_error);
                    task_end = struct('status', 'end', 'name', item.call.name, ...
                        'result', praxo.json_make_null(), 'error', err.message);
                    praxo.CandidateInternal.emit_stream(on_stream, result.runId, ...
                        session_id, 'tasks', step, task_end);
                end
            end
            if ~isempty(on_tool_result)
                try
                    on_tool_result(item.call, value, tool_failure);
                catch err
                    if isempty(first_error)
                        first_error = praxo.candidate_classify(err, 'hook.invoke');
                    end
                end
            end
            if ~isempty(tool_failure) && isempty(first_error)
                first_error = tool_failure;
            end
            if isempty(tool_failure) && isempty(first_error)
                if pii
                    value = praxo.redact_value(value);
                end
                try
                    content = praxo.encode_json(value);
                catch err
                    failure = praxo.candidate_classify(err, 'tool.result');
                    finished = true;
                    return;
                end
                messages{end + 1} = struct('role', 'tool', 'content', content, ...
                    'toolId', item.call.id);
                result.messages = messages;
                praxo.CandidateInternal.emit_stream(on_stream, result.runId, ...
                    session_id, 'updates', step, ...
                    struct('messages', numel(messages), 'tool', item.call.name));
            end
        end
        if ~isempty(first_error)
            failure = first_error;
            finished = true;
            return;
        end
    end
    failure = praxo.CandidateInternal.boundary_failure('AGENT_MAX_STEPS', 'run.execute', []);
    finished = true;
    end

    function [item, failure] = prepare_call(raw, call_index, step_index)
    item = struct('call', raw, 'skip', false, 'result', [], 'index', 0);
    failure = [];
    call = raw;
    if ~valid_call(call)
        failure = praxo.CandidateInternal.boundary_failure('MODEL_RESPONSE', ...
            'model.generate', []);
        return;
    end
    [call, failure] = praxo.CandidateInternal.apply_tool_middleware(tool_middleware, call);
    if ~isempty(failure)
        return;
    end
    if ~valid_call(call)
        failure = praxo.CandidateInternal.boundary_failure('MODEL_RESPONSE', ...
            'model.generate', []);
        return;
    end
    if isfield(call, 'skip') && islogical(call.skip) && isscalar(call.skip) && call.skip
        item.skip = true;
        if isfield(call, 'result')
            item.result = call.result;
        end
    end
    item.call = call;
    if ~isempty(selection)
        code = praxo.check_tool_selected(selection, call.name);
        if ~isempty(code)
            failure = praxo.CandidateInternal.boundary_failure(code, 'tool.authorize', []);
            return;
        end
    end
    if ~any(strcmp(scope, call.name))
        failure = praxo.CandidateInternal.boundary_failure('AGENT_TOOL_NOT_ALLOWED', ...
            'tool.authorize', []);
        return;
    end
    index = find(strcmp(registry_names, call.name), 1);
    if isempty(index)
        failure = praxo.CandidateInternal.boundary_failure('TOOL_NOT_FOUND', ...
            'tool.resolve', []);
        return;
    end
    item.index = index;
    tool_action = [run_id ':tool:' num2str(step_index) ':' num2str(call_index)];
    policy_attempt = praxo.lifecycle.core('next_attempt', run_id, ...
        tool_action, 'policy');
    praxo.lifecycle.core('emit_start', lifecycle_observer, 'policy', ...
        lifecycle_scope, tool_action, policy_attempt);
    [allowed, reason, failure] = praxo.CandidateInternal.authorize(policy, 'tool.invoke', ...
        session_id, call.name, call.arguments);
    if ~isempty(failure)
        info = praxo.lifecycle.core('error_info', failure);
        praxo.lifecycle.core('emit_end', lifecycle_observer, 'policy', ...
            lifecycle_scope, tool_action, policy_attempt, info);
        return;
    end
    if ~allowed
        failure = praxo.CandidateInternal.boundary_failure('AGENT_POLICY_DENIED', ...
            'policy.authorize', praxo.contract04.policy_cause(reason));
        info = praxo.lifecycle.core('error_info', failure);
        praxo.lifecycle.core('emit_end', lifecycle_observer, 'policy', ...
            lifecycle_scope, tool_action, policy_attempt, info);
        return;
    end
    praxo.lifecycle.core('emit_end', lifecycle_observer, 'policy', ...
        lifecycle_scope, tool_action, policy_attempt, []);
    if ~item.skip && ~isempty(limit)
        [limit, code] = praxo.call_limit_tool(limit);
        if ~isempty(code)
            failure = praxo.CandidateInternal.boundary_failure(code, 'tool.invoke', []);
            return;
        end
    end
    if ~item.skip && any(strcmp(interrupt_on, call.name))
        if isempty(on_decision) && isempty(on_interrupt)
            failure = praxo.CandidateInternal.boundary_failure('AGENT_INTERRUPT_UNHANDLED', ...
                'approval.decide', []);
            return;
        end
        [result, sink_failure] = praxo.CandidateInternal.emit_event(on_event, result, ...
            'tool.interrupt', [], []);
        if ~isempty(sink_failure)
            failure = sink_failure;
            return;
        end
        original_name = call.name;
        original_args = praxo.encode_json(call.arguments);
        interrupt = struct('runId', result.runId, 'sessionId', session_id, 'call', call);
        if ~isempty(on_decision)
            try
                decision = on_decision(interrupt);
            catch err
                failure = praxo.candidate_classify(err, 'approval.decide');
                return;
            end
            if ~isstruct(decision) || ~isscalar(decision) || ...
                    ~isfield(decision, 'action') || ~ischar(decision.action)
                failure = praxo.CandidateInternal.boundary_failure( ...
                    'AGENT_INTERRUPT_DECISION_INVALID', 'approval.decide', []);
                return;
            end
            switch decision.action
                case 'approve'
                    [unchanged, message] = praxo.contract04.approval_integrity( ...
                        call, original_name, original_args);
                    if ~unchanged
                        failure = praxo.CandidateInternal.boundary_failure( ...
                            'AGENT_APPROVAL_DENIED', 'approval.decide', ...
                            struct('identifier', 'praxo:candidate', 'message', message));
                        return;
                    end
                case 'edit'
                    if ~isfield(decision, 'arguments') || ...
                            ~isstruct(decision.arguments) || ~isscalar(decision.arguments) || ...
                            ~isfield(decision.arguments, 'kind') || ...
                            ~ischar(decision.arguments.kind) || ...
                            ~strcmp(decision.arguments.kind, 'object') || ...
                            ~isfield(decision.arguments, 'value')
                        failure = praxo.CandidateInternal.boundary_failure( ...
                            'AGENT_INTERRUPT_DECISION_INVALID', 'approval.decide', []);
                        return;
                    end
                    call.arguments = decision.arguments;
                    [allowed, reason, failure] = praxo.CandidateInternal.authorize(policy, ...
                        'tool.invoke', session_id, call.name, call.arguments);
                    if ~isempty(failure)
                        return;
                    end
                    if ~allowed
                        failure = praxo.CandidateInternal.boundary_failure( ...
                            'AGENT_POLICY_DENIED', 'policy.authorize', ...
                            praxo.contract04.policy_cause(reason));
                        return;
                    end
                case 'reject'
                    failure = praxo.CandidateInternal.boundary_failure( ...
                        'AGENT_APPROVAL_DENIED', 'approval.decide', ...
                        struct('identifier', 'praxo:candidate', 'message', 'denied by approval'));
                    return;
                case 'respond'
                    response_text = '';
                    if isfield(decision, 'response') && ischar(decision.response)
                        response_text = decision.response;
                    end
                    item.skip = true;
                    item.result = praxo.json_make_string(response_text);
                otherwise
                    failure = praxo.CandidateInternal.boundary_failure( ...
                        'AGENT_INTERRUPT_DECISION_INVALID', 'approval.decide', []);
                    return;
            end
        else
            try
                approved = on_interrupt(interrupt);
            catch err
                failure = praxo.candidate_classify(err, 'approval.decide');
                return;
            end
            if ~islogical(approved) || ~isscalar(approved)
                failure = praxo.CandidateInternal.boundary_failure( ...
                    'AGENT_INTERRUPT_DECISION_INVALID', 'approval.decide', []);
                return;
            end
            if ~approved
                failure = praxo.CandidateInternal.boundary_failure( ...
                    'AGENT_APPROVAL_DENIED', 'approval.decide', ...
                    struct('identifier', 'praxo:candidate', 'message', 'denied by approval'));
                return;
            end
            [unchanged, message] = praxo.contract04.approval_integrity( ...
                call, original_name, original_args);
            if ~unchanged
                failure = praxo.CandidateInternal.boundary_failure( ...
                    'AGENT_APPROVAL_DENIED', 'approval.decide', ...
                    struct('identifier', 'praxo:candidate', 'message', message));
                return;
            end
        end
    end
    item.call = call;
    if item.skip && isempty(item.result)
        item.result = praxo.json_make_null();
    end
    end
end

function valid = valid_call(call)
valid = isstruct(call) && isscalar(call) && isfield(call, 'id') && ...
    ischar(call.id) && isfield(call, 'name') && ischar(call.name) && ...
    isfield(call, 'arguments') && isstruct(call.arguments) && ...
    isscalar(call.arguments) && isfield(call.arguments, 'kind') && ...
    ischar(call.arguments.kind) && strcmp(call.arguments.kind, 'object') && ...
    isfield(call.arguments, 'value');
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
