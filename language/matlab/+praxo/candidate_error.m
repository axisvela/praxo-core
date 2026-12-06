function candidate_error(code, operation, message)
if nargin < 2 || isempty(operation)
    operation = 'run.execute';
end
if nargin < 3 || isempty(message)
    message = code;
end
encoded = strrep(operation, '.', '_');
error(['praxo:candidate:' code ':' encoded], '%s', message);
end
