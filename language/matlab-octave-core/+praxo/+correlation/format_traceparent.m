function value = format_traceparent(trace_id, span_id, flags)
if nargin < 3 || isempty(flags)
    flags = '01';
end
if ~ischar(trace_id) || isempty(regexp(trace_id, '^[0-9a-f]{32}$', 'once')) || ...
        all(trace_id == '0')
    praxo.correlation.invalid('trace-id must be 32 lowercase hex characters');
end
if ~ischar(span_id) || isempty(regexp(span_id, '^[0-9a-f]{16}$', 'once')) || ...
        all(span_id == '0')
    praxo.correlation.invalid('span-id must be 16 lowercase hex characters');
end
if ~ischar(flags) || isempty(regexp(flags, '^[0-9a-f]{2}$', 'once'))
    praxo.correlation.invalid('trace flags must be 2 lowercase hex characters');
end
value = ['00-' trace_id '-' span_id '-' flags];
praxo.correlation.validate_traceparent(value);
end
