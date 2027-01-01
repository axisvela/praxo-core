function varargout = core(action, varargin)
switch action
    case 'observer'
        varargout{1} = observer_of(varargin{1});
    case 'emit'
        emit(varargin{1}, varargin{2});
    case 'scope'
        varargout{1} = struct('runId', varargin{1}, 'rootRunId', varargin{2}, ...
            'parentRunId', varargin{3}, 'sessionId', varargin{4}, ...
            'observer', varargin{5});
    case 'event'
        varargout{1} = make_event(varargin{1}, varargin{2}, varargin{3}, ...
            varargin{4}, varargin{5}, varargin{6});
    case 'emit_start'
        event = make_event(varargin{2}, 'start', varargin{3}, ...
            varargin{4}, varargin{5}, []);
        emit(varargin{1}, event);
    case 'emit_end'
        event = make_event(varargin{2}, 'end', varargin{3}, ...
            varargin{4}, varargin{5}, varargin{6});
        emit(varargin{1}, event);
    case 'next_attempt'
        varargout{1} = next_attempt(varargin{1}, varargin{2}, varargin{3});
    case 'release'
        release_run(varargin{1});
    case 'start_run'
        start_run(varargin{1}, varargin{2}, varargin{3});
    case 'end_run'
        end_run(varargin{1}, varargin{2});
    case 'cleanup_run'
        cleanup_run(varargin{1});
    case 'error_info'
        if numel(varargin) > 1
            operation = varargin{2};
        else
            operation = '';
        end
        varargout{1} = error_info(varargin{1}, operation);
    case 'outcome'
        varargout{1} = outcome_of(varargin{1});
    case 'now'
        varargout{1} = now_seconds();
    case 'span_name'
        varargout{1} = span_name(varargin{1});
    otherwise
        error('praxo:lifecycle', 'unknown lifecycle helper action');
end
end

function observer = observer_of(options)
observer = [];
if ~isstruct(options) || ~isscalar(options)
    return;
end
names = {'lifecycleObserver', 'lifecycle', 'Lifecycle'};
for index = 1:numel(names)
    name = names{index};
    if isfield(options, name) && ~isempty(options.(name))
        observer = options.(name);
        return;
    end
end
end

function emit(observer, event)
if isempty(observer)
    return;
end
try
    if isa(observer, 'function_handle')
        observer(event);
    elseif isstruct(observer) && isscalar(observer) && ...
            isfield(observer, 'observe') && isa(observer.observe, 'function_handle')
        observer.observe(event);
    elseif isobject(observer)
        observer.observe(event);
    end
catch
end
end

function event = make_event(kind, phase, scope, action_id, attempt_id, err)
if nargin < 4 || isempty(action_id), action_id = ''; end
if nargin < 5 || isempty(attempt_id), attempt_id = ''; end
if nargin < 6, err = []; end
err = error_info(err, '');
event = struct('kind', kind, 'phase', phase, 'runId', scope.runId, ...
    'rootRunId', scope.rootRunId, 'parentRunId', scope.parentRunId, ...
    'actionId', action_id, 'attemptId', attempt_id, ...
    'sessionId', scope.sessionId, 'at', now_seconds(), ...
    'outcome', '', 'error', []);
if ~isempty(err)
    event.outcome = outcome_of(err);
    event.error = err;
elseif strcmp(phase, 'end')
    event.outcome = 'completed';
end
end

function info = error_info(failure, operation)
info = [];
if isempty(failure)
    return;
