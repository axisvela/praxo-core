function [translated, nullable] = portable_pattern(pattern)
cps = praxo.internal.portable_utf8('decode', double(pattern));
length_value = numel(cps);
out = {};
stack = {praxo.internal.portable_group('new')};
last_atom = [];
index = 1;
while index <= length_value
    ch = cps(index);
    if ch == 92
        flush_atom();
        [token, charset, next] = translate_escape(cps, index, false);
        out{end + 1} = token;
        last_atom = new_atom(charset);
        if index + 1 <= length_value && (cps(index + 1) == 98 || cps(index + 1) == 66)
            last_atom.nullable = true;
            last_atom.empty_ok = true;
        end
        index = next;
    elseif ch == 91
        flush_atom();
        [token, charset, next] = translate_class(cps, index);
        out{end + 1} = token;
        last_atom = new_atom(charset);
        index = next;
    elseif ch == 40
        flush_atom();
        if numel(stack) >= 32
            error('praxo:schema', 'Invalid pattern: group nesting exceeds 32');
        end
        if index + 2 <= length_value && cps(index + 1) == 63 && cps(index + 2) == 58
            out{end + 1} = [40 63 58];
            index = index + 3;
        elseif index + 1 <= length_value && cps(index + 1) == 63
            error('praxo:schema', 'Invalid pattern: unsupported group syntax');
        else
            out{end + 1} = 40;
            index = index + 1;
        end
        stack{end + 1} = praxo.internal.portable_group('new');
    elseif ch == 41
        if numel(stack) == 1
            error('praxo:schema', 'Invalid pattern: unbalanced closing parenthesis');
        end
        flush_atom();
        finished = praxo.internal.portable_group('finish', stack{end});
        stack(end) = [];
        out{end + 1} = 41;
        index = index + 1;
        last_atom = finished;
    elseif ch == 124
        flush_atom();
        stack{end} = praxo.internal.portable_group('alternate', stack{end});
        out{end + 1} = 124;
        index = index + 1;
    elseif ch == 42 || ch == 43 || ch == 63
        if isempty(last_atom)
            error('praxo:schema', 'Invalid pattern: quantifier has no target');
        end
        out{end + 1} = ch;
        index = index + 1;
        if index <= length_value && cps(index) == 63
            out{end + 1} = 63;
            index = index + 1;
        elseif index <= length_value && cps(index) == 43
            error('praxo:schema', 'Invalid pattern: possessive quantifiers are unsupported');
        end
        if ch == 63
            last_atom.nullable = true;
            last_atom.empty_ok = true;
            stack{end} = praxo.internal.portable_group('unquantified', stack{end}, last_atom);
        else
            if ch == 42
                last_atom.empty_ok = true;
            end
            stack{end} = praxo.internal.portable_group('variable', stack{end}, last_atom);
        end
        last_atom = [];
    elseif ch == 123
        if isempty(last_atom)
            error('praxo:schema', 'Invalid pattern: quantifier has no target');
        end
        [quantifier, next, minimum, maximum] = translate_quantifier(cps, index);
        out{end + 1} = quantifier;
        index = next;
        if index <= length_value && cps(index) == 63
            out{end + 1} = 63;
            index = index + 1;
        elseif index <= length_value && cps(index) == 43
            error('praxo:schema', 'Invalid pattern: possessive quantifiers are unsupported');
        end
        if maximum >= 0 && maximum <= 1
            if minimum == 0
                last_atom.nullable = true;
                last_atom.empty_ok = true;
            end
            stack{end} = praxo.internal.portable_group('unquantified', stack{end}, last_atom);
        else
            if minimum == 0
                last_atom.empty_ok = true;
            end
            stack{end} = praxo.internal.portable_group('variable', stack{end}, last_atom);
        end
        last_atom = [];
    elseif ch == 94
        flush_atom();
        out{end + 1} = [92 65];
        index = index + 1;
    elseif ch == 36
        flush_atom();
        out{end + 1} = [92 122];
        index = index + 1;
    elseif ch == 46
        flush_atom();
        out{end + 1} = [91 94 92 110 93];
        last_atom = new_atom(praxo.internal.portable_charset( ...
            'complement', praxo.internal.portable_charset('single', 10)));
        index = index + 1;
    elseif ch == 93
        error('praxo:schema', 'Invalid pattern: unmatched closing bracket');
    else
        flush_atom();
        if ch == 125
            out{end + 1} = [92 125];
        else
            out{end + 1} = ch;
        end
        last_atom = new_atom(praxo.internal.portable_charset('single', ch));
        index = index + 1;
    end
end
flush_atom();
if numel(stack) ~= 1
    error('praxo:schema', 'Invalid pattern: unbalanced opening parenthesis');
