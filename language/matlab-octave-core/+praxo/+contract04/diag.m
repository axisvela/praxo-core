function item = diag(stage, code, path, message)
if nargin < 3 || isempty(path)
    path = {};
end
if nargin < 4 || isempty(message)
    message = code;
end
item = struct('stage', stage, 'code', code, 'path', {path}, 'message', message);
end
