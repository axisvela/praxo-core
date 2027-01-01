function varargout = lifecycle_internal(action, varargin)
switch action
    case 'now_seconds'
        varargout{1} = (now() - 719529) * 86400;
    case 'seconds_to_nanos'
        varargout{1} = seconds_to_nanos(varargin{1});
    case 'next_span_ids'
        [varargout{1}, varargout{2}] = next_span_ids(varargin{1}, varargin{2});
    case 'attributes'
        if numel(varargin) > 1
            include_corr = varargin{2};
        else
            include_corr = false;
        end
        varargout{1} = lifecycle_attributes(varargin{1}, include_corr);
    case 'append_attribute'
        list = varargin{1};
        list{end + 1} = struct('key', varargin{2}, 'value', varargin{3});
        varargout{1} = list;
    case 'normalize_links'
        varargout{1} = normalize_links(varargin{1});
    case 'status'
        varargout{1} = lifecycle_status(varargin{1}, varargin{2});
    case 'send'
        varargout{1} = send_payload(varargin{1}, varargin{2}, varargin{3}, ...
            varargin{4}, varargin{5});
    case 'bounded_body'
        varargout{1} = bounded_body(varargin{1});
    case 'metric_attributes'
        varargout{1} = metric_attributes(varargin{1}, varargin{2});
    case 'validate_metric_labels'
        varargout{1} = validate_metric_labels(varargin{1}, varargin{2});
    otherwise
        error('praxo:otel', 'unknown lifecycle helper action');
end
end

function stamp = seconds_to_nanos(seconds)
if ischar(seconds)
    stamp = seconds;
    return;
end
if ~isnumeric(seconds) || ~isscalar(seconds) || ~isreal(seconds) || ~isfinite(seconds)
    error('praxo:otel', 'invalid lifecycle timestamp');
end
whole = floor(seconds);
fraction = round((seconds - whole) * 1e9);
if fraction >= 1e9
    whole = whole + 1;
    fraction = fraction - 1e9;
end
stamp = sprintf('%.0f', whole * 1e9 + fraction);
end

function [trace_id, span_id] = next_span_ids(state, existing_trace)
persistent instance
if isempty(instance)
    instance = 0;
end
instance = instance + 1;
sequence = state('sequence') + 1;
state('sequence') = sequence;
key = sprintf('instance-%d-seq-%d-%0.0f-%d', instance, sequence, ...
    (now() - 719529) * 86400000, randi(1000000000));
if ischar(existing_trace) && ~isempty(existing_trace)
    trace_id = existing_trace;
else
    trace_id = [stable_id('ta:', key) stable_id('tb:', key) ...
        stable_id('tc:', key) stable_id('td:', key)];
end
span_id = [stable_id('sa:', key) stable_id('sb:', key)];
if all(trace_id == '0')
    trace_id = ['0' trace_id(2:end - 1) '1'];
end
if all(span_id == '0')
    span_id = ['0' span_id(2:end - 1) '1'];
end
end

function value = stable_id(prefix, key)
text = [prefix key];
hash = uint64(2166136261);
for byte = double(text)
    hash = bitxor(hash, uint64(byte));
    hash = mod(hash * uint64(16777619), uint64(4294967296));
end
value = sprintf('%08x', uint32(hash));
end

function list = lifecycle_attributes(event, include_corr)
kind = field_text(event, 'kind');
list = {struct('key', 'praxo.lifecycle.kind', 'value', kind), ...
    struct('key', 'praxo.lifecycle.mode', 'value', 'lifecycle-v1')};
if ~include_corr
    return;
end
pairs = {'praxo.session.id', 'sessionId'; 'praxo.run.id', 'runId'; ...
    'praxo.root_run.id', 'rootRunId'; 'praxo.parent_run.id', 'parentRunId'; ...
    'praxo.action.id', 'actionId'; 'praxo.attempt.id', 'attemptId'};
for index = 1:size(pairs, 1)
    value = field_text(event, pairs{index, 2});
    if ~isempty(value)
        list{end + 1} = struct('key', pairs{index, 1}, 'value', value);
    end
end
end

function value = field_text(record, name)
value = '';
if isstruct(record) && isfield(record, name) && ischar(record.(name))
    value = record.(name);
end
end

function links = normalize_links(input)
if isempty(input)
    links = {};
    return;
end
if isstruct(input) && isscalar(input)
    input = {input};
end
if ~iscell(input)
    error('praxo:otel', 'lifecycle links must be a cell array');
