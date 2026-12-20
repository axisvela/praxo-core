function response = openai_compatible(request, options)
if ~isstruct(request) || ~isscalar(request)
    provider_error('PROVIDER_HTTP', 'request must be a struct');
end
if ~isstruct(options) || ~isscalar(options)
    provider_error('PROVIDER_HTTP', 'options must be a struct');
end
base_url = option(options, 'baseUrl', '');
if isempty(base_url)
    provider_error('PROVIDER_HTTP', 'provider base URL is required');
end
base_url = regexprep(base_url, '/+$', '');
model = option(options, 'model', '');
api_key = option(options, 'apiKey', '');
timeout = option(options, 'timeout', 120);
transport = option(options, 'transport', []);
stream_transport = option(options, 'stream_transport', []);
on_delta = option(request, 'onDelta', []);
messages = option(request, 'messages', {});
tools = option(request, 'tools', {});
tool_choice = option(request, 'toolChoice', '');
if isempty(tool_choice)
    tool_choice = option(options, 'toolChoice', '');
end
if ~isempty(on_delta)
    payload = request_payload(model, messages, tools, tool_choice, true);
    incremental = isempty(stream_transport) && isempty(transport);
    if ~isempty(stream_transport)
        text = stream_transport('/chat/completions', payload);
    elseif ~isempty(transport)
        result = transport('/chat/completions', payload);
        if isstruct(result) && isscalar(result) && isfield(result, 'status') && isfield(result, 'body')
            if result.status < 200 || result.status >= 300
                provider_error('PROVIDER_HTTP', sprintf('provider returned HTTP %d', result.status));
            end
            text = result.body;
        else
            text = result;
        end
    else
        text = default_stream_transport(base_url, api_key, timeout, '/chat/completions', payload, ...
            @(line) emit_stream_delta(line, on_delta));
    end
    if ~ischar(text)
        provider_error('PROVIDER_HTTP', 'stream transport must return text');
    end
    if incremental
        response = parse_sse_response(text, @(delta) []);
    else
        response = parse_sse_response(text, on_delta);
    end
    return;
end
payload = request_payload(model, messages, tools, tool_choice);
if isempty(transport)
    result = default_transport(base_url, api_key, timeout, '/chat/completions', payload);
else
    result = transport('/chat/completions', payload);
end
if ~isstruct(result) || ~isscalar(result) || ~isfield(result, 'status') || ~isfield(result, 'body')
    provider_error('PROVIDER_HTTP', 'provider transport returned an invalid result');
end
if result.status < 200 || result.status >= 300
    text = '';
    if ischar(result.body)
        text = result.body;
    else
        try
            text = praxo.encode_json(result.body);
        catch
        end
    end
    if numel(text) > 4096
        text = text(1:4096);
    end
    provider_error('PROVIDER_HTTP', sprintf('provider returned HTTP %d: %s', result.status, text));
end
response = parse_response(result.body);
end

function node = request_payload(model, messages, tools, tool_choice, stream)
pairs = {'model', praxo.json_make_string(model)};
encoded_messages = cell(1, numel(messages));
for i = 1:numel(messages)
    encoded_messages{i} = message_payload(messages{i});
end
pairs(end + 1, :) = {'messages', praxo.json_make_array(encoded_messages)};
if ~isempty(tools)
    encoded_tools = cell(1, numel(tools));
    for i = 1:numel(tools)
        item = tools{i};
        description = '';
        if isfield(item, 'description')
            description = item.description;
        end
        parameters = praxo.json_make_object({'type', praxo.json_make_string('object')});
        if isfield(item, 'parameters') && isstruct(item.parameters) && isfield(item.parameters, 'kind')
            parameters = item.parameters;
        end
        function_pairs = { ...
            'name', praxo.json_make_string(item.name); ...
            'description', praxo.json_make_string(description); ...
            'parameters', parameters};
        encoded_tools{i} = praxo.json_make_object({ ...
            'type', praxo.json_make_string('function'); ...
            'function', praxo.json_make_object(function_pairs)});
    end
    pairs(end + 1, :) = {'tools', praxo.json_make_array(encoded_tools)};
end
if ~isempty(tool_choice)
    pairs(end + 1, :) = {'tool_choice', praxo.json_make_string(tool_choice)};
end
if nargin >= 5 && stream
    pairs(end + 1, :) = {'stream', praxo.json_make_bool(true)};
