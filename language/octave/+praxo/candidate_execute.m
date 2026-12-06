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
run_id = 'run-1';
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
cancellation = option(options, 'cancellation', []);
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
    'runId', run_id, 'sessionId', session_id, 'events', {{'run.started'}}, ...
    'toolInvocations', 0, 'errorCode', '', 'errorMessage', '', 'messages', {messages});
completed = false;
try
    check_cancelled(cancellation);
    emit(options, 'run.started', session_id, run_id, []);
    for step = 1:max_steps
        check_cancelled(cancellation);
        [allowed, reason] = authorize(options, 'model.generate', session_id, '', ...
            praxo.json_make_null());
        if ~allowed
            denied('model.generate', reason);
        end
        if ~isempty(limit)
            [limit, code] = praxo.call_limit_model(limit);
            if ~isempty(code)
                praxo.candidate_failure('throw', code, 'resource', 'model.generate', []);
            end
        end
        advertised = praxo.candidate_specs(tools, governed, scope_present, legacy);
        if ~isempty(selection)
            advertised = praxo.select_tools(selection, advertised);
        end
        request_value = struct('messages', {messages}, 'tools', {advertised});
        if ~isempty(onDelta)
            request_value.onDelta = onDelta;
        end
        [response, input_tokens, output_tokens, calls] = model_call(options, request_value, onDelta);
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
            result.events{end + 1} = 'run.completed';
            completed = true;
            emit(options, 'run.completed', session_id, run_id, []);
            return;
        end
        for i = 1:numel(calls)
            call = calls{i};
            validate_call(call);
            try
                praxo.encode_json(call.arguments);
            catch err
                praxo.candidate_failure('at', 'model.generate', err);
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
            [allowed, reason] = authorize(options, 'tool.invoke', session_id, ...
                call.name, call.arguments);
            if ~allowed
                denied('tool.invoke', reason);
            end
            if ~isempty(limit)
                [limit, code] = praxo.call_limit_tool(limit);
                if ~isempty(code)
                    praxo.candidate_failure('throw', code, 'resource', 'tool.invoke', []);
                end
            end
            skipped = false;
            content = '';
            if any(strcmp(interrupt_on, call.name))
                [skipped, content, call] = apply_interrupt(options, call, run_id, ...
                    session_id, on_decision, on_interrupt);
                if skipped
                    messages{end + 1} = struct('role', 'tool', 'content', content, ...
                        'toolId', call.id);
                    result.messages = messages;
                    continue;
                end
            end
            result.events{end + 1} = 'tool.call';
            result.toolInvocations = result.toolInvocations + 1;
            value = invoke_tool(tools{index}, call);
            if pii
                value = praxo.redact_value(value);
            end
            content = encode_result(value);
            messages{end + 1} = struct('role', 'tool', 'content', content, 'toolId', call.id);
            result.messages = messages;
        end
    end
    praxo.candidate_failure('throw', 'AGENT_MAX_STEPS', 'resource', 'run.execute', []);
catch err
    result.events{end + 1} = 'run.failed';
    if ~completed
        try
            emit(options, 'run.failed', session_id, run_id, praxo.candidate_failure('project', err));
        catch
        end
    end
    error(err);
end
end

function [response, input_tokens, output_tokens, calls] = model_call(options, request_value, onDelta)
operation = 'model.generate';
if isempty(onDelta)
    response = call_boundary('model.generate', options.model, request_value);
else
    operation = 'model.stream';
    if ~isfield(options, 'streamModel') || ~isa(options.streamModel, 'function_handle')
        praxo.candidate_failure('throw', 'MODEL_OPERATION_UNSUPPORTED', 'model', 'model.stream', []);
    end
    deliver = @(delta) deliver_boundary(onDelta, delta);
    request_value.onDelta = deliver;
    response = call_boundary('model.stream', options.streamModel, request_value, deliver);
end
if ~isstruct(response) || ~isscalar(response) || ~isfield(response, 'content') || ...
        ~ischar(response.content)
    praxo.candidate_failure('throw', 'MODEL_RESPONSE', 'model', operation, []);
end
input_tokens = option(response, 'inputTokens', 0);
output_tokens = option(response, 'outputTokens', 0);
calls = option(response, 'toolCalls', {});
if ~valid_limit(input_tokens) || ~valid_limit(output_tokens) || ~iscell(calls)
    praxo.candidate_failure('throw', 'MODEL_RESPONSE', 'model', operation, []);
end
end

function [skipped, content, call] = apply_interrupt(options, call, run_id, session_id, ...
        on_decision, on_interrupt)
skipped = false;
content = '';
if isempty(on_decision) && isempty(on_interrupt)
    praxo.candidate_failure('throw', 'AGENT_INTERRUPT_UNHANDLED', 'configuration', 'approval.decide', []);
end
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
                'governance', 'approval.decide', []);
        case 'respond'
            response_text = '';
            if isfield(decision, 'response') && ischar(decision.response)
                response_text = decision.response;
            end
            skipped = true;
            try
                content = praxo.encode_json(praxo.json_make_string(response_text));
            catch err
                praxo.candidate_failure('at', 'tool.result', err);
            end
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
        praxo.candidate_failure('throw', 'AGENT_APPROVAL_DENIED', 'governance', 'approval.decide', []);
    end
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
if islogical(decision) && isscalar(decision)
    allowed = decision;
elseif isstruct(decision) && isscalar(decision) && isfield(decision, 'allowed') && ...
        islogical(decision.allowed) && isscalar(decision.allowed)
    allowed = decision.allowed;
    if isfield(decision, 'reason') && ischar(decision.reason)
        reason = decision.reason;
    end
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

function value = call_boundary(operation, fn, varargin)
try
    value = fn(varargin{:});
catch err
    praxo.candidate_failure('at', operation, err);
end
end

function deliver_boundary(fn, delta)
try
    fn(delta);
catch err
    praxo.candidate_failure('at', 'stream.deliver', err);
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
