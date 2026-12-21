function test_otel()
calls = {};
    function response = capture(method, url, headers, body)
        calls{end + 1} = struct('method', method, 'url', url, ...
            'headers', headers, 'body', body);
        response = struct('status', 200, 'body', '');
    end
clock = @() struct('epochNanos', '1794294000000000000', ...
    'createdAt', '2026-11-10T07:00:00.000000000Z');
data = praxo.json_make_object({ ...
    'name', praxo.json_make_string('echo'); ...
    'secret', praxo.json_make_string('hidden')});
event = praxo.event('tool.call', 's1', 'run-123', data);
sink = praxo.otel_sink('https://otel.test/v1/traces', 'checkout', {'name'}, @capture, clock);
sink = praxo.otel_emit(sink, event);
assert(numel(calls) == 1);
call = calls{1};
assert(strcmp(call.method, 'POST'));
assert(strcmp(call.url, 'https://otel.test/v1/traces'));
assert(strcmp(call.headers.content_type, 'application/json'));
payload = praxo.parse_json(call.body);
trace_id = span_text(payload, 'traceId');
span_id = span_text(payload, 'spanId');
assert(is_hex(trace_id, 32));
assert(is_hex(span_id, 16));
assert(strcmp(span_text(payload, 'name'), 'praxo.tool.call'));
assert(strcmp(span_text(payload, 'startTimeUnixNano'), '1794294000000000000'));
assert(strcmp(span_text(payload, 'endTimeUnixNano'), '1794294000000000000'));
span = first_span(payload);
assert(strcmp(attribute_value(span, 'praxo.event.type'), 'tool.call'));
assert(isempty(attribute_value(span, 'praxo.session.id')));
assert(isempty(attribute_value(span, 'praxo.run.id')));
assert(strcmp(attribute_value(span, 'praxo.event.at'), '1794294000000000000'));
assert(strcmp(attribute_value(span, 'praxo.event.data.name'), 'echo'));
assert(~strcmp(attribute_value(span, 'praxo.event.data.secret'), 'hidden'));
assert(strcmp(resource_service(payload), 'checkout'));
assert(strcmp(scope_name(payload), 'praxo-core'));

calls = {};
correlated_sink = praxo.otel_sink('https://otel.test/v1/traces', 'checkout', ...
    {'name'}, @capture, clock, true);
correlated_sink = praxo.otel_emit(correlated_sink, event);
assert(numel(calls) == 1);
correlated_span = first_span(praxo.parse_json(calls{1}.body));
assert(strcmp(attribute_value(correlated_span, 'praxo.session.id'), 's1'));
assert(strcmp(attribute_value(correlated_span, 'praxo.run.id'), 'run-123'));

calls = {};
sink = praxo.otel_emit(sink, event);
repeat = praxo.parse_json(calls{1}.body);
assert(strcmp(span_text(repeat, 'traceId'), trace_id));
assert(strcmp(span_text(repeat, 'spanId'), span_id));

calls = {};
excluded_sink = praxo.otel_sink('https://otel.test/v1/traces', 'checkout', {}, @capture, clock);
excluded_sink = praxo.otel_emit(excluded_sink, event);
excluded = first_span(praxo.parse_json(calls{1}.body));
assert(isempty(attribute_value(excluded, 'praxo.event.data.name')));
assert(isempty(attribute_value(excluded, 'praxo.event.data.secret')));

for status = [200, 201, 204, 299]
    accepted = praxo.otel_sink('https://otel.test/v1/traces', 'checkout', {}, ...
        @(m, u, h, b) struct('status', status, 'body', ''), clock);
    accepted = praxo.otel_emit(accepted, event);
end

caught = false;
try
    praxo.otel_emit(praxo.otel_sink('   ', 'checkout', {}, @capture, clock), event);
catch err
    caught = true;
    assert(~isempty(strfind(err.message, 'OTEL_URL')));
end
assert(caught);

body = repmat('collector down ', 1, 100);
caught = false;
try
    failing = praxo.otel_sink('https://otel.test/v1/traces', 'checkout', {}, ...
        @(m, u, h, b) struct('status', 503, 'body', body), clock);
    praxo.otel_emit(failing, event);
catch err
    caught = true;
    assert(~isempty(strfind(err.message, 'OTEL_HTTP')));
    assert(~isempty(strfind(err.message, '503')));
    assert(~isempty(strfind(err.message, 'collector down')));
    assert(numel(err.message) <= 600);
end
assert(caught);

metric_calls = {};
    function response = capture_metric(method, url, headers, body)
        metric_calls{end + 1} = struct('method', method, 'url', url, ...
            'headers', headers, 'body', body);
        response = struct('status', 200, 'body', '');
    end
metrics = praxo.otel_metrics('https://otel.test/v1/metrics', 'praxo-test', ...
    @capture_metric, clock);
metrics = praxo.otel_metrics_record_failure(metrics, struct( ...
    'code', 'AGENT_MAX_STEPS', ...
    'category', 'resource', ...
    'operation', 'run.execute'));
