function parsed = validate_tracestate(value)
if nargin < 1 || (isempty(value) && ~ischar(value))
    parsed = {};
    return;
end
if ~ischar(value) || ~isrow(value)
    praxo.correlation.invalid('tracestate must be a string');
end
if praxo.correlation.corr_helper('has_control', value)
    praxo.correlation.invalid('tracestate contains control characters');
end
if praxo.correlation.corr_helper('byte_len', value) > 512
    praxo.correlation.invalid('tracestate exceeds byte limit');
end
if isempty(strtrim(value))
    praxo.correlation.invalid('tracestate must not be empty when present');
end
members = strsplit(value, ',');
if numel(members) > 32
    praxo.correlation.invalid('tracestate exceeds member limit');
end
key_pattern = ['^(?:[a-z][a-z0-9_*/:-]{0,255}|' ...
    '[a-z0-9][a-z0-9_-]*@[a-z][a-z0-9_*-]{0,255})$'];
seen = {};
parsed = cell(1, numel(members));
for index = 1:numel(members)
    text = strtrim(members{index});
    equals_at = find(text == '=', 1, 'first');
    if isempty(equals_at)
        praxo.correlation.invalid('tracestate member missing ''=''');
    end
    key = text(1:equals_at - 1);
    val = text(equals_at + 1:end);
    if isempty(regexp(key, key_pattern, 'once'))
        praxo.correlation.invalid('tracestate key invalid');
    end
    if any(strcmp(seen, key))
        praxo.correlation.invalid('duplicate tracestate key');
    end
    if isempty(val) || val(1) == ' ' || val(end) == ' ' || ~valid_value(val)
        praxo.correlation.invalid('tracestate value invalid');
    end
    seen{end + 1} = key;
    parsed{index} = struct('key', key, 'value', val);
end
end

function valid = valid_value(text)
valid = true;
for code = double(text)
    if ~((code >= 32 && code <= 43) || (code >= 45 && code <= 60) || ...
            (code >= 62 && code <= 126))
        valid = false;
        return;
    end
end
end
