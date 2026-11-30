function value = tool(name, description, invoke, parameters)
value = struct('name', name, 'description', description, 'invoke', invoke);
if nargin >= 4 && ~isempty(parameters)
    value.parameters = parameters;
end
end
