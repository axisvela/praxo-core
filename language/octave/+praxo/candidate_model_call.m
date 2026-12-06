function [response, input_tokens, output_tokens, calls, operation] = candidate_model_call(options, messages, advertised, onDelta, middlewares)
deliver = [];
if isempty(onDelta)
    operation = 'model.generate';
    base = @(request_value) call_boundary('model.generate', options.model, request_value);
else
    operation = 'model.stream';
    if ~isfield(options, 'streamModel') || ~isa(options.streamModel, 'function_handle')
        praxo.candidate_failure('throw', 'MODEL_OPERATION_UNSUPPORTED', 'model', 'model.stream', []);
    end
    deliver = @(delta) deliver_boundary(onDelta, delta);
    base = @(request_value) call_boundary('model.stream', options.streamModel, ...
        request_value, deliver);
end
fn = base;
for i = numel(middlewares):-1:1
    try
        wrapped = middlewares{i}(fn);
    catch err
        praxo.candidate_failure('at', 'middleware.invoke', err);
    end
    if ~isa(wrapped, 'function_handle')
        praxo.candidate_failure('throw', 'MIDDLEWARE_FAILED', 'internal', 'middleware.invoke', []);
    end
    fn = @(request_value) call_boundary('middleware.invoke', wrapped, request_value);
end
request_value = struct('messages', {messages}, 'tools', {advertised});
if ~isempty(onDelta)
    request_value.onDelta = deliver;
end
response = fn(request_value);
if ~isstruct(response) || ~isscalar(response) || ~isfield(response, 'content') || ...
        ~ischar(response.content)
    praxo.candidate_failure('throw', 'MODEL_RESPONSE', 'model', operation, []);
end
input_tokens = option(response, 'inputTokens', 0);
output_tokens = option(response, 'outputTokens', 0);
calls = option(response, 'toolCalls', {});
if ~valid_limit(input_tokens) || ~valid_limit(output_tokens) || ~iscell(calls)
    praxo.candidate_failure('throw', 'MODEL_RESPONSE', 'model', operation, []);
end
end

function value = call_boundary(operation, fn, varargin)
try
    value = fn(varargin{:});
catch err
    praxo.candidate_failure('at', operation, err);
end
end

function deliver_boundary(fn, delta)
try
    fn(delta);
catch err
    praxo.candidate_failure('at', 'stream.deliver', err);
end
end

function value = option(record, name, fallback)
if isfield(record, name)
    value = record.(name);
else
    value = fallback;
end
end

function valid = valid_limit(value)
valid = isnumeric(value) && isreal(value) && isscalar(value) && isfinite(value) && ...
    value >= 0 && value == fix(value);
end
