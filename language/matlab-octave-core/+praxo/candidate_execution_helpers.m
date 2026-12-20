function varargout = candidate_execution_helpers(action, varargin)
switch action
    case 'outcome_record'
        varargout{1} = outcome_record(varargin{:});
    case 'validate_outcome_record'
        validate_outcome_record(varargin{:});
    case 'record_outcome'
        record_outcome(varargin{:});
    case 'deadline_enter'
        varargout{1} = deadline_enter(varargin{:});
    case 'deadline_leave'
        deadline_leave(varargin{:});
    case 'deadline_active'
        varargout{1} = deadline_active();
    case 'deadline_remaining'
        varargout{1} = deadline_remaining();
    case 'deadline_expired'
        varargout{1} = deadline_expired();
    case 'deadline_owned'
        varargout{1} = deadline_owned();
    case 'attach_secondary'
        varargout{1} = attach_secondary(varargin{:});
    case 'secondary_errors'
        varargout{1} = secondary_errors(varargin{:});
    otherwise
        error('praxo:AGENT_INVALID_OPTIONS', ['unknown execution helper: ' action]);
end
end

function record = outcome_record(run_id, session_id, state, reason)
if ~ischar(run_id) || isempty(strtrim(run_id))
    error('praxo:AGENT_INVALID_OPTIONS', 'execution: outcome run id required');
end
if ~any(strcmp(state, {'succeeded', 'failed', 'cancelled'}))
    error('praxo:AGENT_INVALID_OPTIONS', 'execution: invalid state');
end
if ~ischar(reason) || isempty(strtrim(reason))
    error('praxo:AGENT_INVALID_OPTIONS', 'execution: reason code required');
end
record = struct('runId', run_id, 'sessionId', session_id, ...
    'state', state, 'reason', reason, ...
    'effectCertainty', 'unknown', 'retryAuthorized', false);
validate_outcome_record(record);
end

function validate_outcome_record(record)
if ~isstruct(record) || ~isscalar(record)
    error('praxo:AGENT_INVALID_OPTIONS', 'execution: outcome record must be a struct');
end
fields = {'runId', 'sessionId', 'state', 'reason', 'effectCertainty', 'retryAuthorized'};
for i = 1:numel(fields)
    if ~isfield(record, fields{i})
        error('praxo:AGENT_INVALID_OPTIONS', ['execution: missing ' fields{i}]);
    end
end
if ~ischar(record.runId) || isempty(strtrim(record.runId))
    error('praxo:AGENT_INVALID_OPTIONS', 'execution: outcome run id required');
end
if ~any(strcmp(record.state, {'succeeded', 'failed', 'cancelled'}))
    error('praxo:AGENT_INVALID_OPTIONS', 'execution: invalid state');
end
if ~ischar(record.reason) || isempty(strtrim(record.reason))
    error('praxo:AGENT_INVALID_OPTIONS', 'execution: reason code required');
end
if ~any(strcmp(record.effectCertainty, {'committed', 'no-effect', 'unknown'}))
    error('praxo:AGENT_INVALID_OPTIONS', 'execution: invalid effect certainty');
end
if ~islogical(record.retryAuthorized) || ~isscalar(record.retryAuthorized)
    error('praxo:AGENT_INVALID_OPTIONS', 'execution: retry_authorized must be boolean');
end
if record.retryAuthorized && strcmp(record.effectCertainty, 'unknown')
    error('praxo:AGENT_INVALID_OPTIONS', 'execution: retry requires known effect certainty');
end
end

function record_outcome(ledger, record)
validate_outcome_record(record);
if isa(ledger, 'function_handle')
    ledger(record);
    return;
end
if isstruct(ledger) && isscalar(ledger) && isfield(ledger, 'recordOutcome') && ...
        isa(ledger.recordOutcome, 'function_handle')
    ledger.recordOutcome(record);
    return;
end
error('praxo:AGENT_INVALID_OPTIONS', ...
    'agent: outcome ledger must provide recordOutcome');
end

function state = deadline_enter(timeout_ms)
global PRAXO_CANDIDATE_DEADLINE
if isempty(PRAXO_CANDIDATE_DEADLINE)
    PRAXO_CANDIDATE_DEADLINE = struct('active', false, 'target', 0, 'owned', false);
end
state = PRAXO_CANDIDATE_DEADLINE;
now = datenum(clock);
target = now + max(0, timeout_ms) / 86400000;
if state.active && state.target < target
    target = state.target;
end
PRAXO_CANDIDATE_DEADLINE = struct('active', true, 'target', target, 'owned', true);
end

function deadline_leave(state)
global PRAXO_CANDIDATE_DEADLINE
if isempty(state) || ~isstruct(state) || ~isfield(state, 'active')
    PRAXO_CANDIDATE_DEADLINE = struct('active', false, 'target', 0, 'owned', false);
    return;
end
PRAXO_CANDIDATE_DEADLINE = state;
end

function active = deadline_active()
global PRAXO_CANDIDATE_DEADLINE
active = ~isempty(PRAXO_CANDIDATE_DEADLINE) && PRAXO_CANDIDATE_DEADLINE.active;
end

function value = deadline_remaining()
global PRAXO_CANDIDATE_DEADLINE
if ~deadline_active()
    value = [];
    return;
end
value = max(0, (PRAXO_CANDIDATE_DEADLINE.target - datenum(clock)) * 86400);
end

function expired = deadline_expired()
global PRAXO_CANDIDATE_DEADLINE
expired = deadline_active() && datenum(clock) >= PRAXO_CANDIDATE_DEADLINE.target;
end

function owned = deadline_owned()
global PRAXO_CANDIDATE_DEADLINE
owned = deadline_active() && PRAXO_CANDIDATE_DEADLINE.owned;
end

function primary = attach_secondary(primary, secondary)
global PRAXO_CANDIDATE_SECONDARY
if isempty(primary) || isempty(secondary) || isequal(primary, secondary)
    return;
end
if isempty(PRAXO_CANDIDATE_SECONDARY)
    PRAXO_CANDIDATE_SECONDARY = containers.Map('KeyType', 'char', 'ValueType', 'any');
end
key = error_key(primary);
if isKey(PRAXO_CANDIDATE_SECONDARY, key)
    list = PRAXO_CANDIDATE_SECONDARY(key);
else
    list = {};
end
list{end + 1} = secondary;
PRAXO_CANDIDATE_SECONDARY(key) = list;
try
    primary.secondaryFailures = list;
catch
end
end

function list = secondary_errors(error_value)
global PRAXO_CANDIDATE_SECONDARY
list = {};
if isstruct(error_value) && isfield(error_value, 'secondaryFailures') && ...
        iscell(error_value.secondaryFailures)
    list = error_value.secondaryFailures;
    return;
end
if ~isempty(PRAXO_CANDIDATE_SECONDARY)
    key = error_key(error_value);
    if isKey(PRAXO_CANDIDATE_SECONDARY, key)
        list = PRAXO_CANDIDATE_SECONDARY(key);
    end
end
end

function key = error_key(value)
identifier = '';
message = '';
if isstruct(value)
    if isfield(value, 'identifier') && ischar(value.identifier)
        identifier = value.identifier;
    end
    if isfield(value, 'message') && ischar(value.message)
        message = value.message;
    end
elseif isobject(value)
    try
        identifier = value.identifier;
    catch
    end
    try
        message = value.message;
    catch
    end
end
key = [identifier '|' message];
end
