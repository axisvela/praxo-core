function headers = propagator_inject(context)
if ~isstruct(context) || ~isscalar(context)
    error('praxo:otel:INVALID_TRACEPARENT', ...
        'INVALID_TRACEPARENT: context must be an object');
end
flags = '01';
if isfield(context, 'flags') && ~isempty(context.flags)
    flags = context.flags;
end
state_text = '';
if isfield(context, 'tracestate') && ischar(context.tracestate)
    state_text = context.tracestate;
end
trace_id = '';
span_id = '';
if isfield(context, 'traceId')
    trace_id = context.traceId;
end
if isfield(context, 'spanId')
    span_id = context.spanId;
end
if isfield(context, 'traceparent') && ischar(context.traceparent) && ...
        ~isempty(context.traceparent)
    try
        parsed = praxo.correlation.validate_traceparent(context.traceparent);
    catch
        error('praxo:otel:INVALID_TRACEPARENT', ...
            'INVALID_TRACEPARENT: invalid traceparent');
    end
    trace_id = parsed.traceId;
    span_id = parsed.spanId;
    flags = parsed.flags;
end
if isempty(trace_id) || isempty(span_id)
    error('praxo:otel:INVALID_TRACEPARENT', ...
        'INVALID_TRACEPARENT: traceId and spanId are required');
end
try
    traceparent = praxo.correlation.format_traceparent(trace_id, span_id, flags);
catch
    error('praxo:otel:INVALID_TRACEPARENT', ...
        'INVALID_TRACEPARENT: invalid traceparent');
end
headers = struct('traceparent', traceparent);
if ~isempty(state_text)
    try
        members = praxo.correlation.validate_tracestate(state_text);
    catch
        error('praxo:otel:INVALID_TRACEPARENT', ...
            'INVALID_TRACEPARENT: invalid tracestate');
    end
    parts = cell(1, numel(members));
    for index = 1:numel(members)
        parts{index} = [members{index}.key '=' members{index}.value];
    end
    headers.tracestate = strjoin(parts, ',');
end
end
