function test_http_default()
if exist('OCTAVE_VERSION', 'builtin') ~= 0 && ~usejava('jvm')
    disp('test_http_default skipped: Octave Java runtime unavailable');
    return;
end
script = fullfile(fileparts(mfilename('fullpath')), 'fixtures', 'http_fixture.py');
logfile = [tempname() '.log'];
clear_log(logfile);
fixture = start_fixture(script, logfile);
cleanup = onCleanup(@() stop_fixture(fixture, logfile));
base = sprintf('http://127.0.0.1:%d', fixture.port);
request = struct('messages', {{struct('role', 'user', 'content', 'hi')}}, 'tools', {{}});

options = struct('baseUrl', [base '/openai/v1'], 'model', 'test-model', ...
    'apiKey', 'sk-test');
response = praxo.openai_compatible(request, options);
assert(strcmp(response.content, 'openai-default'));
entry = find_entry(logfile, '/openai/v1/chat/completions');
assert_entry(entry, 'Bearer sk-test');
payload = praxo.parse_json(text_field(entry, 'body'));
assert(strcmp(text_field(payload, 'model'), 'test-model'));

clear_log(logfile);
request = struct('messages', {{struct('role', 'user', 'content', 'hi')}}, 'tools', {{}});
options = struct('baseUrl', [base '/anthropic'], 'model', 'claude-test', ...
    'apiKey', 'ak-test');
response = praxo.anthropic_compatible(request, options);
assert(strcmp(response.content, 'anthropic-default'));
entry = find_entry(logfile, '/anthropic/v1/messages');
assert_entry(entry, 'application/json');
assert(strcmp(header_field(entry, 'x-api-key'), 'ak-test'));
assert(strcmp(header_field(entry, 'anthropic-version'), '2023-06-01'));

clear_log(logfile);
request = struct('messages', {{struct('role', 'user', 'content', 'hi')}}, 'tools', {{}});
options = struct('baseUrl', [base '/gemini'], 'model', 'gemini-test', ...
    'apiKey', 'gk-test');
response = praxo.gemini_compatible(request, options);
assert(strcmp(response.content, 'gemini-default'));
entry = find_entry(logfile, '/gemini/v1beta/models/gemini-test:generateContent');
assert_entry(entry, 'application/json');
assert(strcmp(header_field(entry, 'x-goog-api-key'), 'gk-test'));

clear_log(logfile);
deltas = new_deltas();
request = struct('messages', {{struct('role', 'user', 'content', 'hi')}}, ...
    'tools', {{}}, 'onDelta', @(delta) collect_delta(deltas, delta));
options = struct('baseUrl', [base '/openai/v1'], 'model', 'test-model', ...
    'apiKey', 'sk-test');
response = praxo.openai_compatible(request, options);
assert(strcmp(response.content, 'openai-stream'));
assert(isequal(deltas('items'), {'openai-', 'stream'}));
entry = find_entry(logfile, '/openai/v1/chat/completions');
payload = praxo.parse_json(text_field(entry, 'body'));
[stream_node, found] = praxo.json_field(payload, 'stream');
assert(found && strcmp(stream_node.kind, 'boolean') && stream_node.value);

clear_log(logfile);
deltas = new_deltas();
request = struct('messages', {{struct('role', 'user', 'content', 'hi')}}, ...
    'tools', {{}}, 'onDelta', @(delta) collect_delta(deltas, delta));
options = struct('baseUrl', [base '/anthropic'], 'model', 'claude-test', ...
    'apiKey', 'ak-test');
response = praxo.anthropic_compatible(request, options);
assert(strcmp(response.content, 'anthropic-stream'));
assert(isequal(deltas('items'), {'anthropic-stream'}));
entry = find_entry(logfile, '/anthropic/v1/messages');
assert_entry(entry, 'application/json');

clear_log(logfile);
deltas = new_deltas();
request = struct('messages', {{struct('role', 'user', 'content', 'hi')}}, ...
    'tools', {{}}, 'onDelta', @(delta) collect_delta(deltas, delta));
options = struct('baseUrl', [base '/gemini'], 'model', 'gemini-test', ...
    'apiKey', 'gk-test');
response = praxo.gemini_compatible(request, options);
assert(strcmp(response.content, 'gemini-stream'));
assert(isequal(deltas('items'), {'gemini-stream'}));
entry = find_entry(logfile, ...
    '/gemini/v1beta/models/gemini-test:streamGenerateContent?alt=sse');
assert_entry(entry, 'application/json');

clear_log(logfile);
clock = @() struct('epochNanos', '1794294000000000000', ...
    'createdAt', '2026-11-10T07:00:00.000000000Z');
