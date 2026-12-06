function outcome = candidate_outcome(execution_state, reason_code, ...
    effect_verified, pre_effect_verified, retry_safe)
if nargin < 1 || isempty(execution_state)
    execution_state = 'failed';
end
if nargin < 2
    reason_code = '';
end
if nargin < 3 || isempty(effect_verified)
    effect_verified = false;
end
if nargin < 4 || isempty(pre_effect_verified)
    pre_effect_verified = false;
end
if nargin < 5 || isempty(retry_safe)
    retry_safe = false;
end
effects = praxo.candidate_effects(effect_verified, pre_effect_verified, retry_safe);
outcome = praxo.candidate_execution_outcome(execution_state, reason_code, ...
    effects.effectCertainty, effects.retryAuthorized);
end
