function result = start_attempt(snapshot, attempt_id)
result = praxo.correlation.validate_snapshot(snapshot, false);
if ~isfield(result, 'actionId') || isempty(result.actionId)
    praxo.correlation.invalid('attempt requires actionId');
end
attempt_id = praxo.correlation.corr_helper('valid_id', attempt_id);
if isfield(result, 'attemptId') && strcmp(result.attemptId, attempt_id)
    praxo.correlation.invalid('attemptId must be fresh per dispatch');
end
result.attemptId = attempt_id;
result = praxo.correlation.validate_snapshot(result, false);
end
