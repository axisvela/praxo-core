function result = http_default(label, method, url, headers, body, timeout, max_bytes, stream, on_line)
if nargin < 8
    stream = false;
end
if nargin < 9
    on_line = [];
end
if ~isempty(on_line) && ~isa(on_line, 'function_handle')
    error('praxo:http', '%s: invalid line callback', label);
end
if ~ischar(label) || ~ischar(method) || ~ischar(url) || ~ischar(body)
    error('praxo:http', 'HTTP request arguments must be character vectors');
end
if ~isnumeric(timeout) || ~isscalar(timeout) || ~isreal(timeout) || ...
        ~isfinite(timeout) || timeout <= 0
    error('praxo:http', '%s: timeout must be a positive finite number', label);
end
if ~isnumeric(max_bytes) || ~isscalar(max_bytes) || ~isreal(max_bytes) || ...
        ~isfinite(max_bytes) || max_bytes < 0 || max_bytes ~= floor(max_bytes)
    error('praxo:http', '%s: invalid response size limit', label);
end
headers = normalize_headers(headers);
if exist('OCTAVE_VERSION', 'builtin') ~= 0
    if ~usejava('jvm')
        error('praxo:http', ...
            '%s: Octave default HTTP transport requires a Java runtime; supply a transport function handle', ...
            label);
    end
    result = octave_request(label, method, url, headers, body, timeout, max_bytes, stream, on_line);
else
    result = matlab_request(label, method, url, headers, body, timeout, on_line);
end
end

function headers = normalize_headers(headers)
if ~iscell(headers) || (size(headers, 2) ~= 2 && ~isempty(headers))
    error('praxo:http', 'HTTP headers must be an N-by-2 cell array');
end
has_content_type = false;
for i = 1:size(headers, 1)
    if ~ischar(headers{i, 1}) || ~ischar(headers{i, 2})
        error('praxo:http', 'HTTP headers must be character vectors');
    end
    if strcmpi(headers{i, 1}, 'Content-Type')
        has_content_type = true;
    end
end
if ~has_content_type
    headers(end + 1, :) = {'Content-Type', 'application/json'};
end
end

function result = matlab_request(label, method, url, headers, body, timeout, on_line)
header_fields = cell(0, 2);
for i = 1:size(headers, 1)
    if ~strcmpi(headers{i, 1}, 'Content-Type')
        header_fields(end + 1, :) = headers(i, :);
    end
end
if isempty(header_fields)
    options = weboptions('MediaType', 'application/json', ...
        'ContentType', 'text', 'RequestMethod', lower(method), ...
        'Timeout', timeout);
else
    options = weboptions('MediaType', 'application/json', ...
        'ContentType', 'text', 'RequestMethod', lower(method), ...
        'Timeout', timeout, 'HeaderFields', header_fields);
end
try
    text = webwrite(url, body, options);
catch err
    error('praxo:http', '%s: %s', label, err.message);
end
if ~ischar(text)
    error('praxo:http', '%s: HTTP transport returned a non-text response', label);
end
if ~isempty(on_line)
    lines = strsplit(text, sprintf('\n'));
    for i = 1:numel(lines)
        line = lines{i};
        if ~isempty(line) && line(end) == char(13)
            line = line(1:end-1);
        end
        on_line(line);
    end
end
result = struct('status', 200, 'body', text);
end

function result = octave_request(label, method, url_text, headers, body, timeout, max_bytes, stream, on_line)
timeout_ms = ceil(timeout * 1000);
if timeout_ms < 1
    timeout_ms = 1;
end
if timeout_ms > 2147483647
    timeout_ms = 2147483647;
