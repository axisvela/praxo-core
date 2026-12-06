function result = candidate_run(source, prompt, sessionId)
if nargin < 3
    sessionId = [];
end
try
    effective = prepare(source);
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
tools = praxo.CandidateInternal.opt(source, 'tools', {});
if ~iscell(tools)
    praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
        'candidate: tools must be a cell array');
end
policy = praxo.CandidateInternal.opt(source, 'policy', []);
if ~isempty(policy) && ~isa(policy, 'function_handle')
    praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
        'candidate: policy must be a function handle');
end
for name = {'onInterruptDecision', 'onInterrupt', 'onDelta', 'onEvent', ...
        'streamingModel', 'cancellation', 'onToolResult', 'onBeforeComplete', 'cleanup'}
    handler = praxo.CandidateInternal.opt(source, name{1}, []);
    if ~isempty(handler) && ~isa(handler, 'function_handle')
        praxo.candidate_error('AGENT_INVALID_OPTIONS', 'run.validate', ...
            ['candidate: ' name{1} ' must be a function handle']);
    end
end
validate_middleware(praxo.CandidateInternal.opt(source, 'modelMiddleware', {}), ...
    'modelMiddleware');
validate_middleware(praxo.CandidateInternal.opt(source, 'toolMiddleware', {}), ...
    'toolMiddleware');
max_steps = praxo.CandidateInternal.opt(source, 'maxSteps', 8);
max_tokens = praxo.CandidateInternal.opt(source, 'maxTokens', 0);
if ~praxo.CandidateInternal.valid_limit(max_steps) || max_steps < 1 || ~praxo.CandidateInternal.valid_limit(max_tokens)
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
legacy = praxo.CandidateInternal.legacy_names(praxo.CandidateInternal.opt(source, 'allowedTools', {}));
if ~isempty(legacy)
    resolved = resolved(ismember(resolved, legacy));
end
resolved = praxo.CandidateInternal.unique_stable(resolved);
effective = source;
effective.scope = resolved;
effective.allowedTools = resolved;
effective.requirePolicy = false;
effective.requireToolScope = false;
effective.allowNoPolicy = allow_no_policy;
effective.allowAllTools = allow_all_tools;
end

function result = execute(effective, prompt)
model = effective.model;
policy = praxo.CandidateInternal.opt(effective, 'policy', []);
tools = praxo.CandidateInternal.opt(effective, 'tools', {});
scope = praxo.CandidateInternal.opt(effective, 'scope', {});
selection = praxo.CandidateInternal.opt(effective, 'toolSelection', []);
limit = praxo.CandidateInternal.opt(effective, 'callLimit', []);
pii = logical(praxo.CandidateInternal.opt(effective, 'pii', false));
structured = praxo.CandidateInternal.opt(effective, 'structuredOutput', []);
on_delta = praxo.CandidateInternal.opt(effective, 'onDelta', []);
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
    'runId', 'candidate-run-1', 'sessionId', session_id, 'events', {{}}, ...
    'toolInvocations', 0, 'errorCode', '', 'errorMessage', '', 'failure', [], ...
    'outcome', [], 'secondaryFailures', {{}}, 'messages', {messages});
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
result.outcome = praxo.candidate_outcome([]);
[result, sink_failure] = praxo.CandidateInternal.emit_event(on_event, result, ...
    'run.completed', [], []);
if ~isempty(sink_failure)
    result.failure = sink_failure;
    result.errorCode = sink_failure.code;
    result.errorMessage = praxo.CandidateInternal.failure_message(sink_failure);
    result.outcome = praxo.candidate_outcome(sink_failure);
end

    function fail(failure)
    result = praxo.CandidateInternal.fail_primary(on_event, result, failure);
    end

    function [failure, finished] = loop()
    failure = [];
    finished = false;
    for step = 1:max_steps
        if ~isempty(cancellation)
            failure = praxo.CandidateInternal.check_cancel(cancellation);
            if ~isempty(failure)
                finished = true;
                return;
            end
        end
        [allowed, ~, failure] = praxo.CandidateInternal.authorize(policy, ...
            'model.generate', session_id, '', praxo.json_make_null());
        if ~isempty(failure)
            finished = true;
            return;
        end
        if ~allowed
            failure = praxo.CandidateInternal.boundary_failure('AGENT_POLICY_DENIED', ...
                'policy.authorize', []);
            finished = true;
            return;
        end
        if ~isempty(limit)
            [limit, code] = praxo.call_limit_model(limit);
            if ~isempty(code)
                failure = praxo.CandidateInternal.boundary_failure(code, 'model.generate', []);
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
                finished = true;
                return;
            end
            callback = @(delta) praxo.CandidateInternal.deliver_delta(on_delta, delta);
            request.onDelta = callback;
        end
        [response, failure] = praxo.CandidateInternal.call_model(model, request, ...
            streaming, callback, model_middleware);
        if ~isempty(failure)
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
            finished = true;
            return;
        end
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
            [prepared{i}, failure] = prepare_call(calls{i});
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
            if item.skip
                value = item.result;
                tool_failure = [];
            else
                result.toolInvocations = result.toolInvocations + 1;
                try
                    value = registry_tools{item.index}.invoke(item.call.arguments);
                    tool_failure = [];
                catch err
                    value = [];
                    tool_failure = praxo.candidate_classify(err, 'tool.invoke');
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

    function [item, failure] = prepare_call(raw)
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
    [allowed, ~, failure] = praxo.CandidateInternal.authorize(policy, 'tool.invoke', ...
        session_id, call.name, call.arguments);
    if ~isempty(failure)
        return;
    end
    if ~allowed
        failure = praxo.CandidateInternal.boundary_failure('AGENT_POLICY_DENIED', ...
            'policy.authorize', []);
        return;
    end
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
                    [allowed, ~, failure] = praxo.CandidateInternal.authorize(policy, ...
                        'tool.invoke', session_id, call.name, call.arguments);
                    if ~isempty(failure)
                        return;
                    end
                    if ~allowed
                        failure = praxo.CandidateInternal.boundary_failure( ...
                            'AGENT_POLICY_DENIED', 'policy.authorize', []);
                        return;
                    end
                case 'reject'
                    failure = praxo.CandidateInternal.boundary_failure( ...
                        'AGENT_APPROVAL_DENIED', 'approval.decide', []);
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
                    'AGENT_APPROVAL_DENIED', 'approval.decide', []);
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
