function paths = validate_schema(schema, data)
try
    praxo.encode_json(schema);
    praxo.encode_json(data);
catch
    error('praxo:schema', 'Invalid typed JSON node');
end
check_schema(schema);
paths = visit(schema, data, '$');
end

function check_schema(s, depth)
if nargin < 2
    depth = 0;
end
if depth > 64
    error('praxo:schema', 'Schema nesting exceeds capacity');
end
if ~strcmp(s.kind, 'object')
    error('praxo:schema', 'Schema must be an object');
end
[v, found] = field(s, 'type');
if found && ~strcmp(v.kind, 'null') && ~strcmp(v.kind, 'string')
    error('praxo:schema', 'Invalid schema type');
end
names = {'properties', 'items', 'required', 'enum', 'minLength', 'maxLength', 'minimum', 'maximum', 'pattern', 'description'};
kinds = {'object', 'object', 'array', 'array', 'number', 'number', 'number', 'number', 'string', 'string'};
for i = 1:numel(names)
    [v, found] = field(s, names{i});
    if ~found || strcmp(v.kind, 'null')
        continue;
    end
    if ~strcmp(v.kind, kinds{i})
        error('praxo:schema', 'Invalid schema keyword');
    end
    if strcmp(names{i}, 'properties')
        for j = 1:size(v.value, 1)
            child = v.value{j, 2};
            if ~strcmp(child.kind, 'null')
                check_schema(child, depth + 1);
            end
        end
    elseif strcmp(names{i}, 'items')
        check_schema(v, depth + 1);
    elseif strcmp(names{i}, 'required')
        for j = 1:numel(v.value)
            if ~strcmp(v.value{j}.kind, 'string')
                error('praxo:schema', 'Invalid required property');
            end
        end
    elseif any(strcmp(names{i}, {'minLength', 'maxLength'}))
        if ~isfinite(v.value) || v.value ~= fix(v.value)
            error('praxo:schema', 'Invalid length');
        end
    elseif any(strcmp(names{i}, {'minimum', 'maximum'}))
        if ~isfinite(v.value)
            error('praxo:schema', 'Invalid range');
        end
    elseif strcmp(names{i}, 'pattern') && ~isempty(v.value)
        check_pattern(v.value);
    end
end
end

function check_pattern(p)
if numel(p) > 4096
    error('praxo:schema', 'Pattern exceeds capacity');
end
try
    translated = praxo.portable.portable_pattern(p);
    regexp('', translated, 'once');
catch err
    if strcmp(err.identifier, 'praxo:schema')
        rethrow(err);
    end
    error('praxo:schema', 'Invalid pattern');
end
end

function paths = check_enum(s, data, path, paths)
[en, found] = field(s, 'enum');
if ~found || isempty(en.value)
    return;
end
matched = false;
for i = 1:numel(en.value)
    if praxo.json_equal(en.value{i}, data)
        matched = true;
        break;
    end
end
if ~matched
    paths{end+1} = path;
end
end

function paths = visit(s, data, path)
paths = {};
[t, found] = field(s, 'type');
if ~found || isempty(t.value)
    paths = check_enum(s, data, path, paths);
    return;
end
type = t.value;
if strcmp(data.kind, 'null')
    paths = {path};
    return;
end
if ~any(strcmp(type, {'object', 'array', 'string', 'number', 'integer', 'boolean'}))
    return;
end
if strcmp(type, 'integer')
    valid = strcmp(data.kind, 'number') && data.value == fix(data.value);
else
    valid = strcmp(type, data.kind);
end
if ~valid
    paths = {path};
    return;
end
if strcmp(type, 'object')
    [required, found] = field(s, 'required');
    if found
        for i = 1:numel(required.value)
            key = required.value{i}.value;
            [~, present] = field(data, key);
            if ~present
                paths{end+1} = [path '.' key];
            end
        end
    end
    [props, found] = field(s, 'properties');
    if found && strcmp(props.kind, 'object')
        for i = 1:size(props.value, 1)
            key = props.value{i, 1};
            child = props.value{i, 2};
            [v, present] = field(data, key);
            if present && ~strcmp(child.kind, 'null')
                paths = [paths visit(child, v, [path '.' key])];
            end
        end
    end
    paths = check_enum(s, data, path, paths);
elseif strcmp(type, 'array')
    [items, found] = field(s, 'items');
    if found && strcmp(items.kind, 'object')
        for i = 1:numel(data.value)
            paths = [paths visit(items, data.value{i}, [path '[' num2str(i-1) ']'])];
        end
    end
    paths = check_enum(s, data, path, paths);
else
    paths = check_enum(s, data, path, paths);
    if strcmp(type, 'string')
        bytes = double(data.value);
        len = sum(bytes < 128 | bytes >= 192);
        [v, found] = field(s, 'minLength');
        if found && strcmp(v.kind, 'number') && v.value > 0 && len < v.value
            paths{end+1} = path;
        end
        [v, found] = field(s, 'maxLength');
        if found && strcmp(v.kind, 'number') && v.value > 0 && len > v.value
            paths{end+1} = path;
        end
        [v, found] = field(s, 'pattern');
        if found && strcmp(v.kind, 'string') && ~isempty(v.value)
            if numel(bytes) > 4096
                error('praxo:schema', 'Pattern input exceeds limit');
            end
            try
                [translated, nullable] = praxo.portable.portable_pattern(v.value);
                [start, ~] = regexp(data.value, translated, 'once');
                matched = ~isempty(start);
                if ~matched && nullable
                    matched = match_empty_pattern(data.value, v.value, translated);
                end
            catch err
                if strcmp(err.identifier, 'praxo:schema')
                    rethrow(err);
                end
                error('praxo:schema', 'Invalid pattern');
            end
            if ~matched
                paths{end+1} = path;
            end
        end
    elseif any(strcmp(type, {'number', 'integer'}))
        [v, found] = field(s, 'minimum');
        if found && strcmp(v.kind, 'number') && v.value ~= 0 && data.value < v.value
            paths{end+1} = path;
        end
        [v, found] = field(s, 'maximum');
        if found && strcmp(v.kind, 'number') && v.value ~= 0 && data.value > v.value
            paths{end+1} = path;
        end
    end
end
end

function matched = match_empty_pattern(value, pattern, translated)
if isempty(value)
    matched = true;
    return;
end
sentinel = choose_sentinel([value pattern]);
if isempty(sentinel)
    matched = true;
    return;
end
replacement = [double('(?=') double(sentinel) double('\z)')];
anchor_ready = zeros(1, 0);
index = 1;
while index <= numel(translated)
    if index < numel(translated) && translated(index) == 92 && translated(index + 1) == 122
        anchor_ready = [anchor_ready replacement];
        index = index + 2;
    else
        anchor_ready = [anchor_ready double(translated(index))];
        index = index + 1;
    end
end
wrapped = char([double('(?:') anchor_ready double(')[\s\S]')]);
[start, ~] = regexp([value sentinel], wrapped, 'once');
matched = ~isempty(start);
end

function sentinel = choose_sentinel(text)
sentinel = '';
for code = 57344:63743
    candidate = encode_sentinel(code);
    if isempty(strfind(text, candidate))
        sentinel = candidate;
        return;
    end
end
end

function bytes = encode_sentinel(code)
bytes = char([224 + floor(code / 4096), ...
    128 + mod(floor(code / 64), 64), ...
    128 + mod(code, 64)]);
end

function [value, found] = field(node, key)
value = [];
found = false;
for i = 1:size(node.value, 1)
    if strcmp(node.value{i, 1}, key)
        value = node.value{i, 2};
        found = true;
    end
end
end
