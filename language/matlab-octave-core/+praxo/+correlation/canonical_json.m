function raw = canonical_json(value)
raw = encode_value(value);
if praxo.correlation.corr_helper('byte_len', raw) > 1048576
    error('praxo:json', 'JSON output exceeds capacity');
end
end

function raw = encode_value(value)
if isstruct(value) && isscalar(value) && isfield(value, 'kind') && ...
        isfield(value, 'value') && ischar(value.kind)
    raw = encode_node(value);
    return;
end
if isstruct(value)
    if isempty(value) && ~isscalar(value)
        raw = '{}';
        return;
    end
    if ~isscalar(value)
        praxo.correlation.invalid('cannot encode non-scalar object');
    end
    names = sort(fieldnames(value));
    parts = cell(1, numel(names));
    for index = 1:numel(names)
        parts{index} = [encode_string(names{index}) ':' ...
            encode_value(value.(names{index}))];
    end
    raw = ['{' strjoin(parts, ',') '}'];
    return;
end
if isa(value, 'containers.Map')
    keys = value.keys();
    keys = sort(keys);
    parts = cell(1, numel(keys));
    for index = 1:numel(keys)
        parts{index} = [encode_string(keys{index}) ':' ...
            encode_value(value(keys{index}))];
    end
    raw = ['{' strjoin(parts, ',') '}'];
    return;
end
if iscell(value)
    if ~isvector(value)
        praxo.correlation.invalid('cannot encode non-vector array');
    end
    parts = cell(1, numel(value));
    for index = 1:numel(value)
        parts{index} = encode_value(value{index});
    end
    raw = ['[' strjoin(parts, ',') ']'];
    return;
end
if islogical(value)
    if ~isscalar(value)
        praxo.correlation.invalid('invalid boolean value');
    end
    if value
        raw = 'true';
    else
        raw = 'false';
    end
    return;
end
if ischar(value)
    raw = encode_string(value);
    return;
end
if isnumeric(value)
    if isempty(value) && ~isscalar(value)
        raw = 'null';
        return;
    end
    if ~isscalar(value) || ~isreal(value) || ~isfinite(value)
        praxo.correlation.invalid('invalid number value');
    end
    if value == fix(value) && abs(value) < 1e15
        raw = sprintf('%.0f', value);
    else
        raw = sprintf('%.17g', value);
    end
    return;
end
if isempty(value)
    raw = 'null';
    return;
end
praxo.correlation.invalid('unsupported json value');
end

function raw = encode_node(node)
switch node.kind
    case 'null'
        raw = 'null';
    case 'string'
        raw = encode_string(node.value);
    case 'boolean'
        if node.value
            raw = 'true';
        else
            raw = 'false';
        end
    case 'number'
        raw = encode_value(node.value);
    case 'array'
        parts = cell(1, numel(node.value));
        for index = 1:numel(node.value)
            parts{index} = encode_node(node.value{index});
        end
        raw = ['[' strjoin(parts, ',') ']'];
    case 'object'
        items = node.value;
        keys = items(:, 1);
        [keys, order] = sort(keys);
        parts = cell(1, numel(keys));
        for index = 1:numel(keys)
            parts{index} = [encode_string(keys{index}) ':' ...
                encode_node(items{order(index), 2})];
        end
        raw = ['{' strjoin(parts, ',') '}'];
    otherwise
        praxo.correlation.invalid('unknown json node kind');
end
end

function raw = encode_string(value)
if ~ischar(value) || (~isrow(value) && ~isempty(value))
    praxo.correlation.invalid('invalid string value');
end
raw = '"';
for code = double(value)
    if code == 34 || code == 92
        raw = [raw '\' char(code)];
    elseif code == 8
        raw = [raw '\b'];
    elseif code == 9
        raw = [raw '\t'];
    elseif code == 10
        raw = [raw '\n'];
    elseif code == 12
        raw = [raw '\f'];
    elseif code == 13
        raw = [raw '\r'];
    elseif code < 32
        raw = [raw sprintf('\\u%04x', code)];
    elseif code <= 255
        raw = [raw char(code)];
    else
        raw = [raw char(code)];
    end
end
raw = [raw '"'];
end
