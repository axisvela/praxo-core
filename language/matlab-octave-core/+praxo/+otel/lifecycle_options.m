function options = lifecycle_options(input)
if nargin < 1 || isempty(input)
    input = struct();
end
if ~isstruct(input) || ~isscalar(input)
    error('praxo:otel', 'lifecycle options must be a struct');
end
options = struct('mode', 'lifecycle-v1', ...
    'endpoint', 'http://127.0.0.1:4318/v1/traces', ...
    'metricsEndpoint', 'http://127.0.0.1:4318/v1/metrics', ...
    'serviceName', 'praxo-core', ...
    'includeCorrelationIds', false, ...
    'links', [], 'transport', [], 'metricsTransport', [], ...
    'clock', [], 'traceparent', '', 'tracestate', '', ...
    'parent', [], 'legacyEventSink', [], 'dedupLegacyEvents', true);
names = fieldnames(input);
for index = 1:numel(names)
    name = names{index};
    if ~isfield(options, name)
        error('praxo:otel', ['unknown lifecycle option: ' name]);
    end
    options.(name) = input.(name);
end
if ~ischar(options.mode) || ~strcmp(options.mode, 'lifecycle-v1')
    error('praxo:otel', 'lifecycle mode must be lifecycle-v1');
end
if ~ischar(options.endpoint) || isempty(strtrim(options.endpoint))
    error('praxo:otel', 'OTEL_URL: otel: endpoint is required');
end
if ~ischar(options.metricsEndpoint)
    options.metricsEndpoint = '';
end
if ~ischar(options.serviceName) || isempty(options.serviceName)
    options.serviceName = 'praxo-core';
end
if ~islogical(options.includeCorrelationIds) || ~isscalar(options.includeCorrelationIds)
    error('praxo:otel', 'includeCorrelationIds must be boolean');
end
if ~islogical(options.dedupLegacyEvents) || ~isscalar(options.dedupLegacyEvents)
    error('praxo:otel', 'dedupLegacyEvents must be boolean');
end
if ~isempty(options.transport) && ~isa(options.transport, 'function_handle')
    error('praxo:otel', 'transport must be a function handle');
end
if ~isempty(options.metricsTransport) && ~isa(options.metricsTransport, 'function_handle')
    error('praxo:otel', 'metricsTransport must be a function handle');
end
if ~isempty(options.links) && ~isa(options.links, 'function_handle') && ...
        ~iscell(options.links)
    error('praxo:otel', 'links must be a function handle or cell array');
end
if ~isempty(options.legacyEventSink) && ~isa(options.legacyEventSink, 'function_handle')
    error('praxo:otel', 'legacyEventSink must be a function handle');
end
options.parentContext = [];
if isstruct(options.parent) && isscalar(options.parent)
    options.parentContext = options.parent;
end
if ischar(options.traceparent) && ~isempty(options.traceparent)
    headers = struct('traceparent', options.traceparent);
    if ischar(options.tracestate) && ~isempty(options.tracestate)
        headers.tracestate = options.tracestate;
    end
    options.parentContext = praxo.otel.propagator_extract(headers);
elseif ischar(options.tracestate) && ~isempty(options.tracestate)
    praxo.otel.propagator_extract(struct('tracestate', options.tracestate));
end
end
