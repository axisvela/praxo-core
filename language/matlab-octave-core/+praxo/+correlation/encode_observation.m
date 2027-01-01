function headers = encode_observation(trace_id, span_id, flags, tracestate, traceparent)
if nargin < 1
    trace_id = [];
end
if nargin < 2
    span_id = [];
end
if nargin < 3
    flags = '01';
end
if nargin < 4
    tracestate = [];
end
if nargin < 5
    traceparent = [];
end
if isempty(flags)
    flags = '01';
end
if ~(isempty(traceparent) && ~ischar(traceparent))
    parsed_parent = praxo.correlation.validate_traceparent(traceparent);
    if ~(isempty(trace_id) && ~ischar(trace_id)) || ...
            ~(isempty(span_id) && ~ischar(span_id))
        praxo.correlation.invalid('provide traceparent or trace_id/span_id, not both');
    end
    trace_id = parsed_parent.traceId;
    span_id = parsed_parent.spanId;
    flags = parsed_parent.flags;
end
traceparent = praxo.correlation.format_traceparent(trace_id, span_id, flags);
headers = struct('traceparent', traceparent);
if ~(isempty(tracestate) && ~ischar(tracestate))
    parsed_state = praxo.correlation.validate_tracestate(tracestate);
    if ~isempty(parsed_state)
        parts = cell(1, numel(parsed_state));
        for index = 1:numel(parsed_state)
            parts{index} = [parsed_state{index}.key '=' parsed_state{index}.value];
        end
        headers.tracestate = strjoin(parts, ',');
    end
end
end