end
root = praxo.internal.portable_group('finish', stack{1});
nullable = root.empty_ok;
if isempty(out)
    translated = praxo.internal.portable_utf8('encode', []);
else
    translated = praxo.internal.portable_utf8('encode', [out{:}]);
end

    function flush_atom()
        if ~isempty(last_atom)
            stack{end} = praxo.internal.portable_group( ...
                'unquantified', stack{end}, last_atom);
            last_atom = [];
        end
    end
end

function atom = new_atom(charset)
atom = struct( ...
    'charset', charset, ...
    'first', charset, ...
    'nullable', false, ...
    'has_variable', false, ...
    'inner_overlap', false, ...
    'ambiguous', false, ...
    'active_chars', zeros(0, 2), ...
    'active_count', 0, ...
    'active_present', false, ...
    'is_group', false, ...
    'empty_ok', false);
end

function [quantifier, next, minimum, maximum] = translate_quantifier(cps, index)
length_value = numel(cps);
cursor = index + 1;
start_min = cursor;
while cursor <= length_value && cps(cursor) >= 48 && cps(cursor) <= 57
    cursor = cursor + 1;
end
if cursor == start_min
    error('praxo:schema', 'Invalid pattern: invalid quantifier');
end
minimum = parse_repeat(cps(start_min:cursor - 1));
maximum = minimum;
if cursor <= length_value && cps(cursor) == 44
    cursor = cursor + 1;
    start_max = cursor;
    while cursor <= length_value && cps(cursor) >= 48 && cps(cursor) <= 57
        cursor = cursor + 1;
    end
    if cursor > start_max
        maximum = parse_repeat(cps(start_max:cursor - 1));
    else
        maximum = -1;
    end
end
if cursor > length_value || cps(cursor) ~= 125
    error('praxo:schema', 'Invalid pattern: unterminated quantifier');
end
if minimum > 1000 || (maximum >= 0 && maximum > 1000)
    error('praxo:schema', 'Invalid pattern: repeat count exceeds 1000');
end
if maximum >= 0 && maximum < minimum
    error('praxo:schema', 'Invalid pattern: invalid repeat range');
end
quantifier = cps(index:cursor);
next = cursor + 1;
end

function value = parse_repeat(digits)
value = 0;
for i = 1:numel(digits)
    if value <= 1000
        value = value * 10 + digits(i) - 48;
    end
end
if value > 1000
    value = 1001;
end
if isempty(digits)
    error('praxo:schema', 'Invalid pattern: invalid repeat count');
end
end

function [token, charset, next] = translate_escape(cps, index, in_class)
length_value = numel(cps);
backslash = 92;
if index + 1 > length_value
    error('praxo:schema', 'Invalid pattern: trailing backslash');
end
ch = cps(index + 1);
if ch == 100 || ch == 68 || ch == 119 || ch == 87 || ch == 115 || ch == 83
    if ch == 100 || ch == 68
        base = [48 57];
    elseif ch == 119 || ch == 87
        base = [48 57; 65 90; 95 95; 97 122];
    else
        base = [9 10; 12 13; 32 32];
    end
    negated = ch == 68 || ch == 87 || ch == 83;
    if in_class
        if negated
            error('praxo:schema', 'Invalid pattern: unsupported negated shorthand inside class');
        end
        if ch == 100
            token = [48 45 57];
        elseif ch == 119
            token = [65 45 90 97 45 122 48 45 57 95];
        else
            token = [32 backslash 116 backslash 110 backslash 102 backslash 114];
        end
        charset = base;
    else
        if ch == 100
            token = [91 48 45 57 93];
        elseif ch == 68
            token = [91 94 48 45 57 93];
        elseif ch == 119
            token = [91 65 45 90 97 45 122 48 45 57 95 93];
        elseif ch == 87
            token = [91 94 65 45 90 97 45 122 48 45 57 95 93];
        elseif ch == 115
            token = [91 32 backslash 116 backslash 110 backslash 102 backslash 114 93];
        else
            token = [91 94 32 backslash 116 backslash 110 backslash 102 backslash 114 93];
        end
        if negated
            charset = praxo.internal.portable_charset('complement', base);
        else
            charset = base;
        end
    end
    next = index + 2;
    return;
end
if ch == 98 || ch == 66
    if in_class
        error('praxo:schema', 'Invalid pattern: word boundary inside class unsupported');
    end
    if ch == 98
        token = double('(?:(?<![A-Za-z0-9_])(?=[A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?![A-Za-z0-9_]))');
    else
        token = double('(?:(?<![A-Za-z0-9_])(?![A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?=[A-Za-z0-9_]))');
    end
    charset = praxo.internal.portable_charset('empty');
    next = index + 2;
    return;
