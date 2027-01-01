function varargout = corr_helper(action, varargin)
switch action
    case 'valid_id'
        varargout{1} = valid_id(varargin{1});
    case 'valid_session_id'
        varargout{1} = valid_session_id(varargin{1});
    case 'text'
        if numel(varargin) > 1
            label = varargin{2};
        else
            label = '';
        end
        varargout{1} = text_value(varargin{1}, label);
    case 'has_control'
        varargout{1} = has_control(varargin{1});
    case 'edge_types'
        varargout{1} = edge_types(varargin{1});
    case 'ref_types'
        varargout{1} = ref_types();
    case 'effect_certainties'
        varargout{1} = {'not-started', 'proven-no-effect', 'committed', 'unknown'};
    case 'world_state_kinds'
        varargout{1} = {'observed', 'reported', 'derived', 'inferred', ...
            'predicted', 'simulated'};
    case 'basis_statuses'
        varargout{1} = {'ready', 'stale', 'unknown', 'conflicted'};
    case 'real_basis_kinds'
        varargout{1} = {'observed', 'reported', 'derived'};
    case 'ref_key_equal'
        varargout{1} = ref_key_equal(varargin{1}, varargin{2});
    case 'link_key_equal'
        varargout{1} = link_key_equal(varargin{1}, varargin{2});
    case 'ensure_object'
        if ~isstruct(varargin{1}) || ~isscalar(varargin{1})
            invalid(['expected object: ' varargin{2}]);
        end
        varargout{1} = varargin{1};
    case 'bool_value'
        varargout{1} = bool_value(varargin{1}, varargin{2});
    case 'byte_len'
        varargout{1} = byte_len(varargin{1});
    case 'is_identifier_key'
        varargout{1} = is_identifier_key(varargin{1});
    otherwise
        error('praxo:AGENT_CORRELATION_INVALID', 'unknown correlation helper');
end
end

function value = valid_id(value)
if ~ischar(value) || isempty(value) || ~isrow(value)
    invalid('id must be a non-empty trimmed string');
end
if ~strcmp(value, strtrim(value)) || numel(value) > 128 || has_control(value)
    invalid('id exceeds length or contains control characters');
end
if isempty(regexp(value, '^[A-Za-z0-9._:-]{1,128}$', 'once'))
    invalid('id format rejected');
end
end

function value = valid_session_id(value)
if ~ischar(value) || isempty(value) || ~isrow(value)
    invalid('sessionId invalid');
end
if numel(value) > 128 || ~strcmp(value, strtrim(value)) || has_control(value)
    invalid('sessionId invalid');
end
end

function value = text_value(value, label)
if nargin < 2 || isempty(label)
    label = 'value';
end
if ~ischar(value) || isempty(value) || ~isrow(value) || ...
        ~strcmp(value, strtrim(value)) || has_control(value)
    invalid([label ' must be a non-empty trimmed string']);
end
end

function tf = has_control(value)
codes = double(value);
tf = any(codes < 32 | codes == 127);
end

function types = edge_types(edge)
switch edge
    case 'triggered-by'
        types = {'event', 'operation', 'process'};
    case 'retry-of'
        types = {'run', 'operation'};
    case 'resume-of'
        types = {'run', 'checkpoint'};
    case 'compensates'
        types = {'effect', 'operation'};
    case 'authorized-by'
        types = {'policyDecision'};
    case 'approved-by'
        types = {'approval'};
    case 'human-decided-by'
        types = {'humanDecision'};
    case 'evaluated-by'
        types = {'policyEvaluation'};
    case 'observes'
        types = {'effect', 'receipt', 'assertion'};
    case 'links-run'
        types = {'run'};
    otherwise
        types = {};
end
end

function types = ref_types()
types = {'scope', 'correlation', 'session', 'process', 'checkpoint', 'run', ...
    'event', 'namespace', 'registryAgent', 'principal', 'instance', ...
    'policyEvaluation', 'policyDecision', 'approval', 'grant', ...
    'humanDecision', 'effect', 'receipt', 'operation', 'twin', ...
    'assertion', 'snapshot', 'sandbox', 'external'};
end

function tf = ref_key_equal(a, b)
tf = strcmp(a.source, b.source) && strcmp(a.type, b.type) && ...
    strcmp(a.id, b.id);
if ~tf
    return;
end
a_has = isfield(a, 'version');
b_has = isfield(b, 'version');
if a_has ~= b_has
    tf = false;
elseif a_has
    tf = strcmp(a.version, b.version);
end
end

function tf = link_key_equal(a, b)
tf = strcmp(a.type, b.type) && ...
    praxo.correlation.corr_helper('ref_key_equal', a.target, b.target);
end

function value = bool_value(value, label)
if ~islogical(value) || ~isscalar(value)
    invalid([label ' must be a boolean']);
end
end

function length_value = byte_len(value)
try
    length_value = numel(unicode2native(value, 'UTF-8'));
catch
    length_value = numel(value);
end
end

function tf = is_identifier_key(key)
if ~ischar(key) || isempty(key) || ~isrow(key)
    tf = false;
    return;
end
tf = ~isempty(regexp(key, '^[A-Za-z][A-Za-z0-9_]*$', 'once')) && ...
    ~any(strcmp(key, {'break', 'case', 'catch', 'classdef', 'continue', ...
        'else', 'elseif', 'end', 'for', 'function', 'global', 'if', ...
        'otherwise', 'parfor', 'persistent', 'return', 'spmd', 'switch', ...
        'try', 'while'}));
end
