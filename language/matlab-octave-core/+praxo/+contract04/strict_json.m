function [document, diagnostics] = strict_json(data, require_object)
if nargin < 2
    require_object = true;
end
document = [];
diagnostics = struct('stage', {}, 'code', {}, 'path', {}, 'message', {});
if isa(data, 'uint8')
    data = char(data);
end
if ~ischar(data)
    diagnostics = praxo.contract04.diag('parse', 'CONFIG_JSON_INVALID', {}, ...
        'configuration input must be UTF-8 bytes or text');
    return;
end
if numel(data) > 1048576
    diagnostics = praxo.contract04.diag('parse', 'CONFIG_JSON_TOO_LARGE', {}, ...
        'configuration exceeds the input limit');
    return;
end
if ~valid_utf8(data)
    diagnostics = praxo.contract04.diag('parse', 'CONFIG_JSON_INVALID_UTF8', {}, ...
        'configuration is not valid UTF-8');
    return;
end
try
    parsed = praxo.parse_json(data);
catch error
    message = error_message(error);
    code = 'CONFIG_JSON_INVALID';
    if ~isempty(strfind(lower(message), 'trailing'))
        code = 'CONFIG_JSON_TRAILING';
    end
    diagnostics = praxo.contract04.diag('parse', code, {}, message);
    return;
end
if require_object && ~strcmp(praxo.contract04.node('kind', parsed), 'object')
    diagnostics = praxo.contract04.diag('parse', 'CONFIG_JSON_NOT_OBJECT', {}, ...
        'configuration must be a JSON object');
    return;
end
if has_duplicate(parsed)
    diagnostics = praxo.contract04.diag('parse', 'CONFIG_JSON_DUPLICATE_KEY', {}, ...
        'duplicate JSON key');
    return;
end
document = parsed;
end

function tf = valid_utf8(data)
tf = true;
bytes = uint8(data);
if all(bytes < 128)
    return;
end
try
    native2unicode(bytes, 'UTF-8');
catch
    tf = false;
end
end

function tf = has_duplicate(subject)
tf = false;
if ~isstruct(subject) || ~isscalar(subject) || ~isfield(subject, 'kind')
    return;
end
if strcmp(subject.kind, 'object')
    keys = subject.value(:, 1);
    if numel(unique(keys)) ~= numel(keys)
        tf = true;
        return;
    end
    for index = 1:size(subject.value, 1)
        if has_duplicate(subject.value{index, 2})
            tf = true;
            return;
        end
    end
elseif strcmp(subject.kind, 'array')
    for index = 1:numel(subject.value)
        if has_duplicate(subject.value{index})
            tf = true;
            return;
        end
    end
end
end

function message = error_message(error)
message = '';
if isstruct(error) && isfield(error, 'message')
    message = error.message;
elseif isobject(error)
    try
        message = error.message;
    catch
        message = '';
    end
end
if ~ischar(message)
    message = '';
end
end
