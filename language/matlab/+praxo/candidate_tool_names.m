function names = candidate_tool_names(tools)
names = {};
if ~iscell(tools)
    return;
end
for i = 1:numel(tools)
    tool = tools{i};
    if isstruct(tool) && isscalar(tool) && isfield(tool, 'name') && ...
            ischar(tool.name) && ~isempty(tool.name)
        if ~any(strcmp(names, tool.name))
            names{end + 1} = tool.name;
        end
    end
end
end
