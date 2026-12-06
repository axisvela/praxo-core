function outcome = candidate_execution_outcome(execution_state, reason_code, ...
    effect_certainty, retry_authorized)
if nargin < 4 || isempty(retry_authorized)
    retry_authorized = false;
end
if ~ischar(execution_state) || ~any(strcmp(praxo.candidate_execution_states(), execution_state))
    invalid();
end
if ~ischar(reason_code) || isempty(reason_code)
    invalid();
end
if ~ischar(effect_certainty) || ...
        ~any(strcmp(praxo.candidate_effect_certainty(), effect_certainty))
    invalid();
end
if ~islogical(retry_authorized) || ~isscalar(retry_authorized)
    invalid();
end
if retry_authorized && strcmp(effect_certainty, 'unknown')
    invalid();
end
outcome = struct('executionState', execution_state, 'reasonCode', reason_code, ...
    'effectCertainty', effect_certainty, 'retryAuthorized', retry_authorized);
end

function invalid()
praxo.candidate_failure('throw', 'AGENT_INVALID_OPTIONS', 'configuration', 'run.validate', []);
end
