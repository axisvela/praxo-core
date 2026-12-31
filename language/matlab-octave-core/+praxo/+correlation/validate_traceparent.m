function result = validate_traceparent(value)
if ~ischar(value) || ~isrow(value) || numel(value) > 55
    praxo.correlation.invalid('traceparent must be a string of at most 55 characters');
end
tokens = regexp(value, '^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$', ...
    'tokens', 'once');
if isempty(tokens)
    praxo.correlation.invalid('traceparent must be strict lowercase version 00');
end
trace_id = tokens{1};
span_id = tokens{2};
flags = tokens{3};
if all(trace_id == '0')
    praxo.correlation.invalid('traceparent trace-id must not be all zero');
end
if all(span_id == '0')
    praxo.correlation.invalid('traceparent parent-id must not be all zero');
end
flag_value = hex2dec(flags);
result = struct('version', '00', 'traceId', trace_id, 'spanId', span_id, ...
    'flags', flags, 'sampled', logical(mod(flag_value, 2) == 1));
end