assert(numel(metric_calls) == 1);
metric_call = metric_calls{1};
assert(strcmp(metric_call.method, 'POST'));
assert(strcmp(metric_call.url, 'https://otel.test/v1/metrics'));
assert(strcmp(metric_call.headers.content_type, 'application/json'));
metric_payload = praxo.parse_json(metric_call.body);
metric = first_metric(metric_payload);
assert(strcmp(field_text(metric, 'name'), 'praxo.execution.failures'));
assert(strcmp(field_text(metric, 'unit'), '{failure}'));
sum_node = field_value(metric, 'sum');
assert(field_value(sum_node, 'aggregationTemporality').value == 2);
assert(field_value(sum_node, 'isMonotonic').value == true);
points = field_value(sum_node, 'dataPoints');
assert(numel(points.value) == 1);
point = points.value{1};
assert(strcmp(field_text(point, 'asInt'), '1'));
assert(strcmp(field_text(point, 'startTimeUnixNano'), '1794294000000000000'));
assert(strcmp(field_text(point, 'timeUnixNano'), '1794294000000000000'));
metric_attributes = attribute_map(point);
assert(numel(fieldnames(metric_attributes)) == 3);
assert(strcmp(metric_attributes.code, 'AGENT_MAX_STEPS'));
assert(strcmp(metric_attributes.category, 'resource'));
assert(strcmp(metric_attributes.operation, 'run.execute'));

default_metrics = praxo.otel_metrics();
assert(strcmp(default_metrics.endpoint, 'http://127.0.0.1:4318/v1/metrics'));

metric_calls = {};
rejected_labels = false;
try
    metrics = praxo.otel_metrics_record_failure(metrics, struct( ...
        'code', 'AGENT_MAX_STEPS', 'category', 'resource', ...
        'operation', 'run.execute', 'run_id', 'run-123'));
catch err
    rejected_labels = strcmp(err.identifier, 'praxo:AGENT_INVALID_OPTIONS') && ...
        ~isempty(strfind(err.message, 'AGENT_INVALID_OPTIONS'));
end
assert(rejected_labels);
assert(numel(metric_calls) == 0);

rejected_missing = false;
try
    metrics = praxo.otel_metrics_record_failure(metrics, struct( ...
        'code', 'AGENT_MAX_STEPS', 'category', 'resource'));
catch err
    rejected_missing = strcmp(err.identifier, 'praxo:AGENT_INVALID_OPTIONS');
end
assert(rejected_missing);

metric_failed = false;
try
    failing_metrics = praxo.otel_metrics('https://otel.test/v1/metrics', ...
        'praxo-test', @(m, u, h, b) struct('status', 503, 'body', body), clock);
    praxo.otel_metrics_record_failure(failing_metrics, struct( ...
        'code', 'AGENT_MAX_STEPS', 'category', 'resource', ...
        'operation', 'run.execute'));
catch err
    metric_failed = strcmp(err.identifier, 'praxo:otel') && ...
        ~isempty(strfind(err.message, 'OTEL_HTTP')) && ...
        ~isempty(strfind(err.message, '503'));
end
assert(metric_failed);
disp('test_otel passed');
end

function metric = first_metric(payload)
resource_metrics = field_value(payload, 'resourceMetrics');
resource_metric = resource_metrics.value{1};
scope_metrics = field_value(resource_metric, 'scopeMetrics');
scope_metric = scope_metrics.value{1};
metrics = field_value(scope_metric, 'metrics');
metric = metrics.value{1};
end

function result = attribute_map(node)
result = struct();
attributes = field_value(node, 'attributes');
for i = 1:numel(attributes.value)
    item = attributes.value{i};
    key = field_text(item, 'key');
    value = field_value(item, 'value');
    result.(key) = field_text(value, 'stringValue');
end
end

function span = first_span(payload)
resource_spans = field_value(payload, 'resourceSpans');
resource_span = resource_spans.value{1};
scope_spans = field_value(resource_span, 'scopeSpans');
spans = field_value(scope_spans.value{1}, 'spans');
span = spans.value{1};
end

function text = span_text(payload, key)
text = field_text(first_span(payload), key);
end

function name = resource_service(payload)
resource_spans = field_value(payload, 'resourceSpans');
resource = field_value(resource_spans.value{1}, 'resource');
name = attribute_value(resource, 'service.name');
end

function name = scope_name(payload)
resource_spans = field_value(payload, 'resourceSpans');
scope_spans = field_value(resource_spans.value{1}, 'scopeSpans');
scope = field_value(scope_spans.value{1}, 'scope');
name = field_text(scope, 'name');
end

function text = attribute_value(node, wanted)
text = '';
attributes = field_value(node, 'attributes');
for i = 1:numel(attributes.value)
    item = attributes.value{i};
    key = field_text(item, 'key');
    if strcmp(key, wanted)
        value = field_value(item, 'value');
        text = field_text(value, 'stringValue');
        return;
    end
end
end

function ok = is_hex(text, length)
ok = ischar(text) && numel(text) == length;
if ~ok, return; end
for i = 1:numel(text)
    if isempty(strfind('0123456789abcdef', text(i)))
        ok = false;
        return;
    end
end
end

function value = field_value(node, key)
[value, found] = praxo.json_field(node, key);
assert(found);
end

function text = field_text(node, key)
value = field_value(node, key);
assert(strcmp(value.kind, 'string'));
text = value.value;
end
