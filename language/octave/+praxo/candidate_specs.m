function specs = candidate_specs(tools, scope, scope_present, legacy)
specs = {};
if ~scope_present
    return;
end
for i = 1:numel(tools)
    tool = tools{i};
    if praxo.candidate_tool_allowed(scope, legacy, tool.name)
        spec = struct('name', tool.name, 'description', option(tool, 'description', ''));
        if isfield(tool, 'parameters') && isstruct(tool.parameters) && isfield(tool.parameters, 'kind')
            spec.parameters = tool.parameters;
        end
        specs{end + 1} = spec;
    end
end
end

function value = option(record, name, fallback)
if isfield(record, name)
    value = record.(name);
else
    value = fallback;
end
end