end
if isstruct(failure)
    if isfield(failure, 'code') && ischar(failure.code) && ~isempty(failure.code)
        code = failure.code;
        category = '';
        owner = '';
        if isfield(failure, 'category') && ischar(failure.category)
            category = failure.category;
        end
        if isfield(failure, 'operation') && ischar(failure.operation)
            owner = failure.operation;
        end
        if isempty(category) || isempty(owner)
            [mapped_category, mapped_owner] = classify_code(code);
            if isempty(category), category = mapped_category; end
            if isempty(owner), owner = mapped_owner; end
        end
    elseif isfield(failure, 'identifier') && ischar(failure.identifier)
        code = failure.identifier;
        if strncmp(code, 'praxo:', 6)
            code = code(7:end);
        else
            code = 'EXECUTION_INTERNAL';
        end
        [category, owner] = classify_code(code);
    else
        return;
    end
elseif ischar(failure)
    code = failure;
    [category, owner] = classify_code(code);
else
    return;
end
if ~isempty(operation)
    owner = operation;
end
if isempty(category), category = 'internal'; end
if isempty(owner), owner = 'run.execute'; end
info = struct('code', code, 'category', category, 'operation', owner);
end

function [category, owner] = classify_code(code)
category = 'internal';
owner = 'run.execute';
switch code
    case {'AGENT_POLICY_DENIED', 'AGENT_APPROVAL_DENIED'}
        category = 'governance'; owner = 'policy.authorize';
    case 'AGENT_TOOL_NOT_ALLOWED'
        category = 'governance'; owner = 'tool.authorize';
    case 'AGENT_TOOL_NOT_SELECTED'
        category = 'governance'; owner = 'tool.authorize';
    case {'AGENT_INTERRUPT_UNHANDLED', 'AGENT_INTERRUPT_DECISION_INVALID'}
        category = 'configuration'; owner = 'approval.decide';
    case {'AGENT_CANCELLED', 'AGENT_ABORTED'}
        category = 'lifecycle'; owner = 'run.execute';
    case 'AGENT_DEADLINE_EXCEEDED'
        category = 'lifecycle'; owner = 'run.execute';
    case {'AGENT_MAX_STEPS', 'AGENT_MAX_TOKENS'}
        category = 'resource'; owner = 'run.execute';
    case 'AGENT_TOOL_CALL_LIMIT'
        category = 'resource'; owner = 'tool.invoke';
    case 'AGENT_CONTEXT_BUDGET'
        category = 'resource'; owner = 'context.prepare';
    case {'AGENT_INVALID_OPTIONS', 'AGENT_MODEL_REQUIRED', ...
            'AGENT_POLICY_REQUIRED', 'AGENT_TOOL_SCOPE_REQUIRED'}
        category = 'configuration'; owner = 'run.validate';
    case {'AGENT_POLICY_FAILED', 'POLICY_ERROR'}
        category = 'governance'; owner = 'policy.authorize';
    case {'MODEL_ERROR', 'AGENT_MODEL_FAILED', 'MODEL_RESPONSE', ...
            'MODEL_OPERATION_UNSUPPORTED'}
        category = 'model'; owner = 'model.generate';
    case {'TOOL_ERROR', 'TOOL_NOT_FOUND', 'TOOL_RESULT', ...
            'TOOL_INVOCATION_FAILED'}
        category = 'tool'; owner = 'tool.invoke';
    case {'SINK_DELIVERY_FAILED', 'STREAM_DELIVERY_FAILED'}
        category = 'transport'; owner = 'sink.emit';
    case {'HOOK_FAILED', 'MIDDLEWARE_FAILED', 'MIDDLEWARE_ERROR'}
        category = 'internal'; owner = 'hook.invoke';
    case {'AGENT_MODEL_TOOL_MISMATCH'}
        category = 'model'; owner = 'model.generate';
end
end

function value = outcome_of(err)
value = 'completed';
if isempty(err)
    return;
end
if isstruct(err) && isfield(err, 'code')
    code = err.code;
elseif ischar(err)
    code = err;
else
    code = '';
end
if any(strcmp(code, {'AGENT_POLICY_DENIED', 'AGENT_APPROVAL_DENIED'}))
    value = 'policy-denied';
elseif strcmp(code, 'AGENT_CANCELLED') || strcmp(code, 'AGENT_ABORTED')
    value = 'cancelled';
