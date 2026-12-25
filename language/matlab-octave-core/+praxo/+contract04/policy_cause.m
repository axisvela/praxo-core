function cause = policy_cause(reason)
if ~ischar(reason) || isempty(reason)
    reason = 'policy denied';
end
cause = struct('identifier', 'praxo:candidate', 'message', reason);
end
