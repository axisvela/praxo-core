function test_lifecycle05()
test_options_and_propagation();
test_core_agent_lifecycle();
test_policy_denial_and_privacy();
test_non_blocking_and_dedup();
disp('test_lifecycle05 passed');
end

function test_options_and_propagation()
caught = false;
try
    praxo.otel.lifecycle_options(struct('mode', 'legacy'));
catch err
    caught = true;
end
assert(caught);
options = praxo.otel.lifecycle_options();
assert(strcmp(options.mode, 'lifecycle-v1'));
assert(strcmp(options.endpoint, 'http://127.0.0.1:4318/v1/traces'));
headers = praxo.otel.propagator_inject(struct( ...
    'traceId', '0123456789abcdef0123456789abcdef', ...
    'spanId', '0123456789abcdef', 'flags', '01', ...
    'tracestate', 'vendor=value'));
assert(strcmp(headers.traceparent, ...
    '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01'));
assert(strcmp(headers.tracestate, 'vendor=value'));
context = praxo.otel.propagator_extract(struct( ...
    'Traceparent', headers.traceparent, 'Tracestate', 'vendor=value', ...
    'baggage', 'tenant=secret'));
assert(strcmp(context.traceId, '0123456789abcdef0123456789abcdef'));
assert(strcmp(context.spanId, '0123456789abcdef'));
assert(strcmp(context.tracestate, 'vendor=value'));
assert(~isfield(context, 'baggage'));
caught = false;
try
    praxo.otel.propagator_extract(struct('traceparent', ...
        '00-0123456789ABCDEF0123456789ABCDEF-0123456789abcdef-01'));
catch err
    caught = true;
end
assert(caught);
end

function test_core_agent_lifecycle()
trace_calls = {};
    function response = capture_trace(method, url, headers, body)
        trace_calls{end + 1} = struct('method', method, 'url', url, ...
            'headers', headers, 'body', body);
        response = struct('status', 200, 'body', '');
    end
metric_calls = {};
    function response = capture_metric(method, url, headers, body)
        metric_calls{end + 1} = struct('method', method, 'url', url, ...
            'headers', headers, 'body', body);
        response = struct('status', 200, 'body', '');
    end
remote_trace = '11111111111111111111111111111111';
remote_span = '2222222222222222';
traceparent = ['00-' remote_trace '-' remote_span '-01'];
link_trace = '33333333333333333333333333333333';
link_span = '4444444444444444';
lifecycle = praxo.otel.lifecycle_new(struct( ...
    'endpoint', 'https://otel.test/v1/traces', ...
    'metricsEndpoint', 'https://otel.test/v1/metrics', ...
    'serviceName', 'checkout', 'transport', @capture_trace, ...
    'metricsTransport', @capture_metric, 'traceparent', traceparent, ...
    'links', @(event) struct('traceId', link_trace, 'spanId', link_span)));
assert(isempty(lifecycle.lastError()));
events = {};
    function forward_event(event)
        events{end + 1} = event;
        lifecycle.observe(event);
    end
step_seen = 0;
    function response = lifecycle_model(request)
        step_seen = step_seen + 1;
        if step_seen == 1
            call = struct('id', 'c1', 'name', 'echo', ...
                'arguments', praxo.parse_json('{"value":"x"}'));
            response = struct('content', '', 'toolCalls', {{call}});
        else
            response = struct('content', 'done');
        end
    end
    function value = lifecycle_tool(arguments)
        value = arguments;
    end
    function allowed = lifecycle_policy(action)
        allowed = true;
    end
options = struct('policy', @lifecycle_policy, 'sessionId', 'session-1', ...
    'lifecycleObserver', struct('observe', @forward_event));
tools = {struct('name', 'echo', 'invoke', @lifecycle_tool)};
result = praxo.agent_run('go', @lifecycle_model, tools, options);
assert(isempty(result.errorCode) && strcmp(result.output, 'done'));
counts = containers.Map('KeyType', 'char', 'ValueType', 'double');
for index = 1:numel(events)
    event = events{index};
    key = [event.kind ':' event.phase ':' event.outcome];
    if counts.isKey(key)
        counts(key) = counts(key) + 1;
    else
        counts(key) = 1;
    end
    assert(strcmp(event.runId, result.runId) && ...
        strcmp(event.rootRunId, result.runId) && ...
        strcmp(event.sessionId, 'session-1'));
end
for key = {'run:start:', 'run:end:completed', ...
        'policy:start:', 'policy:end:completed', ...
        'modelAction:start:', 'modelAction:end:completed', ...
        'modelAttempt:start:', 'modelAttempt:end:completed', ...
        'toolAction:start:', 'toolAction:end:completed', ...
        'toolAttempt:start:', 'toolAttempt:end:completed'}
    assert(counts.isKey(key{1}) && counts(key{1}) > 0, ['missing ' key{1}]);
