function context = propagator_extract(headers)
if isstruct(headers) && isscalar(headers)
    names = fieldnames(headers);
    values = cell(size(names));
    for index = 1:numel(names)
        values{index} = headers.(names{index});
    end
elseif isa(headers, 'containers.Map')
    names = headers.keys();
    values = cell(size(names));
    for index = 1:numel(names)
        values{index} = headers(names{index});
    end
else
    error('praxo:otel:INVALID_TRACEPARENT', 'INVALID_TRACEPARENT: headers must be an object');
end
lowered = struct();
for index = 1:numel(names)
    key = names{index};
    value = values{index};
    if ~ischar(key) || ~ischar(value)
        error('praxo:otel:INVALID_TRACEPARENT', ...
            'INVALID_TRACEPARENT: header names and values must be strings');
    end
    if any(double(value) < 32 | double(value) == 127)
        error('praxo:otel:INVALID_TRACEPARENT', ...
            'INVALID_TRACEPARENT: header value contains control characters');
    end
    lowered.(lower(key)) = value;
end
raw_parent = '';
if isfield(lowered, 'traceparent')
    raw_parent = lowered.traceparent;
end
raw_state = '';
if isfield(lowered, 'tracestate')
    raw_state = lowered.tracestate;
end
state_text = '';
if isfield(lowered, 'tracestate')
    try
        members = praxo.correlation.validate_tracestate(raw_state);
    catch
        error('praxo:otel:INVALID_TRACEPARENT', ...
            'INVALID_TRACEPARENT: invalid tracestate');
    end
    if isempty(members)
        state_text = '';
    else
        parts = cell(1, numel(members));
        for index = 1:numel(members)
            parts{index} = [members{index}.key '=' members{index}.value];
        end
        state_text = strjoin(parts, ',');
    end
end
context = struct('traceId', '', 'spanId', '', 'flags', '', ...
    'sampled', false, 'tracestate', state_text, 'traceparent', '', ...
    'present', false);
if isempty(raw_parent)
    return;
end
try
    parsed = praxo.correlation.validate_traceparent(raw_parent);
catch
    error('praxo:otel:INVALID_TRACEPARENT', ...
        'INVALID_TRACEPARENT: invalid traceparent');
end
context.traceId = parsed.traceId;
context.spanId = parsed.spanId;
context.flags = parsed.flags;
context.sampled = parsed.sampled;
context.traceparent = raw_parent;
context.present = true;
end