elseif strcmp(code, 'AGENT_DEADLINE_EXCEEDED')
    value = 'timeout';
elseif ~isempty(code)
    value = 'failed';
end
end

function attempt_id = next_attempt(run_id, action_id, attempt_kind)
global PRAXO_LIFECYCLE_SEQUENCE
if isempty(PRAXO_LIFECYCLE_SEQUENCE) || ~isa(PRAXO_LIFECYCLE_SEQUENCE, 'containers.Map')
    PRAXO_LIFECYCLE_SEQUENCE = containers.Map('KeyType', 'char', 'ValueType', 'any');
end
if isKey(PRAXO_LIFECYCLE_SEQUENCE, run_id)
    sequence = PRAXO_LIFECYCLE_SEQUENCE(run_id);
else
    sequence = 0;
end
sequence = sequence + 1;
PRAXO_LIFECYCLE_SEQUENCE(run_id) = sequence;
attempt_id = [action_id ':' attempt_kind ':' num2str(sequence)];
end

function release_run(run_id)
global PRAXO_LIFECYCLE_SEQUENCE
if ~isempty(PRAXO_LIFECYCLE_SEQUENCE) && ...
        isa(PRAXO_LIFECYCLE_SEQUENCE, 'containers.Map') && ...
        isKey(PRAXO_LIFECYCLE_SEQUENCE, run_id)
    remove(PRAXO_LIFECYCLE_SEQUENCE, run_id);
end
end

function start_run(run_id, scope, observer)
global PRAXO_LIFECYCLE_RUNS
if isempty(PRAXO_LIFECYCLE_RUNS) || ~isa(PRAXO_LIFECYCLE_RUNS, 'containers.Map')
    PRAXO_LIFECYCLE_RUNS = containers.Map('KeyType', 'char', 'ValueType', 'any');
end
if isempty(observer)
    return;
end
event = make_event('run', 'start', scope, '', '', []);
emit(observer, event);
PRAXO_LIFECYCLE_RUNS(run_id) = struct('observer', observer, 'scope', scope, ...
    'ended', false);
end

function end_run(run_id, failure)
global PRAXO_LIFECYCLE_RUNS
if isempty(PRAXO_LIFECYCLE_RUNS) || ~isa(PRAXO_LIFECYCLE_RUNS, 'containers.Map') || ...
        ~isKey(PRAXO_LIFECYCLE_RUNS, run_id)
    return;
end
active = PRAXO_LIFECYCLE_RUNS(run_id);
if active.ended
    remove(PRAXO_LIFECYCLE_RUNS, run_id);
    release_run(run_id);
    return;
end
active.ended = true;
PRAXO_LIFECYCLE_RUNS(run_id) = active;
info = error_info(failure, '');
event = make_event('run', 'end', active.scope, '', '', info);
emit(active.observer, event);
remove(PRAXO_LIFECYCLE_RUNS, run_id);
release_run(run_id);
end

function cleanup_run(run_id)
global PRAXO_LIFECYCLE_RUNS
if ~isempty(PRAXO_LIFECYCLE_RUNS) && ...
        isa(PRAXO_LIFECYCLE_RUNS, 'containers.Map') && ...
        isKey(PRAXO_LIFECYCLE_RUNS, run_id)
    end_run(run_id, []);
else
    release_run(run_id);
end
end

function value = now_seconds()
value = (now() - 719529) * 86400;
end

function name = span_name(kind)
switch kind
    case 'run'
        name = 'agent.run';
    case 'policy'
        name = 'policy.evaluate';
    case 'modelAction'
        name = 'model.generate';
    case 'modelAttempt'
        name = 'model.attempt';
    case 'toolAction'
        name = 'tool.invoke';
    case 'toolAttempt'
        name = 'tool.attempt';
    otherwise
        name = 'execution.unknown';
end
end
