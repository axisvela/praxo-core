function effects = candidate_effects(effect_verified, pre_effect_verified, retry_safe)
if nargin < 1 || isempty(effect_verified)
    effect_verified = false;
end
if nargin < 2 || isempty(pre_effect_verified)
    pre_effect_verified = false;
end
if nargin < 3 || isempty(retry_safe)
    retry_safe = false;
end
if ~valid_flag(effect_verified) || ~valid_flag(pre_effect_verified) || ...
        ~valid_flag(retry_safe)
    invalid();
end
if effect_verified && pre_effect_verified
    invalid();
end
if effect_verified
    certainty = 'committed';
elseif pre_effect_verified
    certainty = 'no-effect';
else
    certainty = 'unknown';
end
effects = struct('effectCertainty', certainty, ...
    'retryAuthorized', retry_safe && ~strcmp(certainty, 'unknown'));
end

function valid = valid_flag(value)
valid = islogical(value) && isscalar(value);
end

function invalid()
praxo.candidate_failure('throw', 'AGENT_INVALID_OPTIONS', 'configuration', 'run.validate', []);
end