end
node = praxo.json_make_object(pairs);
end

function node = message_payload(message)
role = '';
content = '';
blocks = {};
calls = {};
tool_id = '';
if isfield(message, 'role')
    role = message.role;
end
if isfield(message, 'content')
    content = message.content;
end
if isfield(message, 'contentBlocks')
    blocks = message.contentBlocks;
end
if isfield(message, 'toolCalls')
    calls = message.toolCalls;
end
if isfield(message, 'toolId')
    tool_id = message.toolId;
end
if isempty(content) && ~isempty(blocks)
    parts = {};
    for i = 1:numel(blocks)
        block = blocks{i};
        if isstruct(block) && isfield(block, 'type') && strcmp(block.type, 'text') && ...
                isfield(block, 'text') && ischar(block.text)
            parts{end + 1} = block.text;
        end
    end
    content = strjoin(parts, '');
end
pairs = {'role', praxo.json_make_string(role); ...
    'content', praxo.json_make_string(content)};
if strcmp(role, 'assistant') && ~isempty(calls)
    encoded_calls = cell(1, numel(calls));
    for i = 1:numel(calls)
        call = calls{i};
        arguments = praxo.json_make_object({});
        if isfield(call, 'arguments')
            arguments = call.arguments;
        end
        function_pairs = { ...
            'name', praxo.json_make_string(call.name); ...
            'arguments', praxo.json_make_string(praxo.encode_json(arguments))};
        encoded_calls{i} = praxo.json_make_object({ ...
            'id', praxo.json_make_string(call.id); ...
            'type', praxo.json_make_string('function'); ...
            'function', praxo.json_make_object(function_pairs)});
    end
    pairs(end + 1, :) = {'tool_calls', praxo.json_make_array(encoded_calls)};
end
if strcmp(role, 'tool') && ~isempty(tool_id)
    pairs(end + 1, :) = {'tool_call_id', praxo.json_make_string(tool_id)};
end
node = praxo.json_make_object(pairs);
end

function response = parse_response(data)
if ~isstruct(data) || ~isscalar(data) || ~isfield(data, 'kind') || ~strcmp(data.kind, 'object')
    provider_error('PROVIDER_JSON', 'provider returned invalid JSON');
end
[provider_error_node, has_error] = praxo.json_field(data, 'error');
if has_error && strcmp(provider_error_node.kind, 'object')
    [message_node, has_message] = praxo.json_field(provider_error_node, 'message');
    text = '';
    if has_message && strcmp(message_node.kind, 'string')
        text = message_node.value;
    end
    provider_error('PROVIDER_HTTP', text);
end
[choices, has_choices] = praxo.json_field(data, 'choices');
if ~has_choices || ~strcmp(choices.kind, 'array') || isempty(choices.value)
    provider_error('PROVIDER_JSON', 'provider returned no choices');
end
choice = choices.value{1};
[message, has_message] = praxo.json_field(choice, 'message');
if ~has_message || ~strcmp(message.kind, 'object')
    provider_error('PROVIDER_JSON', 'provider returned an invalid message');
end
[content_node, has_content] = praxo.json_field(message, 'content');
content = '';
if has_content && strcmp(content_node.kind, 'string')
    content = content_node.value;
end
calls = {};
[calls_node, has_calls] = praxo.json_field(message, 'tool_calls');
if has_calls && strcmp(calls_node.kind, 'array')
    for i = 1:numel(calls_node.value)
        call = calls_node.value{i};
        [id_node, has_id] = praxo.json_field(call, 'id');
        identifier = '';
        if has_id && strcmp(id_node.kind, 'string')
            identifier = id_node.value;
        end
        [function_node, has_function] = praxo.json_field(call, 'function');
        name = '';
        arguments = praxo.json_make_object({});
        if has_function && strcmp(function_node.kind, 'object')
            [name_node, has_name] = praxo.json_field(function_node, 'name');
            if has_name && strcmp(name_node.kind, 'string')
                name = name_node.value;
            end
            [arguments_node, has_arguments] = praxo.json_field(function_node, 'arguments');
            if has_arguments && strcmp(arguments_node.kind, 'string') && ~isempty(arguments_node.value)
                try
                    arguments = praxo.parse_json(arguments_node.value);
                catch
                    provider_error('PROVIDER_JSON', 'invalid tool call arguments');
                end
            elseif has_arguments && strcmp(arguments_node.kind, 'object')
                arguments = arguments_node;
            end
            if ~strcmp(arguments.kind, 'object')
                provider_error('PROVIDER_JSON', 'tool call arguments must be an object');
            end
        end
        calls{end + 1} = struct('id', identifier, 'name', name, 'arguments', arguments);
    end
