function value = tool_spec(name, description, parameters)
value = struct('name', name, 'description', description);
if nargin >= 3 && ~isempty(parameters)
    value.parameters = parameters;
end
end