end
simple = [110 10; 114 13; 116 9; 102 12];
for i = 1:size(simple, 1)
    if ch == simple(i, 1)
        token = [backslash ch];
        charset = praxo.internal.portable_charset('single', simple(i, 2));
        next = index + 2;
        return;
    end
end
if ch == 120
    if index + 3 > length_value
        error('praxo:schema', 'Invalid pattern: invalid hex escape');
    end
    high = cps(index + 2);
    low = cps(index + 3);
    if ~is_hex(high) || ~is_hex(low)
        error('praxo:schema', 'Invalid pattern: invalid hex escape');
    end
    value = hex_value(high) * 16 + hex_value(low);
    if value < 128
        token = [backslash 120 high low];
    else
        token = value;
    end
    charset = praxo.internal.portable_charset('single', value);
    next = index + 4;
    return;
end
if is_word_escape_char(ch)
    error('praxo:schema', 'Invalid pattern: unsupported regex escape');
end
if in_class
    if any(ch == [93 92 94 45 91])
        token = [backslash ch];
    else
        token = ch;
    end
else
    if any(ch == [46 91 93 123 125 40 41 42 43 63 94 36 124 92])
        token = [backslash ch];
    else
        token = ch;
    end
end
charset = praxo.internal.portable_charset('single', ch);
next = index + 2;
end

function result = is_word_escape_char(ch)
result = (ch >= 48 && ch <= 57) || (ch >= 65 && ch <= 90) || ...
    ch == 95 || (ch >= 97 && ch <= 122) || ch >= 128;
end

function result = is_hex(ch)
result = (ch >= 48 && ch <= 57) || (ch >= 65 && ch <= 70) || ...
    (ch >= 97 && ch <= 102);
end

function value = hex_value(ch)
if ch <= 57
    value = ch - 48;
elseif ch <= 70
    value = ch - 65 + 10;
else
    value = ch - 97 + 10;
end
end

function [token, charset, next] = translate_class(cps, start)
length_value = numel(cps);
backslash = 92;
out = [91];
cursor = start + 1;
negated = cursor <= length_value && cps(cursor) == 94;
if negated
    out(end + 1) = 94;
    cursor = cursor + 1;
end
content = false;
accumulated = praxo.internal.portable_charset('empty');
previous = [];
while cursor <= length_value
    ch = cps(cursor);
    if ch == 93
        if ~content
            error('praxo:schema', 'Invalid pattern: empty character class or unescaped delimiter');
        end
        out(end + 1) = 93;
        if negated
            charset = praxo.internal.portable_charset('complement', accumulated);
        else
            charset = accumulated;
        end
        token = out;
        next = cursor + 1;
        return;
    end
    if ch == 45 && ~isempty(previous) && cursor + 1 <= length_value && cps(cursor + 1) ~= 93
        if cps(cursor + 1) == backslash
            [high_token, high_set, after] = translate_escape(cps, cursor + 1, true);
            [high, valid] = single_code(high_set);
            if ~valid
                error('praxo:schema', 'Invalid pattern: unsupported character class range');
            end
        else
            high = cps(cursor + 1);
            high_token = class_char(high);
            after = cursor + 2;
        end
        [low, valid] = single_code(previous);
        if ~valid
            error('praxo:schema', 'Invalid pattern: unsupported character class range');
        end
        if high < low
            error('praxo:schema', 'Invalid pattern: invalid character class range');
        end
        out(end + 1) = 45;
        out = [out high_token];
        accumulated = praxo.internal.portable_charset('union', accumulated, [low high]);
        previous = [];
        content = true;
        cursor = after;
        continue;
    end
    if ch == backslash
        [atom_token, atom_set, cursor] = translate_escape(cps, cursor, true);
    elseif ch == 91
        atom_token = [backslash 91];
        atom_set = praxo.internal.portable_charset('single', 91);
        cursor = cursor + 1;
    else
        atom_token = class_char(ch);
        atom_set = praxo.internal.portable_charset('single', ch);
        cursor = cursor + 1;
    end
    out = [out atom_token];
    accumulated = praxo.internal.portable_charset('union', accumulated, atom_set);
    previous = atom_set;
    content = true;
end
error('praxo:schema', 'Invalid pattern: unterminated character class');
end

function result = class_char(ch)
if any(ch == [93 92 94 45 91])
    result = [92 ch];
else
    result = ch;
end
end

function [value, valid] = single_code(charset)
value = 0;
valid = size(charset, 1) == 1 && charset(1, 1) == charset(1, 2);
if valid
    value = charset(1, 1);
end
end