end
[usage, has_usage] = praxo.json_field(data, 'usage');
input_tokens = 0;
output_tokens = 0;
if has_usage && strcmp(usage.kind, 'object')
    [input_node, has_input] = praxo.json_field(usage, 'prompt_tokens');
    if has_input && strcmp(input_node.kind, 'number')
        input_tokens = input_node.value;
    end
    [output_node, has_output] = praxo.json_field(usage, 'completion_tokens');
    if has_output && strcmp(output_node.kind, 'number')
        output_tokens = output_node.value;
    end
end
[finish_node, has_finish] = praxo.json_field(choice, 'finish_reason');
finish_reason = '';
if has_finish && strcmp(finish_node.kind, 'string')
    finish_reason = finish_node.value;
end
response = struct('content', content, 'toolCalls', {calls}, ...
    'inputTokens', input_tokens, 'outputTokens', output_tokens, ...
    'finishReason', finish_reason);
end

function response = parse_sse_response(text, on_delta)
content = '';
input_tokens = 0;
output_tokens = 0;
finish_reason = '';
done = false;
call_indexes = [];
call_ids = {};
call_names = {};
call_arguments = {};
lines = regexp(text, '\r?\n', 'split');
for i = 1:numel(lines)
    line = strtrim(lines{i});
    if isempty(line) || numel(line) < 5 || ~strcmp(line(1:5), 'data:')
        continue;
    end
    chunk = strtrim(line(6:end));
    if isempty(chunk)
        continue;
    end
    if strcmp(chunk, '[DONE]')
        done = true;
        break;
    end
    try
        event = praxo.parse_json(chunk);
    catch
        provider_error('MODEL_STREAM', 'invalid SSE packet');
    end
    [usage, has_usage] = praxo.json_field(event, 'usage');
    if has_usage && strcmp(usage.kind, 'object')
        [node, found] = praxo.json_field(usage, 'prompt_tokens');
        if found && strcmp(node.kind, 'number')
            input_tokens = node.value;
        end
        [node, found] = praxo.json_field(usage, 'completion_tokens');
        if found && strcmp(node.kind, 'number')
            output_tokens = node.value;
        end
    end
    [choices, has_choices] = praxo.json_field(event, 'choices');
    if ~has_choices || ~strcmp(choices.kind, 'array')
        continue;
    end
    for c = 1:numel(choices.value)
        choice = choices.value{c};
        [delta, has_delta] = praxo.json_field(choice, 'delta');
        if has_delta && strcmp(delta.kind, 'object')
            [piece_node, has_piece] = praxo.json_field(delta, 'content');
            if has_piece && strcmp(piece_node.kind, 'string') && ~isempty(piece_node.value)
                content = [content piece_node.value];
                on_delta(piece_node.value);
            end
            [tool_calls, has_tool_calls] = praxo.json_field(delta, 'tool_calls');
            if has_tool_calls && strcmp(tool_calls.kind, 'array')
                for t = 1:numel(tool_calls.value)
                    item = tool_calls.value{t};
                    index = numel(call_indexes);
                    [index_node, has_index] = praxo.json_field(item, 'index');
                    if has_index && strcmp(index_node.kind, 'number')
                        index = index_node.value;
                    end
                    slot = find(call_indexes == index, 1);
                    if isempty(slot)
                        call_indexes(end + 1) = index;
                        call_ids{end + 1} = '';
                        call_names{end + 1} = '';
                        call_arguments{end + 1} = '';
                        slot = numel(call_indexes);
                    end
                    [id_node, has_id] = praxo.json_field(item, 'id');
                    if has_id && strcmp(id_node.kind, 'string')
                        call_ids{slot} = [call_ids{slot} id_node.value];
                    end
                    [function_node, has_function] = praxo.json_field(item, 'function');
                    if has_function && strcmp(function_node.kind, 'object')
                        [name_node, has_name] = praxo.json_field(function_node, 'name');
                        if has_name && strcmp(name_node.kind, 'string')
                            call_names{slot} = [call_names{slot} name_node.value];
                        end
                        [args_node, has_args] = praxo.json_field(function_node, 'arguments');
                        if has_args && strcmp(args_node.kind, 'string')
                            call_arguments{slot} = [call_arguments{slot} args_node.value];
                        end
                    end
                end
            end
        end
        [finish_node, has_finish] = praxo.json_field(choice, 'finish_reason');
        if has_finish && strcmp(finish_node.kind, 'string')
            finish_reason = finish_node.value;
            done = true;
        end
    end
