function value = tool_spec(name, description, parameters, risk)
value = struct('name', name, 'description', description);
if nargin >= 3 && ~isempty(parameters)
    value.parameters = parameters;
end
if nargin >= 4 && ~isempty(risk)
    value.risk = risk;
end
end
