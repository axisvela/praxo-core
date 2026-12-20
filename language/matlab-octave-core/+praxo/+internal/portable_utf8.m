function result = portable_utf8(op, value)
switch op
    case 'decode'
        result = decode_utf8(value);
    case 'encode'
        result = encode_utf8(value);
    otherwise
        error('praxo:schema', 'Invalid pattern');
end
end

function cps = decode_utf8(bytes)
cps = zeros(1, numel(bytes));
count = 0;
i = 1;
while i <= numel(bytes)
    first = bytes(i);
    if first < 128
        code = first;
        i = i + 1;
    elseif first >= 194 && first <= 223
        if i + 1 > numel(bytes)
            error('praxo:schema', 'Invalid pattern');
        end
        if ~is_continuation(bytes(i + 1))
            error('praxo:schema', 'Invalid pattern');
        end
        code = (first - 192) * 64 + bytes(i + 1) - 128;
        i = i + 2;
    elseif first >= 224 && first <= 239
        if i + 2 > numel(bytes)
            error('praxo:schema', 'Invalid pattern');
        end
        if ~is_continuation(bytes(i + 1)) || ~is_continuation(bytes(i + 2))
            error('praxo:schema', 'Invalid pattern');
        end
        code = (first - 224) * 4096 + (bytes(i + 1) - 128) * 64 + bytes(i + 2) - 128;
        if code < 2048 || (code >= 55296 && code <= 57343)
            error('praxo:schema', 'Invalid pattern');
        end
        i = i + 3;
    elseif first >= 240 && first <= 244
        if i + 3 > numel(bytes)
            error('praxo:schema', 'Invalid pattern');
        end
        if ~is_continuation(bytes(i + 1)) || ~is_continuation(bytes(i + 2)) || ...
                ~is_continuation(bytes(i + 3))
            error('praxo:schema', 'Invalid pattern');
        end
        code = (first - 240) * 262144 + (bytes(i + 1) - 128) * 4096 + ...
            (bytes(i + 2) - 128) * 64 + bytes(i + 3) - 128;
        if code < 65536 || code > 1114111
            error('praxo:schema', 'Invalid pattern');
        end
        i = i + 4;
    else
        error('praxo:schema', 'Invalid pattern');
    end
    count = count + 1;
    cps(count) = code;
end
cps = cps(1:count);
end

function result = is_continuation(value)
result = value >= 128 && value <= 191;
end

function bytes = encode_utf8(cps)
bytes = zeros(1, 4 * numel(cps));
count = 0;
for i = 1:numel(cps)
    code = cps(i);
    if code < 128
        count = count + 1;
        bytes(count) = code;
    elseif code < 2048
        count = count + 1;
        bytes(count) = 192 + floor(code / 64);
        count = count + 1;
        bytes(count) = 128 + mod(code, 64);
    elseif code < 65536
        count = count + 1;
        bytes(count) = 224 + floor(code / 4096);
        count = count + 1;
        bytes(count) = 128 + mod(floor(code / 64), 64);
        count = count + 1;
        bytes(count) = 128 + mod(code, 64);
    else
        count = count + 1;
        bytes(count) = 240 + floor(code / 262144);
        count = count + 1;
        bytes(count) = 128 + mod(floor(code / 4096), 64);
        count = count + 1;
        bytes(count) = 128 + mod(floor(code / 64), 64);
        count = count + 1;
        bytes(count) = 128 + mod(code, 64);
    end
end
bytes = char(bytes(1:count));
end
