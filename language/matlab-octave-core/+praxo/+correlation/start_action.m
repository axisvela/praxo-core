function result = start_action(snapshot, action_id)
result = praxo.correlation.validate_snapshot(snapshot, false);
result.actionId = praxo.correlation.corr_helper('valid_id', action_id);
if isfield(result, 'attemptId')
    result = rmfield(result, 'attemptId');
end
result = praxo.correlation.validate_snapshot(result, false);
end
