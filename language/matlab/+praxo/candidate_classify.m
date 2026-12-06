function failure = candidate_classify(error, operation)
if nargin < 2 || isempty(operation)
    operation = 'run.execute';
end
failure = struct('code', '', 'category', '', 'operation', '', 'cause', error);
identifier = error_identifier(error);
prefix = 'praxo:candidate:';
if strncmp(identifier, prefix, numel(prefix))
    rest = identifier(numel(prefix) + 1:end);
    split = find(rest == ':', 1);
    if isempty(split)
        failure.code = rest;
        failure.operation = operation;
    else
        failure.code = rest(1:split - 1);
        failure.operation = strrep(rest(split + 1:end), '_', '.');
    end
    failure.category = known_category(failure.code);
    if isempty(failure.category)
        failure.category = 'internal';
    end
    return;
end
if strncmp(identifier, 'praxo:', 6)
    code = identifier(7:end);
    [category, owner, multi] = known_entry(code);
    if ~isempty(category)
        if ~isempty(owner)
            failure.code = code;
            failure.category = category;
            failure.operation = owner;
            return;
        end
        if ~isempty(multi) && any(strcmp(multi, operation))
            failure.code = code;
            failure.category = category;
            failure.operation = operation;
            return;
        end
    end
end
[code, category, operation] = fallback_entry(operation);
failure.code = code;
failure.category = category;
failure.operation = operation;
end

function identifier = error_identifier(error)
identifier = '';
if isstruct(error)
    if isfield(error, 'identifier')
        identifier = error.identifier;
    end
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

function category = known_category(code)
[category, ~, ~] = known_entry(code);
end

