function observation = decode_observation(headers)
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
    praxo.correlation.invalid('headers must be an object');
end
lowered = struct();
for index = 1:numel(names)
    key = names{index};
    value = values{index};
    if ~ischar(key) || ~ischar(value)
        praxo.correlation.invalid('header names and values must be strings');
    end
    if praxo.correlation.corr_helper('has_control', value)
        praxo.correlation.invalid('header value contains control characters');
    end
    lowered.(lower(key)) = value;
end
if ~isfield(lowered, 'traceparent')
    praxo.correlation.invalid('traceparent header is required');
end
parsed = praxo.correlation.validate_traceparent(lowered.traceparent);
state_raw = [];
if isfield(lowered, 'tracestate')
    state_raw = lowered.tracestate;
end
if ~(isempty(state_raw) && ~ischar(state_raw))
    parsed_state = praxo.correlation.validate_tracestate(state_raw);
    if isempty(parsed_state)
        normalized = [];
    else
        parts = cell(1, numel(parsed_state));
        for index = 1:numel(parsed_state)
            parts{index} = [parsed_state{index}.key '=' parsed_state{index}.value];
        end
        normalized = strjoin(parts, ',');
    end
else
    normalized = [];
end
observation = struct('traceId', parsed.traceId, 'spanId', parsed.spanId, ...
    'flags', parsed.flags, 'sampled', parsed.sampled, ...
    'tracestate', normalized);
end
