using Sockets

mutable struct Spec04McpTransport
    kind::Symbol
    io::Any
    proc::Any
    port::Int
    session_id::String
    next_id::Int
    closed::Bool
    close_calls::Int
    log_path::String
end

function spec04_python_executable()
    configured = get(ENV, "PYTHON", "")
    !isempty(configured) && isfile(configured) && return configured
    if Sys.iswindows()
        candidate = raw"C:\Python314\python.exe"
        isfile(candidate) && return candidate
    end
    "python3"
end

function spec04_mcp_fixture_root()
    joinpath(spec04_spec_root(), "portable-config", "fixtures")
end

function spec04_start_mcp_transport(kind::Symbol, log_path::String)
    root = spec04_mcp_fixture_root()
    python = spec04_python_executable()
    env = ["PRAXO_FAKE_MCP_LOG" => log_path]
    if kind == :stdio
        script = joinpath(root, "fake_mcp_server.py")
        cmd = setenv(`$python $script --mode contract`, env)
        process = open(pipeline(cmd, stderr=devnull), "r+")
        return Spec04McpTransport(:stdio, process, process, 0, "", 0,
                                  false, 0, log_path)
    elseif kind == :http
        script = joinpath(root, "fake_mcp_http_server.py")
        cmd = setenv(`$python $script --exit-on-delete`, env)
        process = open(pipeline(cmd, stderr=devnull), "r")
        line = readline(process)
        parsed = Json.parse_json(line)
        parsed isa AbstractDict && haskey(parsed, "url") ||
            error("SPEC04: HTTP fake server startup failed: $(line)")
        url = String(parsed["url"])
        matched = match(r":(\d+)/", url)
        matched === nothing &&
            error("SPEC04: invalid fake HTTP server URL $(url)")
        port = parse(Int, matched.captures[1])
        return Spec04McpTransport(:http, nothing, process, port, "", 0,
                                  false, 0, log_path)
    end
    error("SPEC04: unknown MCP transport kind $(kind)")
end

function spec04_http_exchange(transport::Spec04McpTransport, method::String,
                              body::String; headers=Dict{String,String}())
    socket = connect("127.0.0.1", transport.port)
    try
        lines = String[
            "$(method) /mcp HTTP/1.1",
            "Host: 127.0.0.1:$(transport.port)",
            "Content-Type: application/json",
            "Content-Length: $(sizeof(body))",
            "Connection: close",
        ]
        for (key, value) in headers
            push!(lines, "$(key): $(value)")
        end
        request = join(lines, "\r\n") * "\r\n\r\n" * body
        write(socket, request)
        flush(socket)
        raw = read(socket, String)
        split_at = findfirst("\r\n", raw)
        split_at === nothing &&
            error("SPEC04: malformed HTTP response")
        status_line = raw[1:first(split_at) - 1]
        rest = raw[last(split_at) + 1:end]
        boundary = findfirst("\r\n\r\n", rest)
        boundary === nothing &&
            error("SPEC04: malformed HTTP response headers")
        header_text = rest[1:first(boundary) - 1]
        body_text = rest[last(boundary) + 1:end]
        header_map = Dict{String,String}()
        for line in split(header_text, "\r\n")
            isempty(line) && continue
            pair = split(line, ':'; limit=2)
            length(pair) == 2 || continue
            header_map[lowercase(strip(pair[1]))] = strip(pair[2])
        end
        status_parts = split(status_line, ' ')
        status = length(status_parts) >= 2 ? parse(Int, status_parts[2]) : 0
        return (status=status, headers=header_map, body=body_text)
    finally
        close(socket)
    end
end

function spec04_transport_request(transport::Spec04McpTransport,
                                  method::String, params)
    transport.closed && error("SPEC04: MCP transport is closed")
    transport.next_id += 1
    request_id = transport.next_id
    message = Dict{String,Any}(
        "jsonrpc" => "2.0",
        "id" => request_id,
        "method" => method,
        "params" => params,
    )
    result = nothing
    if transport.kind == :stdio
        process = transport.io
        write(process, Json.stringify(message) * "\n")
        flush(process)
        while true
            line = readline(process)
            isempty(line) && error("SPEC04: MCP stdio closed before response")
            parsed = Json.parse_json(line)
            parsed isa AbstractDict || continue
            get(parsed, "id", nothing) == request_id || continue
            haskey(parsed, "error") &&
                error("SPEC04: MCP error $(parsed["error"])")
            result = parsed["result"]
            break
        end
        if method == "initialize"
            notification = Dict{String,Any}(
                "jsonrpc" => "2.0",
                "method" => "notifications/initialized",
            )
            write(process, Json.stringify(notification) * "\n")
            flush(process)
        end
        return result
    end
    headers = Dict{String,String}()
    !isempty(transport.session_id) &&
        (headers["Mcp-Session-Id"] = transport.session_id)
    response = spec04_http_exchange(transport, "POST",
        Json.stringify(message); headers=headers)
    response.status == 200 ||
        error("SPEC04: HTTP MCP status $(response.status)")
    haskey(response.headers, "mcp-session-id") &&
        (transport.session_id = response.headers["mcp-session-id"])
    parsed = Json.parse_json(response.body)
    haskey(parsed, "error") && error("SPEC04: MCP error $(parsed["error"])")
    result = parsed["result"]
    if method == "initialize"
        notification = Dict{String,Any}(
            "jsonrpc" => "2.0",
            "method" => "notifications/initialized",
        )
        notification_headers = Dict{String,String}()
        !isempty(transport.session_id) &&
            (notification_headers["Mcp-Session-Id"] = transport.session_id)
        notify_response = spec04_http_exchange(transport, "POST",
            Json.stringify(notification); headers=notification_headers)
        notify_response.status in (200, 202) ||
            error("SPEC04: HTTP MCP notification status $(notify_response.status)")
    end
    result
end

function spec04_wait_exit(process, timeout::Real)
    deadline = time() + Float64(timeout)
    while !process_exited(process) && time() < deadline
        sleep(0.002)
    end
    process_exited(process)
end

function spec04_mcp_close!(transport::Spec04McpTransport)
    transport.closed && return nothing
    transport.closed = true
    transport.close_calls += 1
    if transport.kind == :stdio
        close(transport.io)
        if !spec04_wait_exit(transport.proc, 5.0)
            kill(transport.proc)
            spec04_wait_exit(transport.proc, 2.0)
        end
    else
        if !isempty(transport.session_id)
            try
                spec04_http_exchange(transport, "DELETE", "";
                    headers=Dict("Mcp-Session-Id" => transport.session_id))
            catch
            end
        end
        if !spec04_wait_exit(transport.proc, 5.0)
            kill(transport.proc)
            spec04_wait_exit(transport.proc, 2.0)
        end
    end
    nothing
end

function spec04_mcp_log_entries(log_path::String)
    isfile(log_path) || return Any[]
    entries = Any[]
    for line in eachline(log_path)
        isempty(strip(line)) && continue
        push!(entries, Json.parse_json(line))
    end
    entries
end
