function lifecycle_observe(state, event)
if ~isstruct(event) || ~isscalar(event) || ~isfield(event, 'kind')
    return;
end
try
    phase = '';
    if isfield(event, 'phase'), phase = event.phase; end
    if strcmp(phase, 'start')
        start_span(state, event);
    elseif strcmp(phase, 'end')
        end_span(state, event);
    end
catch err
    state('lastError') = bounded_message(err);
end
end

function start_span(state, event)
options = state('options');
kind = event.kind;
run_id = field_text(event, 'runId');
action_id = field_text(event, 'actionId');
attempt_id = field_text(event, 'attemptId');
key = span_key(kind, run_id, action_id, attempt_id);
active = state('active');
[started_at, parent] = resolve_parent(state, active, event, kind, ...
    run_id, action_id);
[trace_id, span_id] = praxo.otel.lifecycle_internal('next_span_ids', ...
    state, parent.traceId);
attributes = praxo.otel.lifecycle_internal('attributes', event, ...
    options.includeCorrelationIds);
links = resolve_links(options, event);
entry = struct();
entry.kind = kind;
entry.spanId = span_id;
entry.traceId = trace_id;
entry.parentSpanId = parent.spanId;
entry.startedAt = started_at;
entry.event = event;
entry.attributes = attributes;
entry.links = links;
active(key) = entry;
end

function end_span(state, event)
options = state('options');
kind = event.kind;
run_id = field_text(event, 'runId');
action_id = field_text(event, 'actionId');
attempt_id = field_text(event, 'attemptId');
key = span_key(kind, run_id, action_id, attempt_id);
active = state('active');
if ~isKey(active, key)
    return;
end
current = active(key);
remove(active, key);
ended_at = event_time(event);
if ended_at < current.startedAt
    ended_at = current.startedAt;
end
duration = max(0, ended_at - current.startedAt);
outcome = field_text(event, 'outcome');
if isempty(outcome)
    outcome = 'completed';
end
err = [];
if isfield(event, 'error')
    err = event.error;
end
attributes = current.attributes;
attributes = praxo.otel.lifecycle_internal('append_attribute', ...
    attributes, 'praxo.outcome', outcome);
if isstruct(err) && isscalar(err)
    for name = {'code', 'category', 'operation'}
        if isfield(err, name{1}) && ischar(err.(name{1})) && ~isempty(err.(name{1}))
            attributes = praxo.otel.lifecycle_internal( ...
                'append_attribute', attributes, ...
                ['praxo.error.' name{1}], err.(name{1}));
        end
    end
end
status = praxo.otel.lifecycle_internal('status', outcome, err);
start_nanos = praxo.otel.lifecycle_internal('seconds_to_nanos', current.startedAt);
end_nanos = praxo.otel.lifecycle_internal('seconds_to_nanos', ended_at);
span = struct();
span.name = praxo.lifecycle.core('span_name', kind);
span.kind = kind;
span.traceId = current.traceId;
span.spanId = current.spanId;
span.parentSpanId = current.parentSpanId;
span.startTimeUnixNano = start_nanos;
span.endTimeUnixNano = end_nanos;
span.startAt = current.startedAt;
span.endAt = ended_at;
span.durationSeconds = duration;
span.attributes = attributes;
span.links = current.links;
span.status = status;
span.outcome = outcome;
span.error = err;
spans = state('spans');
spans{end + 1} = span;
state('spans') = spans;
[body, ~] = praxo.otel.lifecycle_payload('span', span, options.serviceName);
praxo.otel.lifecycle_internal('send', state, 'span', options.endpoint, ...
    body, options.transport);
record_metrics(state, event, span, kind, outcome, err, duration);
end

function [started_at, parent] = resolve_parent(state, active, event, kind, ...
    run_id, action_id)
options = state('options');
started_at = event_time(event);
parent = struct('traceId', '', 'spanId', '');
candidates = {};
switch kind
    case 'modelAttempt'
        candidates = {span_key('modelAction', run_id, action_id, '')};
    case 'toolAttempt'
        candidates = {span_key('toolAction', run_id, action_id, '')};
    case 'policy'
        candidates = {span_key('modelAction', run_id, action_id, ''), ...
            span_key('toolAction', run_id, action_id, ''), ...
            span_key('run', run_id, '', '')};
    case {'modelAction', 'toolAction'}
        candidates = {span_key('run', run_id, '', '')};
    case 'run'
        if isstruct(options.parentContext) && isscalar(options.parentContext)
            parent.traceId = field_text(options.parentContext, 'traceId');
            parent.spanId = field_text(options.parentContext, 'spanId');
            if isempty(parent.traceId) || isempty(parent.spanId)
                parent.traceId = '';
                parent.spanId = '';
            end
        end
        return;