function [category, owner, multi] = known_entry(code)
category = '';
owner = '';
multi = {};
switch code
    case 'AGENT_MODEL_REQUIRED'
        category = 'configuration'; owner = 'run.validate';
    case 'AGENT_POLICY_REQUIRED'
        category = 'configuration'; owner = 'run.validate';
    case 'AGENT_TOOL_SCOPE_REQUIRED'
        category = 'configuration'; owner = 'run.validate';
    case 'AGENT_INVALID_OPTIONS'
        category = 'configuration'; owner = 'run.validate';
    case 'AGENT_POLICY_DENIED'
        category = 'governance'; owner = 'policy.authorize';
    case 'AGENT_TOOL_NOT_ALLOWED'
        category = 'governance'; owner = 'tool.authorize';
    case 'AGENT_TOOL_NOT_SELECTED'
        category = 'governance'; owner = 'tool.authorize';
    case 'AGENT_INTERRUPT_UNHANDLED'
        category = 'configuration'; owner = 'approval.decide';
    case 'AGENT_INTERRUPT_DECISION_INVALID'
        category = 'governance'; owner = 'approval.decide';
    case 'TOOL_NOT_FOUND'
        category = 'tool'; owner = 'tool.resolve';
    case 'TOOL_RESULT'
        category = 'tool'; owner = 'tool.result';
    case 'AGENT_MAX_STEPS'
        category = 'resource'; owner = 'run.execute';
    case 'AGENT_MAX_TOKENS'
        category = 'resource'; owner = 'run.execute';
    case 'AGENT_CONTEXT_BUDGET'
        category = 'resource'; owner = 'context.prepare';
    case 'AGENT_TOOL_CALL_LIMIT'
        category = 'resource'; owner = 'tool.invoke';
    case 'AGENT_SUBAGENT_UPDATE_UNSUPPORTED'
        category = 'lifecycle'; owner = 'subagent.update';
    case 'AGENT_RUBRIC_FAILED'
        category = 'governance'; owner = 'evaluation.grade';
    case 'CHECKPOINT_TYPE_NOT_ALLOWED'
        category = 'governance'; owner = 'checkpoint.decode';
    case 'HTTP_BODY_TOO_LARGE'
        category = 'resource'; owner = 'http.read';
    case 'PLUGIN_NOT_ACTIVE'
        category = 'lifecycle'; owner = 'plugin.transition';
    case 'PLUGIN_INVALID_TRANSITION'
        category = 'lifecycle'; owner = 'plugin.transition';
    case 'PLUGIN_DRAIN_TIMEOUT'
        category = 'lifecycle'; owner = 'plugin.drain';
    case 'PLUGIN_DRAIN_CANCELED'
        category = 'lifecycle'; owner = 'plugin.drain';
    case 'PLUGIN_INFLIGHT_UNDERFLOW'
        category = 'internal'; owner = 'plugin.release';
    case 'AGENT_ABORTED'
        category = 'lifecycle'; owner = 'run.execute';
    case 'AGENT_MIDDLEWARE'
        category = 'internal'; owner = 'middleware.invoke';
    case 'AGENT_OFFLOAD'
        category = 'internal'; owner = 'tool.result';
    case 'PRAXO_ERROR'
        category = 'internal'; owner = 'run.execute';
    case 'CHECKPOINT_ERROR'
        category = 'lifecycle'; owner = 'checkpoint.store';
    case 'PLUGIN_INVALID_MANIFEST'
        category = 'configuration'; owner = 'plugin.validate';
    case 'MCP_ERROR'
        category = 'transport'; owner = 'mcp.call';
    case 'MCP_PROTOCOL'
        category = 'transport'; owner = 'mcp.call';
    case 'MCP_TRANSPORT'
        category = 'transport'; owner = 'mcp.call';
    case 'MCP_HANDSHAKE'
        category = 'transport'; owner = 'mcp.call';
    case 'MCP_PAGINATION'
        category = 'transport'; owner = 'mcp.call';
    case 'MCP_DUPLICATE_TOOL'
        category = 'configuration'; owner = 'mcp.call';
    case 'MCP_TOOL_ERROR'
        category = 'tool'; owner = 'mcp.call';
    case 'MCP_RPC'
        category = 'transport'; owner = 'mcp.call';
    case 'MCP_TIMEOUT'
        category = 'transport'; owner = 'mcp.call';
    case 'MCP_CLOSED'
        category = 'lifecycle'; owner = 'mcp.call';
    case 'MCP_CANCELLED'
        category = 'lifecycle'; owner = 'mcp.call';
    case 'AGENT_POLICY_FAILED'
        category = 'governance'; owner = 'policy.authorize';
    case 'TOOL_ARGUMENTS_INVALID'
        category = 'tool'; owner = 'tool.validate';
    case 'TOOL_INVOCATION_FAILED'
        category = 'tool'; owner = 'tool.invoke';
    case 'MIDDLEWARE_FAILED'
        category = 'internal'; owner = 'middleware.invoke';
    case 'HOOK_FAILED'
        category = 'internal'; owner = 'hook.invoke';
    case 'SINK_DELIVERY_FAILED'
        category = 'transport'; owner = 'sink.emit';
    case 'STREAM_DELIVERY_FAILED'
        category = 'transport'; owner = 'stream.deliver';
    case 'EXECUTION_CLEANUP_FAILED'
        category = 'lifecycle'; owner = 'run.cleanup';
    case 'EXECUTION_INTERNAL'
        category = 'internal'; owner = 'run.execute';
    case 'MODEL_CONFIG'
        category = 'configuration'; owner = 'run.validate';
    case 'MODEL_STREAM'
        category = 'model'; owner = 'model.stream';
    case 'AGENT_APPROVAL_DENIED'
        category = 'governance';
        multi = {'approval.decide', 'tool.authorize'};
    case 'POLICY_ERROR'
        category = 'governance';
        multi = {'policy.authorize', 'run.validate'};
    case 'AGENT_CANCELLED'
        category = 'lifecycle';
        multi = {'run.execute', 'model.generate', 'model.stream', 'tool.invoke'};
    case 'AGENT_DEADLINE_EXCEEDED'
        category = 'lifecycle';
        multi = {'run.execute', 'model.generate', 'model.stream', 'tool.invoke'};
    case 'AGENT_STREAM'
        category = 'lifecycle';
        multi = {'model.stream', 'stream.deliver'};
    case 'AGENT_MODEL_CALL_LIMIT'
        category = 'resource';
        multi = {'model.generate', 'model.stream'};
    case 'AGENT_STRUCTURED_OUTPUT'
        category = 'model';
        multi = {'model.generate', 'model.stream', 'middleware.invoke'};
    case 'MODEL_HTTP'
        category = 'transport';
        multi = {'model.generate', 'model.stream'};
    case 'MODEL_RESPONSE'
        category = 'model';
        multi = {'model.generate', 'model.stream'};
    case 'MODEL_OPERATION_UNSUPPORTED'
        category = 'model';
        multi = {'model.generate', 'model.stream'};
    case 'AGENT_MODEL_FAILED'
        category = 'model';
        multi = {'model.generate', 'model.stream'};
end
end

function [code, category, operation] = fallback_entry(name)
operation = name;
switch name
    case 'run.validate'
        code = 'AGENT_INVALID_OPTIONS'; category = 'configuration';
    case 'policy.authorize'
        code = 'AGENT_POLICY_FAILED'; category = 'governance';
    case 'model.generate'
        code = 'AGENT_MODEL_FAILED'; category = 'model';
    case 'model.stream'
        code = 'AGENT_MODEL_FAILED'; category = 'model';
    case 'tool.resolve'
        code = 'TOOL_NOT_FOUND'; category = 'tool';
    case 'tool.invoke'
        code = 'TOOL_INVOCATION_FAILED'; category = 'tool';
    case 'tool.result'
        code = 'TOOL_RESULT'; category = 'tool';
    case 'middleware.invoke'
        code = 'MIDDLEWARE_FAILED'; category = 'internal';
    case 'hook.invoke'
        code = 'HOOK_FAILED'; category = 'internal';
    case 'sink.emit'
        code = 'SINK_DELIVERY_FAILED'; category = 'transport';
    case 'stream.deliver'
        code = 'STREAM_DELIVERY_FAILED'; category = 'transport';
    case 'run.cleanup'
        code = 'EXECUTION_CLEANUP_FAILED'; category = 'lifecycle';
    otherwise
        code = 'EXECUTION_INTERNAL'; category = 'internal';
        operation = 'run.execute';
end
end
