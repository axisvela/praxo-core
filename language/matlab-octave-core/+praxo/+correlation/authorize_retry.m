function decision = authorize_retry(input)
if ~isstruct(input) || ~isscalar(input)
    praxo.correlation.invalid('retry input must be an object');
end
if ~isfield(input, 'effectCertainty')
    praxo.correlation.invalid('unknown effectCertainty');
end
certainties = praxo.correlation.corr_helper('effect_certainties');
if ~ischar(input.effectCertainty) || ~any(strcmp(certainties, input.effectCertainty))
    praxo.correlation.invalid('unknown effectCertainty');
end
keys = {'idempotent', 'hasIdempotencyKey', 'reconciled', 'effectConfirmedAbsent'};
flags = struct('idempotent', false, 'hasIdempotencyKey', false, ...
    'reconciled', false, 'effectConfirmedAbsent', false);
for index = 1:numel(keys)
    key = keys{index};
    if isfield(input, key)
        value = input.(key);
        if ~islogical(value) || ~isscalar(value)
            praxo.correlation.invalid([key ' must be boolean']);
        end
        flags.(key) = value;
    end
end
certainty = input.effectCertainty;
if strcmp(certainty, 'committed')
    decision = struct('allowRetry', false, 'reason', 'committed-effect');
elseif any(strcmp(certainty, {'not-started', 'proven-no-effect'}))
    decision = struct('allowRetry', true, 'reason', 'no-effect-evidence');
elseif flags.reconciled && flags.effectConfirmedAbsent
    decision = struct('allowRetry', true, 'reason', 'reconciled-absent');
elseif flags.idempotent && flags.hasIdempotencyKey
    decision = struct('allowRetry', true, 'reason', 'idempotency-key');
else
    decision = struct('allowRetry', false, ...
        'reason', 'unknown-effect-no-idempotency');
end
end
