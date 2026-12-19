function spec = provided_spec(tool)
spec = struct('name', tool.name, 'description', option(tool, 'description', ''));
if isfield(tool, 'parameters') && isstruct(tool.parameters) && isfield(tool.parameters, 'kind')
    spec.parameters = tool.parameters;
end
if isfield(tool, 'risk') && (ischar(tool.risk) || isstring(tool.risk))
    risk = char(tool.risk);
    if ~isempty(risk)
        spec.risk = risk;
    end
end
if isfield(tool, 'spec')
    value = tool.spec;
    if isa(value, 'function_handle')
        value = value();
    end
    if isstruct(value) && isscalar(value) && isfield(value, 'name')
        spec = struct('name', value.name, 'description', option(value, 'description', ''));
        if isfield(value, 'parameters') && isstruct(value.parameters) && isfield(value.parameters, 'kind')
            spec.parameters = value.parameters;
        end
        if isfield(value, 'risk') && (ischar(value.risk) || isstring(value.risk))
            risk = char(value.risk);
            if ~isempty(risk)
                spec.risk = risk;
            end
        end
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
