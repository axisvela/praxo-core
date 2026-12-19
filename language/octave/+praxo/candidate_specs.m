function specs = candidate_specs(tools, scope, scope_present, legacy)
specs = {};
if ~scope_present
    return;
end
for i = 1:numel(tools)
    tool = tools{i};
    if praxo.candidate_tool_allowed(scope, legacy, tool.name)
        specs{end + 1} = praxo.provided_spec(tool);
    end
end
if numel(specs) > 1
    names = cellfun(@(spec) spec.name, specs, 'UniformOutput', false);
    [~, order] = sort(names);
    specs = specs(order);
end
end

function value = option(record, name, fallback)
if isfield(record, name)
    value = record.(name);
else
    value = fallback;
end
end