end
started = tic;
connection = [];
output = [];
input_stream = [];
failure = [];
result = struct('status', 0, 'body', '');
try
    url = javaObject('java.net.URL', url_text);
    connection = url.openConnection();
    connection.setRequestMethod(upper(method));
    connection.setInstanceFollowRedirects(false);
    connection.setUseCaches(false);
    connection.setConnectTimeout(int32(timeout_ms));
    connection.setReadTimeout(int32(timeout_ms));
    for i = 1:size(headers, 1)
        connection.setRequestProperty(headers{i, 1}, headers{i, 2});
    end
    method_upper = upper(method);
    if ~strcmp(method_upper, 'GET') && ~strcmp(method_upper, 'HEAD')
        connection.setDoOutput(true);
        bytes = javaObject('java.lang.String', body).getBytes('UTF-8');
        try
            connection.setFixedLengthStreamingMode(int32(numel(bytes)));
        catch
        end
        output = connection.getOutputStream();
        output.write(bytes);
        output.flush();
        output.close();
        output = [];
    end
    status = double(connection.getResponseCode());
    success = status >= 200 && status < 300;
    if success && max_bytes == 0
        result = struct('status', status, 'body', '');
    else
        limit = max_bytes;
        truncate_errors = false;
        if ~success
            limit = min(limit, 65536);
            if max_bytes == 0
                limit = 65536;
            end
            truncate_errors = true;
        end
        if success
            input_stream = connection.getInputStream();
        else
            input_stream = connection.getErrorStream();
        end
        if isempty(input_stream)
            result = struct('status', status, 'body', '');
        else
            accumulator = javaObject('java.io.ByteArrayOutputStream');
            total = 0;
            pending_bytes = [];
            while true
                remaining = timeout - toc(started);
                if remaining <= 0
                    error('praxo:http', '%s: request timed out', label);
                end
                read_timeout = ceil(remaining * 1000);
                if read_timeout < 1
                    read_timeout = 1;
                end
                if read_timeout > timeout_ms
                    read_timeout = timeout_ms;
                end
                try
                    connection.setReadTimeout(int32(read_timeout));
                catch
                end
                chunk = input_stream.readNBytes(int32(65536));
                count = numel(chunk);
                if count == 0
                    break;
                end
                total = total + count;
                if total > limit
                    if truncate_errors
                        room = limit - (total - count);
                        if room > 0
                            accumulator.write(chunk(1:room));
                        end
                        break;
                    end
                    if stream
                        error('praxo:http', '%s: stream exceeds size limit', label);
                    end
                    error('praxo:http', '%s: response exceeds size limit', label);
                end
                accumulator.write(chunk);
                if success && ~isempty(on_line)
                    pending_bytes = [pending_bytes, mod(double(chunk(:)).', 256)];
                    while true
                        newline = find(pending_bytes == 10, 1);
                        if isempty(newline)
                            break;
                        end
                        line_bytes = pending_bytes(1:newline - 1);
                        pending_bytes = pending_bytes(newline + 1:end);
                        if ~isempty(line_bytes) && line_bytes(end) == 13
                            line_bytes(end) = [];
                        end
                        on_line(char(line_bytes));
                    end
                    if numel(pending_bytes) > 1024 * 1024
                        if stream
                            error('praxo:http', '%s: stream exceeds size limit', label);
                        end
                        error('praxo:http', '%s: response exceeds size limit', label);
                    end
                end
            end
            if success && ~isempty(on_line) && ~isempty(pending_bytes)
                line_bytes = pending_bytes;
                if line_bytes(end) == 13
                    line_bytes(end) = [];
                end
                on_line(char(line_bytes));
            end
            if total == 0
                text = '';
            else
                bytes = accumulator.toByteArray();
                text = char(mod(double(bytes(:)).', 256));
            end
            result = struct('status', status, 'body', text);
        end
    end
catch err
    failure = err;
end
if ~isempty(input_stream)
    try
        input_stream.close();
    catch
    end
end
if ~isempty(output)
    try
        output.close();
    catch
    end
end
if ~isempty(connection)
    try
        connection.disconnect();
    catch
    end
end
if ~isempty(failure)
    if strcmp(failure.identifier, 'praxo:http')
        rethrow(failure);
    end
    error('praxo:http', '%s: %s', label, failure.message);
end
end
