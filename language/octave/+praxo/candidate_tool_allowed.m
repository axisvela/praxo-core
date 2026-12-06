function allowed = candidate_tool_allowed(scope, legacy, name)
allowed = any(strcmp(scope, name));
if allowed && ~isempty(legacy)
    allowed = any(strcmp(legacy, name));
end
end