end
spans = lifecycle.spans();
assert(numel(spans) == numel(events) / 2, lifecycle.lastError());
by_name = containers.Map('KeyType', 'char', 'ValueType', 'any');
for index = 1:numel(spans)
    span = spans{index};
    assert(~isempty(regexp(span.traceId, '^[0-9a-f]{32}$', 'once')));
    assert(~isempty(regexp(span.spanId, '^[0-9a-f]{16}$', 'once')));
    assert(span.endAt >= span.startAt && span.durationSeconds >= 0);
    assert(isempty(find_attribute(span, 'praxo.run.id')));
    assert(isempty(find_attribute(span, 'praxo.session.id')));
    by_name(span.name) = span;
end
for name = {'agent.run', 'policy.evaluate', 'model.generate', ...
        'model.attempt', 'tool.invoke', 'tool.attempt'}
    assert(by_name.isKey(name{1}), ['missing span ' name{1}]);
end
run_span = by_name('agent.run');
assert(strcmp(run_span.traceId, remote_trace));
assert(strcmp(run_span.parentSpanId, remote_span));
assert(numel(run_span.links) == 1 && ...
    strcmp(run_span.links{1}.traceId, link_trace) && ...
    strcmp(run_span.links{1}.spanId, link_span));
assert(strcmp(find_attribute(run_span, 'praxo.outcome'), 'completed'));
assert(run_span.status.code == 1);
model_action = by_name('model.generate');
assert(strcmp(model_action.parentSpanId, run_span.spanId));
model_attempt = by_name('model.attempt');
assert(strcmp(model_attempt.parentSpanId, model_action.spanId));
tool_action = by_name('tool.invoke');
assert(strcmp(tool_action.parentSpanId, run_span.spanId));
tool_attempt = by_name('tool.attempt');
assert(strcmp(tool_attempt.parentSpanId, tool_action.spanId));
policy_span = by_name('policy.evaluate');
assert(strcmp(policy_span.parentSpanId, run_span.spanId) || ...
    strcmp(policy_span.parentSpanId, model_action.spanId) || ...
    strcmp(policy_span.parentSpanId, tool_action.spanId));
assert(numel(trace_calls) == numel(spans), sprintf('calls=%d spans=%d err=%s', numel(trace_calls), numel(spans), lifecycle.lastError()));
for index = 1:numel(trace_calls)
    assert(strcmp(trace_calls{index}.method, 'POST'));
    assert(strcmp(trace_calls{index}.url, 'https://otel.test/v1/traces'));
    payload = praxo.parse_json(trace_calls{index}.body);
    assert(strcmp(resource_service(payload), 'checkout'));
end
metric_names = {};
for index = 1:numel(metric_calls)
    payload = praxo.parse_json(metric_calls{index}.body);
    metric = first_metric(payload);
    metric_names{end + 1} = field_text(metric, 'name');
    labels = metric_labels(metric);
    for field = fieldnames(labels)'
        assert(any(strcmp(field{1}, {'outcome', 'code', 'category', ...
            'operation', 'kind'})));
    end
end
assert(any(strcmp(metric_names, 'praxo.execution.runs')), ...
    [strjoin(metric_names, ',') ' err=' lifecycle.lastError()]);
assert(any(strcmp(metric_names, 'praxo.execution.run.duration')), ...
    [strjoin(metric_names, ',') ' err=' lifecycle.lastError()]);
assert(any(strcmp(metric_names, 'praxo.execution.attempts')));
assert(~any(strcmp(metric_names, 'praxo.execution.failures')));
end

function test_policy_denial_and_privacy()
trace_calls = {};
    function response = capture(method, url, headers, body)
        trace_calls{end + 1} = struct('method', method, 'url', url, ...
            'headers', headers, 'body', body);
        response = struct('status', 200, 'body', '');
    end
lifecycle = praxo.otel.lifecycle_new(struct( ...
    'endpoint', 'https://otel.test/v1/traces', ...
    'metricsEndpoint', 'https://otel.test/v1/metrics', ...
    'includeCorrelationIds', true, 'transport', @capture));
    function response = done_model(request)
        response = struct('content', 'done');
    end
    function allowed = deny_policy(action)
        allowed = false;
    end
options = struct('policy', @deny_policy, 'sessionId', 'session-1', ...
    'lifecycleObserver', lifecycle);
result = praxo.agent_run('go', @done_model, {}, options);
assert(strcmp(result.errorCode, 'AGENT_POLICY_DENIED'));
spans = lifecycle.spans();
run_span = [];
policy_span = [];
for index = 1:numel(spans)
    if strcmp(spans{index}.name, 'agent.run'), run_span = spans{index}; end
    if strcmp(spans{index}.name, 'policy.evaluate'), policy_span = spans{index}; end
