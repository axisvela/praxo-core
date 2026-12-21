function metrics = otel_metrics_record_failure(metrics, labels)
endpoint = strtrim(metrics.endpoint);
if isempty(endpoint)
    error('praxo:otel', 'OTEL_URL: otel: endpoint is required');
end
bounded = validate_labels(labels);
stamp = clock_stamp(metrics.clock);
service = metrics.serviceName;
if isempty(service), service = 'praxo-core'; end
attributes = { ...
    attribute('code', bounded.code), ...
    attribute('category', bounded.category), ...
    attribute('operation', bounded.operation)};
point = praxo.json_make_object({ ...
    'attributes', praxo.json_make_array(attributes); ...
    'startTimeUnixNano', praxo.json_make_string(stamp); ...
    'timeUnixNano', praxo.json_make_string(stamp); ...
    'asInt', praxo.json_make_string('1')});
metric = praxo.json_make_object({ ...
    'name', praxo.json_make_string('praxo.execution.failures'); ...
    'description', praxo.json_make_string( ...
        'Execution failures with bounded classification labels'); ...
    'unit', praxo.json_make_string('{failure}'); ...
    'sum', praxo.json_make_object({ ...
        'dataPoints', praxo.json_make_array({point}); ...
        'aggregationTemporality', praxo.json_make_number(2); ...
        'isMonotonic', praxo.json_make_bool(true)})});
scope_metric = praxo.json_make_object({ ...
    'scope', praxo.json_make_object({ ...
        'name', praxo.json_make_string('praxo-core')}); ...
    'metrics', praxo.json_make_array({metric})});
resource_metric = praxo.json_make_object({ ...
    'resource', praxo.json_make_object({ ...
        'attributes', praxo.json_make_array({ ...
            attribute('service.name', service)})}); ...
    'scopeMetrics', praxo.json_make_array({scope_metric})});
payload = praxo.json_make_object({ ...
    'resourceMetrics', praxo.json_make_array({resource_metric})});
body = praxo.encode_json(payload);
headers = struct('content_type', 'application/json');
if isempty(metrics.transport)
    response = default_transport('POST', endpoint, headers, body);
else
    response = metrics.transport('POST', endpoint, headers, body);
end
if ~isstruct(response) || ~isscalar(response) || ~isfield(response, 'status')
    error('praxo:otel', 'OTEL_HTTP: otel: transport returned an invalid response');
end
status = response.status;
if ischar(status), status = str2double(status); end
if ~isnumeric(status) || ~isscalar(status) || ~isfinite(status)
    error('praxo:otel', 'OTEL_HTTP: otel: transport returned an invalid response');
end
if status >= 200 && status < 300
    return;
end
text = '';
if isfield(response, 'body')
    text = bounded_body(response.body);
end
error('praxo:otel', 'OTEL_HTTP: otel: HTTP %d: %s', status, text);
end

function bounded = validate_labels(labels)
if ~isstruct(labels) || ~isscalar(labels)
    error('praxo:AGENT_INVALID_OPTIONS', ...
        'AGENT_INVALID_OPTIONS: execution: metric labels must be a struct');
end
names = fieldnames(labels);
allowed = {'code', 'category', 'operation'};
for i = 1:numel(names)
    if ~any(strcmp(names{i}, allowed))
        error('praxo:AGENT_INVALID_OPTIONS', ...
            'AGENT_INVALID_OPTIONS: execution: unbounded metric label: %s', names{i});
    end
end
bounded = struct();
for i = 1:numel(allowed)
    field = allowed{i};
    if ~isfield(labels, field) || ~ischar(labels.(field)) || isempty(labels.(field))
        error('praxo:AGENT_INVALID_OPTIONS', ...
            'AGENT_INVALID_OPTIONS: execution: missing metric label: %s', field);
    end
    bounded.(field) = labels.(field);
end
end

function value = attribute(key, text)
value = praxo.json_make_object({ ...
    'key', praxo.json_make_string(key); ...
    'value', praxo.json_make_object({ ...
        'stringValue', praxo.json_make_string(text)})});
end

function stamp = clock_stamp(clock)
if isempty(clock)
    seconds = (now() - 719529) * 86400;
    stamp = whole_nanos(seconds);
    return;
end
parts = clock();
if isstruct(parts) && isfield(parts, 'epochNanos')
    value = parts.epochNanos;
    if ischar(value)
        stamp = value;
    else
        stamp = sprintf('%.0f', value);
    end
    return;
end
if isstruct(parts) && isfield(parts, 'seconds')
    seconds = parts.seconds;
    nanos = 0;
    if isfield(parts, 'nanos'), nanos = parts.nanos; end
    stamp = sprintf('%.0f', floor(seconds) * 1e9 + nanos);
    return;
end
if isnumeric(parts) && isscalar(parts)
    stamp = whole_nanos(parts);
    return;
end
error('praxo:otel', 'OTEL_HTTP: otel: invalid clock');
end

function stamp = whole_nanos(seconds)
whole = floor(seconds);
fraction = round((seconds - whole) * 1e9);
if fraction >= 1e9
    whole = whole + 1;
    fraction = fraction - 1e9;
end
stamp = sprintf('%.0f', whole * 1e9 + fraction);
end

function text = bounded_body(body)
text = '';
if ischar(body)
    text = body;
elseif isstruct(body)
    try
        text = praxo.encode_json(body);
    catch
        text = '';
    end
end
if numel(text) > 512
    text = text(1:512);
end
end

function response = default_transport(method, url, headers, body)
header_cell = cell(0, 2);
content_type = 'application/json';
if isstruct(headers) && isfield(headers, 'content_type') && ischar(headers.content_type)
    content_type = headers.content_type;
end
header_cell(end + 1, :) = {'Content-Type', content_type};
try
    response = praxo.transport.http_default('otel', method, url, ...
        header_cell, body, 30, 0, false);
catch err
    response = struct('status', 0, 'body', err.message);
end
end