data = praxo.json_make_object({'name', praxo.json_make_string('echo')});
event = praxo.event('tool.call', 's1', 'run-123', data);
sink = praxo.harmovela_sink([base '/harmovela'], 'praxo-core', '0.2', [], clock);
sink = praxo.harmovela_emit(sink, event);
entry = find_entry(logfile, '/harmovela/events');
assert_entry(entry, 'application/json');
envelope = praxo.parse_json(text_field(entry, 'body'));
assert(strcmp(text_field(envelope, 'type'), 'tool.call'));

clear_log(logfile);
sink = praxo.otel_sink([base '/otel'], 'checkout', {'name'}, [], clock);
sink = praxo.otel_emit(sink, event);
entry = find_entry(logfile, '/otel');
assert_entry(entry, 'application/json');
span_payload = praxo.parse_json(text_field(entry, 'body'));
resource_spans = praxo.json_field(span_payload, 'resourceSpans');
assert(strcmp(resource_spans.kind, 'array') && numel(resource_spans.value) == 1);

for kind = {'openai', 'anthropic', 'gemini'}
    clear_log(logfile);
    if strcmp(kind{1}, 'openai')
        options = struct('baseUrl', [base '/redirect-openai'], ...
            'model', 'test-model', 'apiKey', 'sk-test');
        call = @() praxo.openai_compatible( ...
            struct('messages', {{struct('role', 'user', 'content', 'hi')}}, 'tools', {{}}), ...
            options);
    elseif strcmp(kind{1}, 'anthropic')
        options = struct('baseUrl', [base '/redirect-anthropic'], ...
            'model', 'claude-test', 'apiKey', 'ak-test');
        call = @() praxo.anthropic_compatible( ...
            struct('messages', {{struct('role', 'user', 'content', 'hi')}}, 'tools', {{}}), ...
            options);
    else
        options = struct('baseUrl', [base '/redirect-gemini'], ...
            'model', 'gemini-test', 'apiKey', 'gk-test');
        call = @() praxo.gemini_compatible( ...
            struct('messages', {{struct('role', 'user', 'content', 'hi')}}, 'tools', {{}}), ...
            options);
    end
    expect_provider_error(call, '302');
    assert(~has_path(logfile, '/target'));
end

clear_log(logfile);
sink = praxo.harmovela_sink([base '/redirect-harmovela'], 'praxo-core', '0.2', [], clock);
expect_error_code(@() praxo.harmovela_emit(sink, event), 'praxo:harmovela', '302');
assert(~has_path(logfile, '/target'));
clear_log(logfile);
sink = praxo.otel_sink([base '/redirect-otel'], 'checkout', {'name'}, [], clock);
expect_error_code(@() praxo.otel_emit(sink, event), 'praxo:otel', '302');
assert(~has_path(logfile, '/target'));

clear_log(logfile);
request = struct('messages', {{struct('role', 'user', 'content', 'hi')}}, 'tools', {{}});
options = struct('baseUrl', [base '/stall-openai/v1'], 'model', 'test-model', ...
    'apiKey', 'sk-test', 'timeout', 0.3);
expect_provider_error(@() praxo.openai_compatible(request, options), 'timed out');

request = struct('messages', {{struct('role', 'user', 'content', 'hi')}}, 'tools', {{}});
options = struct('baseUrl', [base '/oversize-normal'], 'model', 'test-model', ...
    'apiKey', 'sk-test');
expect_provider_error(@() praxo.openai_compatible(request, options), ...
    'response exceeds size limit');

request = struct('messages', {{struct('role', 'user', 'content', 'hi')}}, ...
    'tools', {{}}, 'onDelta', @(delta) []);
options = struct('baseUrl', [base '/oversize-stream'], 'model', 'test-model', ...
    'apiKey', 'sk-test');
expect_provider_error(@() praxo.openai_compatible(request, options), ...
    'stream exceeds size limit');

clear_log(logfile);
request = struct('messages', {{struct('role', 'user', 'content', 'hi')}}, 'tools', {{}});
options = struct('baseUrl', [base '/error-oversize'], 'model', 'test-model', ...
    'apiKey', 'sk-test');
expect_provider_error(@() praxo.openai_compatible(request, options), 'HTTP 500');
clear_log(logfile);
sink = praxo.harmovela_sink([base '/error-oversize'], 'praxo-core', '0.2', [], clock);
try
    praxo.harmovela_emit(sink, event);
    error('test:http', 'Expected sink HTTP error');
catch err
    assert(strcmp(err.identifier, 'praxo:harmovela'));
    assert(~isempty(strfind(err.message, '500')));
    assert(numel(err.message) < 1024);