end
assert(~isempty(run_span) && ~isempty(policy_span));
assert(strcmp(find_attribute(run_span, 'praxo.outcome'), 'policy-denied'));
assert(run_span.status.code == 0);
assert(strcmp(find_attribute(run_span, 'praxo.run.id'), result.runId));
assert(strcmp(find_attribute(run_span, 'praxo.session.id'), 'session-1'));
assert(strcmp(find_attribute(policy_span, 'praxo.outcome'), 'policy-denied'));
assert(strcmp(find_attribute(policy_span, 'praxo.error.code'), ...
    'AGENT_POLICY_DENIED'));
assert(policy_span.status.code == 0);
assert(~isempty(trace_calls));
end

function test_non_blocking_and_dedup()
quiet_calls = 0;
    function response = fail_transport(method, url, headers, body)
        quiet_calls = quiet_calls + 1;
        response = struct('status', 503, 'body', 'collector down');
    end
lifecycle = praxo.otel.lifecycle_new(struct( ...
    'endpoint', 'https://otel.test/v1/traces', ...
    'metricsEndpoint', 'https://otel.test/v1/metrics', ...
    'transport', @fail_transport));
    function observer(event)
        throw_error();
    end
    function throw_error()
        error('observer failure');
    end
    function response = done_model(request)
        response = struct('content', 'done');
    end
    function allowed = allow_policy(action)
        allowed = true;
    end
options = struct('policy', @allow_policy, 'sessionId', 'session-1', ...
    'lifecycleObserver', lifecycle);
result = praxo.agent_run('go', @done_model, {}, options);
assert(isempty(result.errorCode) && strcmp(result.output, 'done'));
assert(~isempty(lifecycle.lastError()));
assert(~isempty(strfind(lifecycle.lastError(), 'OTEL_HTTP')));
flush = lifecycle.flush();
assert(flush.pending > 0 && flush.exported == 0);
throwing = struct('observe', @observer);
options.lifecycleObserver = throwing;
result = praxo.agent_run('go', @done_model, {}, options);
assert(isempty(result.errorCode) && strcmp(result.output, 'done'));
legacy_calls = {};
    function legacy(event)
        legacy_calls{end + 1} = event;
    end
dedup = praxo.otel.lifecycle_new(struct('legacyEventSink', @legacy));
assert(~dedup.legacy_event_sink(struct('kind', 'run.started', ...
    'sessionId', 's', 'runId', 'r')));
assert(~dedup.legacy_event_sink(struct('kind', 'run.completed', ...
    'sessionId', 's', 'runId', 'r')));
assert(dedup.legacy_event_sink(struct('kind', 'tool.interrupt', ...
    'sessionId', 's', 'runId', 'r')));
assert(~dedup.legacy_event_sink(struct('kind', 'tool.interrupt', ...
    'sessionId', 's', 'runId', 'r')));
assert(numel(legacy_calls) == 1);
assert(dedup.deduped() == 3);
end

function text = find_attribute(span, key)
text = '';
for index = 1:numel(span.attributes)
    item = span.attributes{index};
    if strcmp(item.key, key)
        text = item.value;
        return;
    end
end
end

function metric = first_metric(payload)
resource_metrics = field_value(payload, 'resourceMetrics');
resource_metric = resource_metrics.value{1};
scope_metrics = field_value(resource_metric, 'scopeMetrics');
scope_metric = scope_metrics.value{1};
metrics = field_value(scope_metric, 'metrics');
metric = metrics.value{1};
end

function result = metric_labels(metric)
[sum_node, found] = praxo.json_field(metric, 'sum');
if ~found
    sum_node = field_value(metric, 'histogram');
end
points = field_value(sum_node, 'dataPoints');
attributes = field_value(points.value{1}, 'attributes');
result = struct();
for index = 1:numel(attributes.value)
    item = attributes.value{index};
    result.(field_text(item, 'key')) = ...
        field_text(field_value(item, 'value'), 'stringValue');
end
end

function text = field_text(node, key)
value = field_value(node, key);
if strcmp(value.kind, 'string')
    text = value.value;
else
    text = '';
end
end

function name = resource_service(payload)
resource_spans = field_value(payload, 'resourceSpans');
resource = field_value(resource_spans.value{1}, 'resource');
attributes = field_value(resource, 'attributes');
name = '';
for index = 1:numel(attributes.value)
    item = attributes.value{index};
    if strcmp(field_text(item, 'key'), 'service.name')
        name = field_text(field_value(item, 'value'), 'stringValue');
        return;
    end
end
end

function value = field_value(node, key)
[value, found] = praxo.json_field(node, key);
assert(found);
end
