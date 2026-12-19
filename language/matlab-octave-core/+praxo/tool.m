function value = tool(name, description, invoke, parameters, risk)
value = struct('name', name, 'description', description, 'invoke', invoke);
if nargin >= 4 && ~isempty(parameters)
    value.parameters = parameters;
end
if nargin >= 5 && ~isempty(risk)
    value.risk = risk;
end
end