end
if ~done
    provider_error('MODEL_STREAM', 'stream ended before completion');
end
[~, order] = sort(call_indexes);
calls = {};
for k = 1:numel(order)
    slot = order(k);
    if isempty(call_names{slot})
        continue;
    end
    if isempty(call_arguments{slot})
        arguments = praxo.json_make_object({});
    else
        try
            arguments = praxo.parse_json(call_arguments{slot});
        catch
            provider_error('PROVIDER_JSON', 'invalid tool call arguments');
        end
        if ~strcmp(arguments.kind, 'object')
            provider_error('PROVIDER_JSON', 'tool call arguments must be an object');
        end
    end
    calls{end + 1} = struct('id', call_ids{slot}, 'name', call_names{slot}, ...
        'arguments', arguments);
end
response = struct('content', content, 'toolCalls', {calls}, ...
    'inputTokens', input_tokens, 'outputTokens', output_tokens, ...
    'finishReason', finish_reason);
end

function emit_stream_delta(line, on_delta)
if isempty(on_delta)
    return;
end
line = strtrim(line);
if numel(line) < 5 || ~strcmp(line(1:5), 'data:')
    return;
end
chunk = strtrim(line(6:end));
if isempty(chunk) || strcmp(chunk, '[DONE]')
    return;
end
try
    event = praxo.parse_json(chunk);
catch
    return;
end
[choices, has_choices] = praxo.json_field(event, 'choices');
if ~has_choices || ~strcmp(choices.kind, 'array')
    return;
end
for c = 1:numel(choices.value)
    choice = choices.value{c};
    [delta, has_delta] = praxo.json_field(choice, 'delta');
    if ~has_delta || ~strcmp(delta.kind, 'object')
        continue;
    end
    [piece_node, has_piece] = praxo.json_field(delta, 'content');
    if has_piece && strcmp(piece_node.kind, 'string') && ~isempty(piece_node.value)
        on_delta(piece_node.value);
    end
end
end

function text = default_stream_transport(base_url, api_key, timeout, path, payload, on_line)
raw = praxo.encode_json(payload);
headers = provider_headers(api_key);
try
    result = praxo.transport.http_default('openai-compatible', 'POST', ...
        [base_url path], headers, raw, timeout, 64 * 1024 * 1024, true, on_line);
catch err
    provider_error('PROVIDER_HTTP', err.message);
end
if result.status < 200 || result.status >= 300
    detail = result.body;
    if ~ischar(detail), detail = ''; end
    if numel(detail) > 4096, detail = detail(1:4096); end
    provider_error('PROVIDER_HTTP', ...
        sprintf('provider returned HTTP %d: %s', result.status, detail));
end
text = result.body;
end

function result = default_transport(base_url, api_key, timeout, path, payload)
raw = praxo.encode_json(payload);
headers = provider_headers(api_key);
try
    result = praxo.transport.http_default('openai-compatible', 'POST', ...
        [base_url path], headers, raw, timeout, 16 * 1024 * 1024, false);
catch err
    provider_error('PROVIDER_HTTP', err.message);
end
if result.status >= 200 && result.status < 300
    try
        result.body = praxo.parse_json(result.body);
    catch
        provider_error('PROVIDER_JSON', 'provider returned invalid JSON');
    end
end
end

function headers = provider_headers(api_key)
headers = cell(0, 2);
headers(end + 1, :) = {'Content-Type', 'application/json'};
if ~isempty(api_key)
    headers(end + 1, :) = {'Authorization', ['Bearer ' api_key]};
end
end

function value = option(record, name, fallback)
if isstruct(record) && isfield(record, name)
    value = record.(name);
else
    value = fallback;
end
end

function provider_error(code, message)
error('praxo:provider', '%s: %s', code, message);
end
