function varargout = candidate_failure(action, varargin)
switch action
    case 'throw'
        error(make_payload(varargin{1}, varargin{2}, varargin{3}, varargin{4}));
    case 'at'
        rethrow_classified(varargin{1}, varargin{2});
    case 'info'
        varargout{1} = info(varargin{1});
    case 'project'
        item = info(varargin{1});
        varargout{1} = struct('code', item.code, 'category', item.category, ...
            'operation', item.operation);
    otherwise
        error('praxo:candidate', 'unknown candidate failure action');
end
end

function payload = make_payload(code, category, operation, cause)
record = struct('code', code, 'category', category, 'operation', operation, 'cause', cause);
token = praxo.candidate_registry('put', record);
message = code;
if isstruct(cause) && isfield(cause, 'identifier') && ischar(cause.identifier) && ...
        strcmp(cause.identifier, 'praxo:candidate') && isfield(cause, 'message') && ...
        ischar(cause.message) && ~isempty(cause.message)
    message = [code ': ' cause.message];
end
payload = struct('identifier', ['praxo_candidate:' token], 'message', message);
end

function rethrow_classified(operation, err)
[code, category, owner, cause, kind] = identify(err);
if strcmp(kind, 'candidate')
    error(err);
elseif strcmp(kind, 'legacy')
    if isempty(owner)
        owner = operation;
    end
    error(make_payload(code, category, owner, cause));
else
    [code, category, owner] = fallback(operation);
    error(make_payload(code, category, owner, err));
end
end

function item = info(err)
[code, category, operation, cause, kind] = identify(err);
if strcmp(kind, 'none')
    [code, category, operation] = fallback('run.execute');
    cause = err;
end
item = struct('code', code, 'category', category, 'operation', operation, 'cause', cause);
end

function [code, category, operation, cause, kind] = identify(err)
code = '';
category = '';
operation = '';
cause = [];
kind = 'none';
if ~isstruct(err) || ~isscalar(err) || ~isfield(err, 'identifier') || ~ischar(err.identifier)
    return;
end
identifier = err.identifier;
prefix = 'praxo_candidate:';
if strncmp(identifier, prefix, numel(prefix))
    token = identifier(numel(prefix) + 1:end);
    record = praxo.candidate_registry('get', token);
    if ~isempty(record)
        code = record.code;
        category = record.category;
        operation = record.operation;
        cause = record.cause;
        kind = 'candidate';
    end
    return;
end
if strncmp(identifier, 'praxo:', 6)
    [code, category, operation] = legacy(identifier(7:end));
    if ~isempty(code)
        cause = err;
        kind = 'legacy';
    end
end
end

function [code, category, operation] = fallback(operation)
table = {
    'run.validate', 'AGENT_INVALID_OPTIONS', 'configuration';
    'policy.authorize', 'AGENT_POLICY_FAILED', 'governance';
    'model.generate', 'AGENT_MODEL_FAILED', 'model';
    'model.stream', 'AGENT_MODEL_FAILED', 'model';
    'stream.deliver', 'STREAM_DELIVERY_FAILED', 'transport';
    'tool.resolve', 'TOOL_NOT_FOUND', 'tool';
    'tool.invoke', 'TOOL_INVOCATION_FAILED', 'tool';
    'tool.result', 'TOOL_RESULT', 'tool';
    'sink.emit', 'SINK_DELIVERY_FAILED', 'transport';
    'approval.decide', 'AGENT_INTERRUPT_DECISION_INVALID', 'governance';
    'hook.invoke', 'HOOK_FAILED', 'internal';
    'middleware.invoke', 'MIDDLEWARE_FAILED', 'internal';
    'run.execute', 'EXECUTION_INTERNAL', 'internal'
};
index = find(strcmp(table(:, 1), operation), 1);
if isempty(index)
    code = 'EXECUTION_INTERNAL';
    category = 'internal';
    operation = 'run.execute';
else
    code = table{index, 2};
    category = table{index, 3};
end
end

function [code, category, operation] = legacy(name)
switch name
    case 'AGENT_INVALID_OPTIONS'
        code = name; category = 'configuration'; operation = 'run.validate';
    case 'AGENT_POLICY_DENIED'
        code = name; category = 'governance'; operation = 'policy.authorize';
    case 'AGENT_TOOL_NOT_ALLOWED'
        code = name; category = 'governance'; operation = 'tool.authorize';
    case 'AGENT_TOOL_NOT_SELECTED'
        code = name; category = 'governance'; operation = 'tool.authorize';
    case 'AGENT_APPROVAL_DENIED'
        code = name; category = 'governance'; operation = 'approval.decide';
    case 'AGENT_INTERRUPT_UNHANDLED'
        code = name; category = 'configuration'; operation = 'approval.decide';
    case 'AGENT_INTERRUPT_DECISION_INVALID'
        code = name; category = 'governance'; operation = 'approval.decide';
    case 'AGENT_MAX_STEPS'
        code = name; category = 'resource'; operation = 'run.execute';
    case 'AGENT_MAX_TOKENS'
        code = name; category = 'resource'; operation = 'run.execute';
    case 'AGENT_CONTEXT_BUDGET'
        code = name; category = 'resource'; operation = 'context.prepare';
    case 'AGENT_TOOL_CALL_LIMIT'
        code = name; category = 'resource'; operation = 'tool.invoke';
    case 'AGENT_CANCELLED'
        code = name; category = 'lifecycle'; operation = 'run.execute';
    case 'AGENT_DEADLINE_EXCEEDED'
        code = name; category = 'lifecycle'; operation = 'run.execute';
    case 'AGENT_ABORTED'
        code = name; category = 'lifecycle'; operation = 'run.execute';
    case 'TOOL_NOT_FOUND'
        code = name; category = 'tool'; operation = 'tool.resolve';
    case 'TOOL_RESULT'
        code = name; category = 'tool'; operation = 'tool.result';
    otherwise
        code = ''; category = ''; operation = '';
end
end