end
clear_log(logfile);
sink = praxo.otel_sink([base '/error-oversize'], 'checkout', {'name'}, [], clock);
try
    praxo.otel_emit(sink, event);
    error('test:http', 'Expected sink HTTP error');
catch err
    assert(strcmp(err.identifier, 'praxo:otel'));
    assert(~isempty(strfind(err.message, '500')));
    assert(~isempty(strfind(err.message, 'OTEL_HTTP')));
    assert(numel(err.message) < 1024);
end
disp('test_http_default passed');
clear cleanup;
end

function fixture = start_fixture(script, logfile)
python = getenv('PRAXO_PYTHON');
if isempty(python)
    python = 'python3';
    if ispc
        python = 'python';
    end
end
command = javaArray('java.lang.String', 3);
command(1) = javaObject('java.lang.String', python);
command(2) = javaObject('java.lang.String', script);
command(3) = javaObject('java.lang.String', logfile);
builder = javaObject('java.lang.ProcessBuilder', command);
builder.redirectErrorStream(true);
process = builder.start();
reader = javaObject('java.io.BufferedReader', javaObject('java.io.InputStreamReader', ...
    process.getInputStream(), 'UTF-8'));
line = char(reader.readLine());
port = str2double(strtrim(line));
if ~isfinite(port) || port <= 0
    try
        process.destroyForcibly();
    catch
    end
    error('test:http', 'fixture failed to start: %s', line);
end
fixture = struct('process', process, 'reader', reader, 'port', port);
end

function stop_fixture(fixture, logfile)
try
    fixture.reader.close();
catch
end
try
    fixture.process.destroyForcibly();
    unit = javaMethod('valueOf', 'java.util.concurrent.TimeUnit', 'MILLISECONDS');
    fixture.process.waitFor(int64(1000), unit);
catch
end
if exist(logfile, 'file') == 2
    try
        delete(logfile);
    catch
    end
end
end

function clear_log(logfile)
if exist(logfile, 'file') == 2
    delete(logfile);
end
fid = fopen(logfile, 'w');
if fid < 0
    error('test:http', 'cannot create fixture log');
end
fclose(fid);
end

function entries = read_log(logfile)
entries = {};
if exist(logfile, 'file') ~= 2
    return;
end
text = fileread(logfile);
lines = strsplit(text, char(10));
for i = 1:numel(lines)
    line = strtrim(lines{i});
    if isempty(line)
        continue;
    end
    entries{end + 1} = praxo.parse_json(line);
end
end

function entry = find_entry(logfile, path)
entries = read_log(logfile);
for i = 1:numel(entries)
    [value, found] = praxo.json_field(entries{i}, 'path');
    if found && strcmp(value.value, path)
        entry = entries{i};
        return;
    end
end
error('test:http', 'log entry not found: %s', path);
end

function found = has_path(logfile, prefix)
found = false;
entries = read_log(logfile);
for i = 1:numel(entries)
    [value, present] = praxo.json_field(entries{i}, 'path');
    if present && strncmp(value.value, prefix, numel(prefix))
        found = true;
        return;
    end
end
end

function assert_entry(entry, expected)
assert(strcmp(text_field(entry, 'method'), 'POST'));
content_type = header_field(entry, 'content-type');
assert(~isempty(strfind(content_type, 'application/json')));
body = text_field(entry, 'body');
assert(~isempty(body) && body(1) == '{');
if ~isempty(strfind(expected, 'Bearer '))
    assert(strcmp(header_field(entry, 'authorization'), expected));
end
end

function text = header_field(entry, name)
headers = field_node(entry, 'headers');
value = field_node(headers, name);
assert(strcmp(value.kind, 'string'));
text = value.value;
end

function text = text_field(node, name)
value = field_node(node, name);
assert(strcmp(value.kind, 'string'));
text = value.value;
end

function value = field_node(node, name)
[value, found] = praxo.json_field(node, name);
assert(found);
end

function deltas = new_deltas()
deltas = containers.Map();
deltas('items') = {};
end

function collect_delta(deltas, delta)
items = deltas('items');
items{end + 1} = delta;
deltas('items') = items;
end

function expect_provider_error(call, needle)
try
    call();
    error('test:http', 'Expected provider error');
catch err
    assert(strcmp(err.identifier, 'praxo:provider'));
    assert(strncmp(err.message, 'PROVIDER_HTTP', 13));
    assert(~isempty(strfind(err.message, needle)));
end
end

function expect_error_code(call, identifier, needle)
try
    call();
    error('test:http', 'Expected error');
catch err
    assert(strcmp(err.identifier, identifier));
    assert(~isempty(strfind(err.message, needle)));
end
end
