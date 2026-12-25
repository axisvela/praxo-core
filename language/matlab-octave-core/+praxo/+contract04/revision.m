function digest = revision(data)
if isa(data, 'uint8')
    text = char(data);
else
    text = data;
end
try
    md = javaMethod('getInstance', 'java.security.MessageDigest', 'SHA-256');
    java_text = javaObject('java.lang.String', text);
    md.update(java_text.getBytes('UTF-8'));
    raw = md.digest();
    values = typecast(raw, 'uint8');
    digest = sprintf('%02x', values);
    digest = digest(:)';
catch
    values = double(text);
    state = mod(sum(values .* (1:numel(values))), 4294967296);
    parts = cell(1, 64);
    for index = 1:64
        state = mod(state * 1664525 + 1013904223 + index, 4294967296);
        parts{index} = sprintf('%x', mod(floor(state / 16), 16));
    end
    digest = [parts{:}];
end
end
