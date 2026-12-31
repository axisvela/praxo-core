function code = error_code(error_value)
code = '';
identifier = '';
if isstruct(error_value) && isfield(error_value, 'identifier')
    identifier = error_value.identifier;
elseif isobject(error_value)
    try
        identifier = error_value.identifier;
    catch
        identifier = '';
    end
end
if ~ischar(identifier)
    return;
end
if strcmp(identifier, 'praxo:AGENT_CORRELATION_INVALID')
    code = 'AGENT_CORRELATION_INVALID';
elseif strcmp(identifier, 'praxo:AGENT_CORRELATION_CONFLICT')
    code = 'AGENT_CORRELATION_CONFLICT';
end
end