end
for index = 1:numel(candidates)
    if isKey(active, candidates{index})
        current = active(candidates{index});
        if ~isempty(current.traceId) && ~isempty(current.spanId)
            parent.traceId = current.traceId;
            parent.spanId = current.spanId;
            return;
        end
    end
end
end

function links = resolve_links(options, event)
links = {};
try
    if isa(options.links, 'function_handle')
        links = options.links(event);
    elseif iscell(options.links)
        links = options.links;
    end
    links = praxo.otel.lifecycle_internal('normalize_links', links);
catch err
    links = {};
    error('praxo:otel', err.message);
end
end

function record_metrics(state, event, span, kind, outcome, err, duration)
options = state('options');
if ~ischar(options.metricsEndpoint) || isempty(strtrim(options.metricsEndpoint))
    return;
end
if strcmp(kind, 'run')
    label_source = struct('outcome', outcome, 'attempt', false);
    label_source.error = err;
    record_metric(state, options, 'praxo.execution.runs', ...
        'Execution runs with bounded outcome labels', '{run}', 'sum', ...
        label_source, event, span, 1, 0);
    record_metric(state, options, 'praxo.execution.run.duration', ...
        'Execution run duration with bounded outcome labels', 's', ...
        'histogram', label_source, event, span, duration, 1);
elseif any(strcmp(kind, {'modelAttempt', 'toolAttempt'}))
    label_source = struct('outcome', outcome, 'attempt', true);
    label_source.error = [];
    record_metric(state, options, 'praxo.execution.attempts', ...
        'Execution attempts with bounded kind and outcome labels', ...
        '{attempt}', 'sum', label_source, event, span, 1, 0);
end
end

function record_metric(state, options, name, description, unit, metric_kind, ...
    label_source, event, span, value, duration_flag)
is_attempt = isfield(label_source, 'attempt') && label_source.attempt;
if is_attempt
    labels = praxo.otel.lifecycle_internal('metric_attributes', event, 'attempt');
else
    event_with_error = event;
    event_with_error.error = label_source.error;
    labels = praxo.otel.lifecycle_internal('metric_attributes', ...
        event_with_error, 'run');
end
if ~praxo.otel.lifecycle_internal('validate_metric_labels', labels, ...
        ternary(is_attempt, 'attempt', 'run'))
    error('praxo:otel', 'unbounded lifecycle metric labels');
end
attribute_list = {};
order = fieldnames(labels);
for index = 1:numel(order)
    label_value = labels.(order{index});
    if ~isempty(label_value)
        attribute_list{end + 1} = struct('key', order{index}, ...
            'value', label_value);
    end
end
record = struct();
record.name = name;
record.description = description;
record.unit = unit;
record.metricKind = metric_kind;
record.attributes = attribute_list;
record.labels = labels;
record.startTimeUnixNano = span.startTimeUnixNano;
record.timeUnixNano = span.endTimeUnixNano;
record.value = value;
metrics = state('metrics');
metrics{end + 1} = record;
state('metrics') = metrics;
[body, ~] = praxo.otel.lifecycle_payload('metric', record, options.serviceName);
transport = options.transport;
if ~isempty(options.metricsTransport)
    transport = options.metricsTransport;
end
praxo.otel.lifecycle_internal('send', state, 'metric', ...
    options.metricsEndpoint, body, transport);
end

function value = ternary(condition, left, right)
if condition
    value = left;
else
    value = right;
end
end

function key = span_key(kind, run_id, action_id, attempt_id)
if strcmp(kind, 'run')
    action_id = '';
    attempt_id = '';
elseif any(strcmp(kind, {'modelAction', 'toolAction'}))
    attempt_id = '';
end
key = [kind '|' run_id '|' action_id '|' attempt_id];
end

function value = event_time(event)
if isfield(event, 'at') && isnumeric(event.at) && isscalar(event.at) && ...
        isreal(event.at) && isfinite(event.at)
    value = double(event.at);
elseif isfield(event, 'at') && ischar(event.at) && ~isempty(event.at)
    value = str2double(event.at) / 1e9;
    if ~isfinite(value)
        value = praxo.otel.lifecycle_internal('now_seconds');
    end
else
    value = praxo.otel.lifecycle_internal('now_seconds');
end
end

function text = field_text(record, name)
text = '';
if isstruct(record) && isfield(record, name) && ischar(record.(name))
    text = record.(name);
end
end

function text = bounded_message(err)
text = '';
if isstruct(err) && isfield(err, 'message') && ischar(err.message)
    text = err.message;
elseif isobject(err)
    try
        text = err.message;
    catch
        text = '';
    end
end
if numel(text) > 512
    text = text(1:512);
end
end
