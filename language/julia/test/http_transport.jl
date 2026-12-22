using Sockets

function with_http_response(f::Function, body::String; status::Int = 200)
    server = listen(ip"127.0.0.1", 0)
    port = getsockname(server)[2]
    captured = Ref{Any}(nothing)
    deadline = Timer(15) do _
        close(server)
    end
    task = @async begin
        socket = accept(server)
        try
            request_line = readline(socket)
            headers = Dict{String,String}()
            while true
                line = readline(socket)
                isempty(line) && break
                key, value = split(line, ':'; limit = 2)
                headers[lowercase(key)] = strip(value)
            end
            if get(headers, "expect", "") == "100-continue"
                write(socket, "HTTP/1.1 100 Continue\r\n\r\n")
                flush(socket)
            end
            request_body = String(read(socket, parse(Int, headers["content-length"])))
            captured[] = (line = request_line, headers = headers, body = request_body)
            write(socket, "HTTP/1.1 $status Response\r\n",
                  "Content-Length: $(sizeof(body))\r\nConnection: close\r\n\r\n", body)
            flush(socket)
        finally
            close(socket)
        end
    end
    try
        f("http://127.0.0.1:$port", captured)
    finally
        close(deadline)
        close(server)
        wait(task)
    end
end

@testset "Downloads HTTP transport" begin
    with_http_response("response"; status = 201) do url, captured
        @test PraxoCore.PraxoHttp.post(url * "/post", "payload",
            Dict("X-Test" => "value")) == (status = 201, body = "response")
        @test captured[].line == "POST /post HTTP/1.1"
        @test captured[].headers["x-test"] == "value"
        @test captured[].body == "payload"
    end
    @test PraxoCore.PraxoHttp.post("invalid://transport", "", Dict{String,String}()) === nothing

    redirectServer = listen(ip"127.0.0.1", 0)
    redirectPort = getsockname(redirectServer)[2]
    redirectPaths = String[]
    redirectDeadline = Timer(15) do _
        close(redirectServer)
    end
    redirectTask = @async begin
        while true
            socket = try
                accept(redirectServer)
            catch
                break
            end
            @async begin
                try
                    requestLine = readline(socket)
                    push!(redirectPaths, split(requestLine)[2])
                    while !isempty(readline(socket))
                    end
                    if length(redirectPaths) == 1
                        write(socket, "HTTP/1.1 302 Found\r\n",
                              "Location: http://127.0.0.1:$redirectPort/target\r\n",
                              "Content-Length: 0\r\nConnection: close\r\n\r\n")
                    else
                        write(socket, "HTTP/1.1 200 OK\r\n",
                              "Content-Length: 2\r\nConnection: close\r\n\r\nok")
                    end
                    flush(socket)
                finally
                    close(socket)
                end
            end
        end
    end
    try
        @test PraxoCore.PraxoHttp.post("http://127.0.0.1:$redirectPort/start",
            "payload", Dict{String,String}()) == (status = 302, body = "")
        @test redirectPaths == ["/start"]
    finally
        close(redirectDeadline)
        close(redirectServer)
        wait(redirectTask)
    end

    request = Request([Message(Roles.USER, "hi")])
    providers = (
        (openai_compatible, "/chat/completions", "authorization", "Bearer key",
         """{"choices":[{"message":{"content":"hello"}}]}""",
         "data: {\"choices\":[{\"delta\":{\"content\":\"hello\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n"),
        (anthropic, "/v1/messages", "x-api-key", "key",
         """{"content":[{"type":"text","text":"hello"}],"stop_reason":"end_turn"}""",
         "data: {\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"hello\"}}\n\ndata: {\"type\":\"message_stop\"}\n\n"),
        (gemini, "/v1beta/models/test:generateContent", "x-goog-api-key", "key",
         """{"candidates":[{"content":{"parts":[{"text":"hello"}]},"finishReason":"STOP"}]}""",
         "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"hello\"}]},\"finishReason\":\"STOP\"}]}\n\n"),
    )
    for (provider, path, auth, key, json, sse) in providers
        @testset "$(nameof(provider))" begin
            for streaming in (false, true)
                with_http_response(streaming ? sse : json) do url, captured
                    adapter = provider(url, "test"; api_key = "key")
                    deltas = String[]
                    result = streaming ? PraxoCore.AgentRuntime.generate_stream(
                        adapter, request, delta -> push!(deltas, delta)) : generate(adapter, request)
                    @test result.message.content == "hello"
                    @test captured[].headers[auth] == key
                    @test captured[].headers["content-type"] == "application/json"
                    payload = Json.parse_json(captured[].body)
                    if streaming
                        @test deltas == ["hello"]
                        @test captured[].headers["accept"] == "text/event-stream"
                        stream_path = provider === gemini ?
                            "/v1beta/models/test:streamGenerateContent?alt=sse" : path
                        @test captured[].line == "POST $stream_path HTTP/1.1"
                        provider === gemini || @test payload["stream"] == true
                    else
                        @test captured[].line == "POST $path HTTP/1.1"
                    end
                    if provider === anthropic
                        @test captured[].headers["anthropic-version"] == "2023-06-01"
                    end
                end
                with_http_response(repeat("\u20ac", 600); status = 429) do url, _
                    adapter = provider(url, "test"; api_key = "key")
                    err = try
                        streaming ? PraxoCore.AgentRuntime.generate_stream(adapter, request, identity) :
                            generate(adapter, request)
                        nothing
                    catch error
                        error
                    end
                    @test err isa PraxoError
                    if err isa PraxoError
                        @test err.code == "PROVIDER_HTTP"
                        @test occursin("429", err.message)
                        @test occursin(repeat("\u20ac", 512), err.message)
                        @test !occursin(repeat("\u20ac", 513), err.message)
                    end
                end
            end
            for invalid in ("not json", "[]")
                with_http_response(invalid) do url, _
                    @test_throws PraxoError generate(provider(url, "test"; api_key = "key"), request)
                    err = try
                        generate(provider("invalid://transport", "test"; api_key = "key"), request)
                    catch error
                        error
                    end
                    @test err isa PraxoError
                    @test err.code == "PROVIDER_HTTP"
                end
            end
        end
    end

    for (factory, path, code) in ((harmovela_sink, "/events", "HARMOVELA_HTTP"),
                                 (otel_sink, "/v1/traces", "OTEL_HTTP"))
        @testset "$(nameof(factory))" begin
            event = Event("run.started", "session", "run", Dict{String,Any}(), nothing)
            for status in (204, 503)
                with_http_response(status == 204 ? "" : "unavailable"; status = status) do url, captured
                    sink = factory(factory === otel_sink ? url * path : url)
                    if status == 204
                        @test emit(sink, event) === nothing
                    else
                        err = try
                            emit(sink, event)
                        catch error
                            error
                        end
                        @test err isa PraxoError
                        @test err.code == code
                        @test occursin("503", err.message)
                    end
                    @test captured[].line == "POST $path HTTP/1.1"
                    @test captured[].headers["content-type"] == "application/json"
                    @test Json.parse_json(captured[].body) isa AbstractDict
                end
            end
            err = try
                emit(factory("invalid://transport"), event)
            catch error
                error
            end
            @test err isa PraxoError
            @test err.code == code
        end
    end
end
