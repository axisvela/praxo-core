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
if usejava('jvm')
    result = java_request(label, method, url, headers, body, timeout, max_bytes, stream, on_line);
else
    error('praxo:http', ...
        '%s: default HTTP transport requires a Java runtime; supply a transport function handle', ...
        label);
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

function result = java_request(label, method, url_text, headers, body, timeout, max_bytes, stream, on_line)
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
            buffer = javaMethod('allocate', 'java.nio.ByteBuffer', int32(65536));
            channel = javaMethod('newChannel', 'java.nio.channels.Channels', input_stream);
            line_stream = javaObject('java.io.ByteArrayOutputStream');
            lines = {};
            total = 0;
            line_bytes = 0;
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
                count = double(channel.read(buffer));
                if count < 0
                    break;
                end
                if count == 0
                    continue;
                end
                take = count;
                stop_after_chunk = false;
                if total + take > limit
                    if truncate_errors
                        take = limit - total;
                        if take < 0
                            take = 0;
                        end
                        stop_after_chunk = true;
                    elseif stream
                        error('praxo:http', '%s: stream exceeds size limit', label);
                    else
                        error('praxo:http', '%s: response exceeds size limit', label);
                    end
                end
                if take > 0
                    buffer.flip();
                    raw = buffer.array();
                    chunk_text = javaObject('java.lang.String', raw, ...
                        int32(0), int32(take), 'ISO-8859-1');
                    buffer.clear();
                    pos = 0;
                    while pos < take
                        newline = double(chunk_text.indexOf(int32(10), int32(pos)));
                        if newline >= 0 && newline < take
                            seg_len = newline - pos;
                        else
                            seg_len = take - pos;
                        end
                        if success && stream && line_bytes + seg_len > 1024 * 1024
                            error('praxo:http', '%s: stream exceeds size limit', label);
                        end
                        if seg_len > 0
                            line_stream.write(raw, int32(pos), int32(seg_len));
                            line_bytes = line_bytes + seg_len;
                        end
                        if newline >= 0 && newline < take
                            [lines, line_stream] = flush_line(label, lines, line_stream, success, on_line);
                            line_bytes = 0;
                            pos = newline + 1;
                        else
                            pos = take;
                        end
                    end
                    total = total + take;
                else
                    buffer.clear();
                end
                if stop_after_chunk || (truncate_errors && total >= limit)
                    break;
                end
            end
            if line_stream.size() > 0
                [lines, line_stream] = flush_line(label, lines, line_stream, success, on_line);
            end
            if isempty(lines)
                text = '';
            else
                text = strjoin(lines, sprintf('\n'));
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

function [lines, line_stream] = flush_line(label, lines, line_stream, success, on_line)
if line_stream.size() == 0
    line = '';
else
    raw = javaObject('java.lang.String', line_stream.toByteArray(), 'UTF-8');
    line = char(raw);
end
line_stream.reset();
if ~isempty(line) && line(end) == char(13)
    line = line(1:end-1);
end
lines{end + 1} = line;
if success && ~isempty(on_line)
    on_line(line);
end
end
