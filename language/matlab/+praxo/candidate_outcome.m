function outcome = candidate_outcome(value, evidence)
if nargin < 2
    evidence = [];
end
state = 'failed';
reason = '';
certainty = 'unknown';
retry = false;
if isempty(value)
    state = 'completed';
    certainty = 'committed';
elseif isstruct(value) && isscalar(value) && isfield(value, 'code')
    reason = value.code;
elseif ischar(value)
    reason = value;
end
if ~isempty(evidence) && isstruct(evidence) && isscalar(evidence)
    if isfield(evidence, 'effectCertainty') && ischar(evidence.effectCertainty) && ...
            any(strcmp({'committed', 'no-effect', 'unknown'}, evidence.effectCertainty))
        certainty = evidence.effectCertainty;
    end
    if isfield(evidence, 'retryAuthorized') && islogical(evidence.retryAuthorized) && ...
            isscalar(evidence.retryAuthorized)
        retry = evidence.retryAuthorized;
    end
end
if ~strcmp(certainty, 'committed') && ~strcmp(certainty, 'no-effect')
    retry = false;
end
outcome = struct('state', state, 'reason', reason, 'effectCertainty', certainty, ...
    'retryAuthorized', retry);
end