end
links = {};
for index = 1:numel(input)
    item = input{index};
    if ~isstruct(item) || ~isscalar(item)
        error('praxo:otel', 'lifecycle link must be a struct');
    end
    trace_id = '';
    span_id = '';
    if isfield(item, 'traceparent') && ischar(item.traceparent) && ~isempty(item.traceparent)
        parsed = praxo.correlation.validate_traceparent(item.traceparent);
        trace_id = parsed.traceId;
        span_id = parsed.spanId;
    else
        if isfield(item, 'traceId'), trace_id = item.traceId; end
        if isfield(item, 'spanId'), span_id = item.spanId; end
        parsed = praxo.correlation.validate_traceparent( ...
            ['00-' trace_id '-' span_id '-01']);
    end
    link = struct('traceId', trace_id, 'spanId', span_id);
    if isfield(item, 'tracestate') && ischar(item.tracestate) && ...
            ~isempty(item.tracestate)
        members = praxo.correlation.validate_tracestate(item.tracestate);
        parts = cell(1, numel(members));
        for offset = 1:numel(members)
            parts{offset} = [members{offset}.key '=' members{offset}.value];
        end
        link.tracestate = strjoin(parts, ',');
    end
    links{end + 1} = link;
end
end

function status = lifecycle_status(outcome, err)
code = 0;
message = '';
if strcmp(outcome, 'completed')
    code = 1;
elseif any(strcmp(outcome, {'failed', 'timeout'}))
    code = 2;
    message = bounded_error_code(err, outcome);
elseif strcmp(outcome, 'cancelled')
    code = 2;
    message = 'AGENT_CANCELLED';
end
status = struct('code', code, 'message', message);
end

function code = bounded_error_code(err, outcome)
code = '';
if isstruct(err) && isfield(err, 'code') && ischar(err.code)
    code = err.code;
end
if isempty(code)
    if strcmp(outcome, 'timeout')
        code = 'AGENT_DEADLINE_EXCEEDED';
    else
        code = 'EXECUTION_FAILED';
    end
end
end

function labels = metric_attributes(event, metric_kind)
if strcmp(metric_kind, 'attempt')
    labels = struct('kind', field_text(event, 'kind'), ...
        'outcome', field_text(event, 'outcome'));
else
    labels = struct('outcome', field_text(event, 'outcome'));
    err = [];
    if isstruct(event) && isfield(event, 'error')
        err = event.error;
    end
    if isstruct(err) && isfield(err, 'code')
        labels.code = field_text(err, 'code');
        labels.category = field_text(err, 'category');
        labels.operation = field_text(err, 'operation');
    end
end
end

function valid = validate_metric_labels(labels, metric_kind)
valid = isstruct(labels) && isscalar(labels);
if ~valid
    return;
end
if strcmp(metric_kind, 'attempt')
    allowed = {'kind', 'outcome'};
else
    allowed = {'outcome', 'code', 'category', 'operation'};
end
names = fieldnames(labels);
for index = 1:numel(names)
    if ~any(strcmp(names{index}, allowed))
        valid = false;
        return;
    end
    value = labels.(names{index});
    if ~ischar(value) || isempty(value)
        valid = false;
        return;
    end
end
end

function success = send_payload(state, kind, url, body, transport)
success = false;
try
    if isempty(transport)
        response = default_transport('POST', url, ...
            struct('content_type', 'application/json'), body);
    else
        response = transport('POST', url, ...
            struct('content_type', 'application/json'), body);
    end
    if ~isstruct(response) || ~isscalar(response) || ~isfield(response, 'status')
        error('praxo:otel', 'OTEL_HTTP: otel: transport returned an invalid response');
    end
    status = response.status;
    if ischar(status)
        status = str2double(status);
    end
    if ~isnumeric(status) || ~isscalar(status) || ~isfinite(status)
        error('praxo:otel', 'OTEL_HTTP: otel: transport returned an invalid response');
    end
    if status >= 200 && status < 300
        success = true;
        return;
    end
    text = '';
    if isfield(response, 'body')
        text = bounded_body(response.body);
    end
    error('praxo:otel', 'OTEL_HTTP: otel: HTTP %d: %s', status, text);
catch err
    state('lastError') = bounded_body(err.message);
    pending = state('pending');
    pending{end + 1} = struct('kind', kind, 'url', url, 'body', body, ...
        'transport', transport);
    state('pending') = pending;
end
end

function response = default_transport(method, url, headers, body)
header_cell = cell(0, 2);
content_type = 'application/json';
if isstruct(headers) && isfield(headers, 'content_type')
    content_type = headers.content_type;
end
header_cell(end + 1, :) = {'Content-Type', content_type};
try
    response = praxo.transport.http_default('otel', method, url, ...
        header_cell, body, 5, 0, false);
catch err
    response = struct('status', 0, 'body', err.message);
end
end

function text = bounded_body(body)
text = '';
if ischar(body)
    text = body;
elseif isstruct(body) && isfield(body, 'message') && ischar(body.message)
    text = body.message;
elseif isobject(body)
    try
        text = body.message;
    catch
        text = '';
    end
end
if ~ischar(text)
    text = '';
end
if numel(text) > 512
    text = text(1:512);
end
end
