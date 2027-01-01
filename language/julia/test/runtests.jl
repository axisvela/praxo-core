using Test
using PraxoCore
include("publication.jl")
include("http_transport.jl")
include("provider_results.jl")
include("candidate.jl")
include("candidate_errors.jl")
include("execution.jl")
include("execution_runtime.jl")
include("stream.jl")
include("correlation.jl")
include("portable_config.jl")
include("jsonschema_pattern.jl")
include("spec05_correlation.jl")
mutable struct PiiCaptureSink <: AbstractSink
    events::Vector{Event}
end

PraxoCore.emit(sink::PiiCaptureSink, event::Event) = push!(sink.events, event)

@testset "PraxoCore optional PII policy and sink" begin
    redactor = PiiRedactor()
    original_block = ContentBlock("image", "email a@b.com",
                                  "https://example.com/a.png?sig=secret", "base64data")
    block_call = ModelCall("r1", "s1", Request([
        Message("user", "email a@b.com", [original_block], ToolCall[], nothing),
    ]))
    middleware = PiiMiddleware(redactor,
        PiiBlockPolicy(PII_FIELD_DROP, PII_FIELD_KEEP))
    before_model!(middleware, block_call)
    dropped = block_call.request.messages[1].content_blocks[1]
    @test dropped.image_url === nothing
    @test dropped.data == "base64data"
    @test dropped.text == "email [REDACTED:email]"
    @test original_block.image_url == "https://example.com/a.png?sig=secret"

    rejected_call = ModelCall("r1", "s1", Request([
        Message("user", "email a@b.com", [original_block], ToolCall[], nothing),
    ]))
    error = try
        before_model!(PiiMiddleware(redactor,
            PiiBlockPolicy(PII_FIELD_KEEP, PII_FIELD_REJECT)), rejected_call)
        nothing
    catch caught
        caught
    end
    @test error isa PraxoError
    @test error.code == "POLICY_ERROR"
    @test rejected_call.request.messages[1].content_blocks[1].data == "base64data"

    invalid_error = try
        PiiMiddleware(redactor, PiiBlockPolicy("unknown", PII_FIELD_KEEP))
        nothing
    catch caught
        caught
    end
    @test invalid_error isa PraxoError
    @test invalid_error.code == "POLICY_ERROR"

    capture = PiiCaptureSink(Event[])
    sink = PiiRedactedSink(capture, redactor)
    event = Event("tool", "s1", "r1", Dict{String,Any}(
        "email" => "a@b.com",
        "nested" => Dict{String,Any}("note" => "ssn 123-45-6789"),
    ), nothing)
    emit(sink, event)
    @test event.data["email"] == "a@b.com"
    delivered = capture.events[1]
    @test delivered.data["email"] == "[REDACTED:email]"
    @test delivered.data["nested"]["note"] == "ssn [REDACTED:ssn]"
    @test delivered.type == "tool"
    @test delivered.session_id == "s1"
    @test delivered.run_id == "r1"

    deep = Dict{String,Any}("email" => "a@b.com")
    for _ in 1:34
        deep = Dict{String,Any}("nested" => deep)
    end
    bounded_cases = Any[
        deep,
        Dict{String,Any}("items" => repeat(["x"], 4096)),
        Dict{String,Any}("value" => repeat("x", 1_048_577)),
    ]
    for bounded_data in bounded_cases
        bounded_capture = PiiCaptureSink(Event[])
        bounded_sink = PiiRedactedSink(bounded_capture, redactor)
        bounded_error = try
            emit(bounded_sink, Event("tool", "s1", "r1", bounded_data, nothing))
            nothing
        catch caught
            caught
        end
        @test bounded_error isa PraxoError
        @test bounded_error.code == "POLICY_ERROR"
        @test isempty(bounded_capture.events)
    end
end

@testset "PraxoCore wire" begin
    @testset "toolcall" begin
        call = ToolCallParser.parse_toolcall("{\"name\":\"echo\",\"input\":{\"text\":\"hi\"}}")
        @test call !== nothing
        @test call.name == "echo"
        @test call.input["text"] == "hi"
        @test ToolCallParser.strip_markup(
            "hello<tool_call name=\"echo\">{\"text\":\"hi\"}</tool_call>world"
        ) == "helloworld"
    end

    @testset "jsonschema" begin
        schema = Json.parse_json(
            "{\"type\":\"object\",\"properties\":{\"name\":{\"type\":\"string\"}},\"required\":[\"name\"]}"
        )
        errors = JsonSchema.validate(schema, Dict{String,Any}())
        @test length(errors) == 1
        @test errors[1].path == "\$.name"
        @test isempty(JsonSchema.validate(schema, Dict("name" => "ok")))
        untyped_enum = Json.parse_json("{\"enum\":[\"a\",null,{\"x\":1},[1]]}")
        @test isempty(JsonSchema.validate(untyped_enum, "a"))
        @test isempty(JsonSchema.validate(untyped_enum, nothing))
        @test isempty(JsonSchema.validate(untyped_enum, Dict("x" => 1.0)))
        @test isempty(JsonSchema.validate(untyped_enum, Any[1.0]))
        @test length(JsonSchema.validate(untyped_enum, "b")) == 1
        @test isempty(JsonSchema.validate(Json.parse_json("{\"enum\":[]}"), "b"))
        number_enum = Json.parse_json("{\"type\":\"number\",\"enum\":[1]}")
        @test isempty(JsonSchema.validate(number_enum, 1.0))
        @test length(JsonSchema.validate(number_enum, true)) == 1
        @test isempty(JsonSchema.validate(
            Json.parse_json("{\"type\":\"object\",\"enum\":[{\"x\":1}]}"),
            Dict("x" => 1.0)))
    end

    @testset "http response budget" begin
        output = PraxoCore.PraxoHttp.BoundedOutput(4)
        write(output, UInt8['a', 'b', 'c', 'd'])
        @test String(take!(output.buffer)) == "abcd"
        @test_throws ErrorException write(output, UInt8['e'])
    end

    @testset "path authorization" begin
        @test_throws PraxoError PathChecker([PathGrant("", "read")])
        @test_throws PraxoError PathChecker([PathGrant("allowed", "execute")])
        root = PathChecker([PathGrant("/", "read")])
        @test check(root, "/outside", "read").allowed
        cwd = PathChecker([PathGrant(".", "read")])
        @test check(cwd, "inside", "read").allowed
        @test !check(cwd, "/outside", "read").allowed
        @test !check(cwd, "../outside", "read").allowed
    end

    @testset "plugin" begin
        manifest = Plugin.parse_manifest(
            "{\"schemaVersion\":1,\"id\":\"com.example.echo\",\"version\":\"1.0.0\",\"kind\":\"tool.provider.v1\",\"entrypoint\":{\"type\":\"process\",\"command\":\"echo\"},\"protocol\":\"jsonrpc-2\",\"capabilities\":[],\"permissions\":{},\"limits\":{},\"health\":{},\"isolation\":\"process\"}"
        )
        @test manifest.id == "com.example.echo"
    end
end

@testset "PraxoCore OpenAI-compatible adapter" begin
    captured_path = Ref{Any}(nothing)
    captured_payload = Ref{Any}(nothing)
    transport = (path, payload) -> begin
        captured_path[] = path
        captured_payload[] = payload
        Json.parse_json("""
        {"choices":[{"message":{"role":"assistant","content":"hello",
        "tool_calls":[{"id":"call-1","type":"function","function":
        {"name":"echo","arguments":"{\\"text\\":\\"hi\\"}"}}]},
        "finish_reason":"tool_calls"}],
        "usage":{"prompt_tokens":7,"completion_tokens":3}}
        """)
    end
    adapter = openai_compatible(
        "https://example.test/v1/", "test-model";
        api_key = "secret", transport = transport,
    )
    request = Request([
        Message(Roles.SYSTEM, "sys"),
        Message(Roles.USER, "hi"),
        PraxoCore.Models.message_assistant("", [
            ToolCall("call-1", "echo", Dict{String,Any}("text" => "hi")),
        ]),
        PraxoCore.Models.message_tool("{\"ok\":true}", "call-1"),
    ])
    request.tools = [ToolSpec("echo", "Echo")]
    request.tool_choice = "auto"
    result = generate(adapter, request)
    @test captured_path[] == "/chat/completions"
    payload = captured_payload[]
    @test payload["model"] == "test-model"
    @test payload["tool_choice"] == "auto"
    @test length(payload["messages"]) == 4
    assistant = payload["messages"][3]
    @test assistant["tool_calls"][1]["function"]["name"] == "echo"
    @test Json.parse_json(assistant["tool_calls"][1]["function"]["arguments"])["text"] == "hi"
    @test payload["messages"][4]["tool_call_id"] == "call-1"
    @test payload["tools"][1]["function"]["name"] == "echo"
    @test payload["tools"][1]["function"]["parameters"]["type"] == "object"
    @test result.message.content == "hello"
    @test result.message.tool_calls[1].id == "call-1"
    @test result.message.tool_calls[1].name == "echo"
    @test result.message.tool_calls[1].arguments["text"] == "hi"
    @test result.usage.input_tokens == 7
    @test result.usage.output_tokens == 3
    @test result.finish_reason == "tool_calls"

    stream_payload = Ref{Any}(nothing)
    sse_line = chunk -> "data: " * Json.stringify(chunk) * "\n\n"
    stream_adapter = openai_compatible(
        "https://example.test/v1", "test-model";
        stream_transport = (path, payload) -> begin
            stream_payload[] = payload
            join([
                sse_line(Dict("choices" => [Dict("delta" => Dict("content" => "he"))])),
                sse_line(Dict("choices" => [Dict("delta" => Dict("content" => "llo"))])),
                sse_line(Dict("choices" => [Dict("delta" => Dict("tool_calls" => [
                    Dict("index" => 0, "id" => "call-1", "function" => Dict(
                        "name" => "ec", "arguments" => "{\"text\":",
                    )),
                ]))])),
                sse_line(Dict(
                    "choices" => [Dict("delta" => Dict("tool_calls" => [
                        Dict("index" => 0, "function" => Dict(
                            "name" => "ho", "arguments" => "\"hi\"}",
                        )),
                    ]))],
                    "usage" => Dict("prompt_tokens" => 4, "completion_tokens" => 2),
                )),
                sse_line(Dict("choices" => [Dict("delta" => Dict(), "finish_reason" => "tool_calls")])),
                "data: [DONE]\n\n",
            ])
        end,
    )
    stream_deltas = String[]
    stream_result = PraxoCore.AgentRuntime.generate_stream(
        stream_adapter, request, delta -> push!(stream_deltas, delta),
    )
    @test stream_payload[]["stream"] === true
    @test stream_deltas == ["he", "llo"]
    @test stream_result.message.content == "hello"
    @test stream_result.message.tool_calls[1].id == "call-1"
    @test stream_result.message.tool_calls[1].name == "echo"
    @test stream_result.message.tool_calls[1].arguments["text"] == "hi"
    @test stream_result.usage.input_tokens == 4
    @test stream_result.usage.output_tokens == 2
    @test stream_result.finish_reason == "tool_calls"

    agent_stream_adapter = openai_compatible(
        "https://example.test/v1", "test-model";
        stream_transport = (path, payload) -> join([
            sse_line(Dict("choices" => [Dict("delta" => Dict("content" => "ok"))])),
            sse_line(Dict("choices" => [Dict("delta" => Dict(), "finish_reason" => "stop")])),
            "data: [DONE]\n\n",
        ]),
    )
    agent_deltas = String[]
    agent_options = AgentOptions(agent_stream_adapter; on_delta = delta -> push!(agent_deltas, delta))
    agent_result = run_agent(Agent(agent_options), Session("s1"), "go")
    @test agent_result.output == "ok"
    @test agent_deltas == ["ok"]

    invalid = (path, payload) -> Json.parse_json("""
        {"choices":[{"message":{"content":"","tool_calls":[{"id":"call-1",
        "function":{"name":"echo","arguments":"not json"}}]}}]}
        """)
    error = try
        generate(openai_compatible("https://example.test/v1", "m"; transport = invalid), request)
        nothing
    catch caught
        caught
    end
    @test error isa PraxoError
    @test error.code == "PROVIDER_JSON"

    error = try
        generate(openai_compatible("", "m"), request)
        nothing
    catch caught
        caught
    end
    @test error isa PraxoError
    @test error.code == "PROVIDER_HTTP"

    http_transport = (path, payload) ->
        throw(PraxoError("PROVIDER_HTTP", "provider returned HTTP 500"))
    error = try
        generate(
            openai_compatible("https://example.test/v1", "m"; transport = http_transport),
            request,
        )
        nothing
    catch caught
        caught
    end
    @test error isa PraxoError
    @test error.code == "PROVIDER_HTTP"
end

@testset "PraxoCore Anthropic adapter" begin
    captured_path = Ref{Any}(nothing)
    captured_payload = Ref{Any}(nothing)
    transport = (path, payload) -> begin
        captured_path[] = path
        captured_payload[] = payload
        Json.parse_json("""
        {"content":[{"type":"text","text":"hello"},
        {"type":"tool_use","id":"tool-1","name":"echo","input":{"text":"hi"}}],
        "stop_reason":"end_turn",
        "usage":{"input_tokens":3,"output_tokens":4,"cache_read_input_tokens":2}}
        """)
    end
    adapter = anthropic("https://example.test/", "claude-test";
        api_key = "ak", transport = transport)
    request = Request([Message(Roles.SYSTEM, "be brief"), Message(Roles.USER, "hi")])
    request.tools = [ToolSpec("echo", "Echo")]
    request.tool_choice = "auto"
    result = generate(adapter, request)
    @test captured_path[] == "/v1/messages"
    @test captured_payload[]["system"] == "be brief"
    @test captured_payload[]["tools"][1]["input_schema"]["type"] == "object"
    @test result.message.content == "hello"
    @test result.message.tool_calls[1].id == "tool-1"
    @test result.message.tool_calls[1].arguments["text"] == "hi"
    @test result.usage.cached_tokens == 2
    @test result.finish_reason == "end_turn"

    events = [
        Dict("type" => "message_start",
             "message" => Dict("usage" => Dict("input_tokens" => 4,
                                               "cache_read_input_tokens" => 1))),
        Dict("type" => "content_block_start", "index" => 0,
             "content_block" => Dict("type" => "text", "text" => "")),
        Dict("type" => "content_block_delta", "index" => 0,
             "delta" => Dict("type" => "text_delta", "text" => "he")),
        Dict("type" => "content_block_delta", "index" => 0,
             "delta" => Dict("type" => "text_delta", "text" => "llo")),
        Dict("type" => "content_block_start", "index" => 1,
             "content_block" => Dict("type" => "tool_use", "id" => "call-1",
                                     "name" => "echo", "input" => Dict())),
        Dict("type" => "content_block_delta", "index" => 1,
             "delta" => Dict("type" => "input_json_delta",
                             "partial_json" => "{\"text\":")),
        Dict("type" => "content_block_delta", "index" => 1,
             "delta" => Dict("type" => "input_json_delta",
                             "partial_json" => "\"hi\"}")),
        Dict("type" => "message_delta", "delta" => Dict("stop_reason" => "tool_use"),
             "usage" => Dict("output_tokens" => 2)),
        Dict("type" => "message_stop"),
    ]
    stream_text = join(["data: " * Json.stringify(event) for event in events], "\n\n")
    stream_adapter = anthropic("https://example.test", "claude-test";
        api_key = "ak",
        stream_transport = (path, payload) -> begin
            @test path == "/v1/messages"
            @test payload["stream"] === true
            stream_text
        end)
    deltas = String[]
    streamed = PraxoCore.AgentRuntime.generate_stream(
        stream_adapter, request, delta -> push!(deltas, delta))
    @test deltas == ["he", "llo"]
    @test streamed.message.content == "hello"
    @test streamed.message.tool_calls[1].id == "call-1"
    @test streamed.message.tool_calls[1].name == "echo"
    @test streamed.message.tool_calls[1].arguments["text"] == "hi"
    @test streamed.usage.input_tokens == 4
    @test streamed.usage.output_tokens == 2
    @test streamed.usage.cached_tokens == 1
    @test streamed.finish_reason == "tool_use"
end

@testset "PraxoCore Gemini adapter" begin
    captured_path = Ref{Any}(nothing)
    captured_payload = Ref{Any}(nothing)
    transport = (path, payload) -> begin
        captured_path[] = path
        captured_payload[] = payload
        Json.parse_json("""
        {"candidates":[{"content":{"parts":[{"text":"hello"},
        {"functionCall":{"name":"echo","args":{"text":"hi"}}}]},
        "finishReason":"STOP"}],
        "usageMetadata":{"promptTokenCount":3,"candidatesTokenCount":4}}
        """)
    end
    adapter = gemini("https://example.test/", "gemini-test";
        api_key = "gk", transport = transport)
    request = Request([Message(Roles.SYSTEM, "be brief"), Message(Roles.USER, "hi")])
    request.tools = [ToolSpec("echo", "Echo")]
    request.tool_choice = "auto"
    result = generate(adapter, request)
    @test occursin(":generateContent", captured_path[])
    @test captured_payload[]["system_instruction"]["parts"][1]["text"] == "be brief"
    @test captured_payload[]["toolConfig"]["functionCallingConfig"]["mode"] == "AUTO"
    @test result.message.content == "hello"
    @test result.message.tool_calls[1].name == "echo"
    @test result.usage.input_tokens == 3
    @test result.finish_reason == "STOP"

    events = [
        Dict("candidates" => [Dict("content" => Dict("parts" => [
            Dict("text" => "he")]))]),
        Dict("candidates" => [Dict("content" => Dict("parts" => [
            Dict("text" => "llo"),
            Dict("functionCall" => Dict("name" => "echo",
                                        "args" => Dict("text" => "hi"))),
        ]), "finishReason" => "STOP")],
        "usageMetadata" => Dict("promptTokenCount" => 4,
                                "candidatesTokenCount" => 2,
                                "cachedContentTokenCount" => 1)),
    ]
    stream_text = join(["data: " * Json.stringify(event) for event in events], "\n\n")
    stream_adapter = gemini("https://example.test", "gemini-test";
        api_key = "gk",
        stream_transport = (path, payload) -> begin
            @test occursin(":streamGenerateContent", path)
            @test occursin("alt=sse", path)
            stream_text
        end)
    deltas = String[]
    streamed = PraxoCore.AgentRuntime.generate_stream(
        stream_adapter, request, delta -> push!(deltas, delta))
    @test deltas == ["he", "llo"]
    @test streamed.message.content == "hello"
    @test streamed.message.tool_calls[1].name == "echo"
    @test streamed.message.tool_calls[1].arguments["text"] == "hi"
    @test streamed.usage.input_tokens == 4
    @test streamed.usage.output_tokens == 2
    @test streamed.usage.cached_tokens == 1
    @test streamed.finish_reason == "STOP"
end

@testset "PraxoCore Harmovela sink" begin
    captured = Ref{Any}(nothing)
    transport = (path, body, headers) -> begin
        captured[] = (
            path = path,
            body = Json.parse_json(body),
            headers = headers,
        )
        (status = 204, body = "")
    end
    sink = harmovela_sink(
        "http://127.0.0.1:8790/aep/api/";
        transport = transport,
        clock = () -> (1700000000, 123456789),
    )
    event = Event(
        "tool.call",
        "s1",
        "run-123",
        Dict{String,Any}("name" => "echo"),
        nothing,
    )
    emit(sink, event)
    @test captured[].path == "/events"
    @test captured[].headers["content-type"] == "application/json"
    envelope = captured[].body
    @test envelope["spec_version"] == "0.2"
    @test envelope["id"] == "run-123-1700000000123456789"
    @test envelope["type"] == "tool.call"
    @test envelope["source"] == "praxo-core"
    @test envelope["created_at"] == "2023-11-14T22:13:20.123456789Z"
    @test envelope["payload"]["name"] == "echo"
    @test envelope["payload"]["session_id"] == "s1"
    @test envelope["payload"]["run_id"] == "run-123"

    custom_transport = (path, body, headers) -> begin
        captured[] = (
            path = path,
            body = Json.parse_json(body),
            headers = headers,
        )
        (status = 200, body = "")
    end
    custom = harmovela_sink(
        "http://127.0.0.1:8790/aep/api";
        source = "custom",
        spec_version = "0.3",
        transport = custom_transport,
        clock = () -> (1700000000, 0),
    )
    emit(custom, Event("run.started", "s2", nothing, nothing, nothing))
    envelope = captured[].body
    @test envelope["source"] == "custom"
    @test envelope["spec_version"] == "0.3"
    @test !haskey(envelope["payload"], "run_id")

    missing = try
        emit(harmovela_sink(""), Event("run.started", "s1", nothing, nothing, nothing))
        nothing
    catch caught
        caught
    end
    @test missing isa PraxoError
    @test missing.code == "HARMOVELA_URL"

    failing = harmovela_sink(
        "http://127.0.0.1:8790/aep/api";
        transport = (path, body, headers) -> (status = 500, body = "boom"),
        clock = () -> (1700000000, 0),
    )
    error = try
        emit(failing, Event("run.failed", "s1", nothing, nothing, nothing))
        nothing
    catch caught
        caught
    end
    @test error isa PraxoError
    @test error.code == "HARMOVELA_HTTP"
    @test occursin("500", error.message)
    @test occursin("boom", error.message)
end

@testset "PraxoCore OpenTelemetry sink" begin
    captured = Ref{Any}(nothing)
    transport = (endpoint, body, headers) -> begin
        captured[] = (
            endpoint = endpoint,
            body = Json.parse_json(body),
            headers = headers,
        )
        (status = 200, body = "")
    end
    sink = otel_sink(
        "https://otel.test/v1/traces";
        service_name = "praxo-test",
        allowed_data_keys = ["name"],
        transport = transport,
        clock = () -> (1700000000, 123456789),
    )
    event = Event(
        "tool.call",
        "s1",
        "run-123",
        Dict{String,Any}("name" => "echo", "secret" => "hidden"),
        nothing,
    )
    emit(sink, event)
    @test captured[].endpoint == "https://otel.test/v1/traces"
    @test captured[].headers["content-type"] == "application/json"
    resource_span = captured[].body["resourceSpans"][1]
    resource = resource_span["resource"]
    @test resource["attributes"][1]["value"]["stringValue"] == "praxo-test"
    span = resource_span["scopeSpans"][1]["spans"][1]
    @test span["name"] == "praxo.tool.call"
    @test length(span["traceId"]) == 32
    @test length(span["spanId"]) == 16
    @test span["startTimeUnixNano"] == span["endTimeUnixNano"]
    attributes = Dict(
        item["key"] => item["value"]["stringValue"]
        for item in span["attributes"]
    )
    @test attributes["praxo.event.type"] == "tool.call"
    @test !haskey(attributes, "praxo.session.id")
    @test !haskey(attributes, "praxo.run.id")
    @test attributes["praxo.event.data.name"] == "echo"
    @test !haskey(attributes, "praxo.event.data.secret")

    correlated_captured = Ref{Any}(nothing)
    correlated_transport = (endpoint, body, headers) -> begin
        correlated_captured[] = (
            endpoint = endpoint,
            body = Json.parse_json(body),
            headers = headers,
        )
        (status = 200, body = "")
    end
    correlated_sink = otel_sink(
        "https://otel.test/v1/traces";
        service_name = "praxo-test",
        allowed_data_keys = ["name"],
        include_correlation_ids = true,
        transport = correlated_transport,
        clock = () -> (1700000000, 123456789),
    )
    emit(correlated_sink, event)
    correlated_span =
        correlated_captured[].body["resourceSpans"][1]["scopeSpans"][1]["spans"][1]
    correlated_attributes = Dict(
        item["key"] => item["value"]["stringValue"]
        for item in correlated_span["attributes"]
    )
    @test correlated_attributes["praxo.session.id"] == "s1"
    @test correlated_attributes["praxo.run.id"] == "run-123"
    first_span = span
    emit(sink, event)
    second_span = captured[].body["resourceSpans"][1]["scopeSpans"][1]["spans"][1]
    @test first_span["traceId"] == second_span["traceId"]
    @test first_span["spanId"] == second_span["spanId"]

    missing = try
        emit(otel_sink(""), event)
        nothing
    catch caught
        caught
    end
    @test missing isa PraxoError
    @test missing.code == "OTEL_URL"

    failing = otel_sink(
        "https://otel.test/v1/traces";
        transport = (endpoint, body, headers) -> (status = 503, body = "down"),
    )
    failure = try
        emit(failing, event)
        nothing
    catch caught
        caught
    end
    @test failure isa PraxoError
    @test failure.code == "OTEL_HTTP"
    @test occursin("503", failure.message)
    @test occursin("down", failure.message)

    long_failing = otel_sink(
        "https://otel.test/v1/traces";
        transport = (endpoint, body, headers) -> (status = 500, body = repeat("x", 600)),
    )
    long_failure = try
        emit(long_failing, event)
        nothing
    catch caught
        caught
    end
    @test long_failure isa PraxoError
    @test long_failure.code == "OTEL_HTTP"
    @test length(long_failure.message) < 600
end

@testset "PraxoCore OpenTelemetry metrics projection" begin
    @test PraxoCore.Otel.otel_metrics().endpoint ==
          "http://127.0.0.1:4318/v1/metrics"
    captured_metric = Ref{Any}(nothing)
    metric_transport = (endpoint, body, headers) -> begin
        captured_metric[] = (
            endpoint = endpoint,
            body = Json.parse_json(body),
            headers = headers,
        )
        (status = 200, body = "")
    end
    metrics = otel_metrics(
        "https://otel.test/v1/metrics";
        service_name = "praxo-test",
        transport = metric_transport,
        clock = () -> (1700000000, 123456789),
    )
    record_failure(metrics, Dict(
        "code" => "AGENT_MAX_STEPS",
        "category" => "resource",
        "operation" => "run.execute",
    ))
    @test captured_metric[].endpoint == "https://otel.test/v1/metrics"
    @test captured_metric[].headers["content-type"] == "application/json"
    resource_metric = captured_metric[].body["resourceMetrics"][1]
    @test resource_metric["resource"]["attributes"][1]["value"]["stringValue"] ==
          "praxo-test"
    metric = resource_metric["scopeMetrics"][1]["metrics"][1]
    @test metric["name"] == "praxo.execution.failures"
    @test metric["unit"] == "{failure}"
    @test metric["sum"]["aggregationTemporality"] == 2
    @test metric["sum"]["isMonotonic"] === true
    point = metric["sum"]["dataPoints"][1]
    @test point["asInt"] == "1"
    @test point["startTimeUnixNano"] == "1700000000123456789"
    @test point["timeUnixNano"] == "1700000000123456789"
    metric_attributes = Dict(
        item["key"] => item["value"]["stringValue"]
        for item in point["attributes"]
    )
    @test metric_attributes == Dict(
        "code" => "AGENT_MAX_STEPS",
        "category" => "resource",
        "operation" => "run.execute",
    )

    rejecting = otel_metrics(
        "https://otel.test/v1/metrics";
        transport = (endpoint, body, headers) -> error("must not send"),
    )
    rejected = try
        record_failure(rejecting, Dict(
            "code" => "AGENT_MAX_STEPS",
            "category" => "resource",
            "operation" => "run.execute",
            "run_id" => "run-123",
        ))
        nothing
    catch caught
        caught
    end
    @test rejected isa ArgumentError

    failing_metrics = otel_metrics(
        "https://otel.test/v1/metrics";
        transport = (endpoint, body, headers) -> (status = 503, body = "down"),
    )
    failing_error = try
        record_failure(failing_metrics, Dict(
            "code" => "AGENT_MAX_STEPS",
            "category" => "resource",
            "operation" => "run.execute",
        ))
        nothing
    catch caught
        caught
    end
    @test failing_error isa PraxoError
    @test failing_error.code == "OTEL_HTTP"
    @test occursin("503", failing_error.message)
    @test occursin("down", failing_error.message)

    long_failing_metrics = otel_metrics(
        "https://otel.test/v1/metrics";
        transport = (endpoint, body, headers) ->
            (status = 500, body = repeat("x", 600)),
    )
    long_metric_error = try
        record_failure(long_failing_metrics, Dict(
            "code" => "AGENT_MAX_STEPS",
            "category" => "resource",
            "operation" => "run.execute",
        ))
        nothing
    catch caught
        caught
    end
    @test long_metric_error isa PraxoError
    @test long_metric_error.code == "OTEL_HTTP"
    @test length(long_metric_error.message) < 600
end

@testset "PraxoCore retriever" begin
    retriever = func_retriever(
        (query, limit) -> [
            Document(
                "doc-1",
                string(query, ":", limit),
                Dict("source" => "test"),
                0.5,
            ),
        ],
    )
    documents = retrieve_documents(retriever, "hello", 3)
    @test length(documents) == 1
    @test documents[1].id == "doc-1"
    @test documents[1].content == "hello:3"
    @test documents[1].metadata["source"] == "test"
    @test documents[1].score == 0.5
    @test retrieve_documents(retriever.retrieve, "hello", 2)[1].content == "hello:2"
    @test retriever("hello", 1)[1].content == "hello:1"

    failure = try
        retrieve_documents(retriever, "hello", -1)
        nothing
    catch caught
        caught
    end
    @test failure isa PraxoError
    @test failure.code == "RETRIEVER_INVALID"
end

@testset "PraxoCore delegation" begin
    request = subagent_request("parent", "child", "look up", "fork")
    clock = () -> (1700000000, 123456789)
    runner = req -> subagent_result(agent_id = req.agent_id, output = "done")
    task = subagent_run(runner, request; clock = clock)
    @test task.status == "completed"
    @test task.parent_session_id == "parent"
    @test task.agent_id == "child"
    @test task.mode == "fork"
    @test task.output == "done"
    @test isempty(task.error)
    @test task.created_at == "2023-11-14T22:13:20.123456789Z"
    @test task.updated_at == "2023-11-14T22:13:20.123456789Z"

    failing = req -> throw(PraxoError("BOOM", "boom"))
    failed = subagent_run(failing, request; clock = clock)
    @test failed.status == "failed"
    @test isempty(failed.output)
    @test failed.error == "BOOM"

    generic = req -> Base.error("bad")
    generic_task = subagent_run(generic, request; clock = clock)
    @test generic_task.status == "failed"
    @test generic_task.error == "SUBAGENT_ERROR"

    invalid_parent = try
        subagent_run(runner, subagent_request("", "child", "look up"))
        nothing
    catch caught
        caught
    end
    @test invalid_parent isa PraxoError
    @test invalid_parent.code == "SUBAGENT_INVALID"

    invalid_agent = try
        subagent_run(runner, subagent_request("parent", "", "look up"))
        nothing
    catch caught
        caught
    end
    @test invalid_agent isa PraxoError
    @test invalid_agent.code == "SUBAGENT_INVALID"

    invalid_runner = try
        subagent_run(nothing, request)
        nothing
    catch caught
        caught
    end
    @test invalid_runner isa PraxoError
    @test invalid_runner.code == "SUBAGENT_INVALID"
end

struct AllowAllPolicy <: PraxoCore.AbstractPolicy end
PraxoCore.authorize(::AllowAllPolicy, ::Action) = Decision(true, "")

@testset "PraxoCore tool spec provider" begin
    registry = ToolRegistry()
    parameters = Dict{String,Any}("type" => "object",
        "properties" => Dict{String,Any}("value" => Dict{String,Any}("type" => "string")))
    PraxoCore.AgentRuntime.register!(registry, FuncTool(
        "plain", "Plain", identity))
    PraxoCore.AgentRuntime.register!(registry, FuncTool(
        "custom", "Custom", identity, parameters, "read"))
    specs = PraxoCore.AgentRuntime.specs(registry)
    @test length(specs) == 2
    @test specs[1].name == "custom"
    @test specs[1].parameters == parameters
    @test specs[1].risk == "read"
    @test specs[2].name == "plain"
    @test specs[2].parameters === nothing
    @test specs[2].risk === nothing
end

@testset "PraxoCore agent safe defaults" begin
    model = StaticModel("ok")

    missing_policy = try
        Agent(AgentOptions(model; require_policy = true))
        nothing
    catch caught
        caught
    end
    @test missing_policy isa PraxoError
    @test missing_policy.code == "AGENT_INVALID_OPTIONS"
    @test occursin("require policy", missing_policy.message)

    policy_options = AgentOptions(model; require_policy = true)
    policy_options.policy = AllowAllPolicy()
    policy_agent = Agent(policy_options)
    @test policy_agent isa Agent
    @test PraxoCore.run_agent(policy_agent, Session("s1"), "hello").output == "ok"

    empty_scope = try
        Agent(AgentOptions(model; require_tool_scope = true))
        nothing
    catch caught
        caught
    end
    @test empty_scope isa PraxoError
    @test empty_scope.code == "AGENT_INVALID_OPTIONS"
    @test occursin("require tool scope", empty_scope.message)

    scoped_options = AgentOptions(model; require_tool_scope = true)
    scoped_options.allowed_tools = ["echo"]
    scoped_agent = Agent(scoped_options)
    @test scoped_agent isa Agent
    @test PraxoCore.run_agent(scoped_agent, Session("s1"), "hello").output == "ok"

    defaults = AgentOptions(model)
    @test defaults.require_policy == false
    @test defaults.require_tool_scope == false
    @test isempty(defaults.allowed_tools)
    @test PraxoCore.run_agent(Agent(defaults), Session("s1"), "hello").output == "ok"
end

mutable struct LifecycleRecorder <: AbstractMiddleware
    calls::Vector{String}
end

function PraxoCore.Middleware.before_run!(middleware::LifecycleRecorder, state)
    push!(middleware.calls, "acquire")
end

function PraxoCore.Middleware.after_run!(middleware::LifecycleRecorder, result, error)
    push!(middleware.calls, error === nothing ? "release" : "release:error")
end

mutable struct FailingSink <: AbstractSink
    types::Vector{String}
end

FailingSink() = FailingSink(String[])

function PraxoCore.emit(sink::FailingSink, event::Event)
    push!(sink.types, event.type)
    event.type == "run.started" && throw(PraxoError("SINK_FAILED", "sink unavailable"))
end

mutable struct FailingBefore <: AbstractMiddleware
    calls::Vector{String}
end

function PraxoCore.Middleware.before_run!(middleware::FailingBefore, state)
    push!(middleware.calls, "before")
    throw(PraxoError("STARTUP_FAILED", "startup failed"))
end

function PraxoCore.Middleware.after_run!(middleware::FailingBefore, result, error)
    push!(middleware.calls, "after")
end

@testset "PraxoCore run ids" begin
    first = PraxoCore.run_agent(Agent(AgentOptions(StaticModel("ok"))), Session("s1"), "hi")
    second = PraxoCore.run_agent(Agent(AgentOptions(StaticModel("ok"))), Session("s1"), "hi")
    @test first.run_id != second.run_id
end

@testset "PraxoCore startup failure cleanup" begin
    first = LifecycleRecorder(String[])
    second = FailingBefore(String[])
    options = AgentOptions(StaticModel("ok"))
    push!(options.middleware, first)
    push!(options.middleware, second)
    error = try
        PraxoCore.run_agent(Agent(options), Session("s1"), "go")
        nothing
    catch caught
        caught
    end
    @test error isa PraxoError
    @test error.code == "STARTUP_FAILED"
    @test first.calls == ["acquire", "release:error"]
    @test second.calls == ["before", "after"]
end

@testset "PraxoCore startup event cleanup" begin
    recorder = LifecycleRecorder(String[])
    sink = FailingSink()
    options = AgentOptions(StaticModel("ok"))
    options.events = sink
    push!(options.middleware, recorder)
    error = try
        PraxoCore.run_agent(Agent(options), Session("s1"), "go")
        nothing
    catch caught
        caught
    end
    @test error isa PraxoError
    @test error.code == "SINK_FAILED"
    @test recorder.calls == ["acquire", "release:error"]
    @test sink.types == ["run.started", "run.failed"]
end

mutable struct HitlModel <: AbstractModel
    turns::Int
    echo_tool::Bool
end

function PraxoCore.generate(model::HitlModel, request::Request)
    model.turns += 1
    if model.turns == 1
        return Response(PraxoCore.Models.message_assistant("", [
            ToolCall("call-1", "echo", Dict{String,Any}("value" => "original")),
        ]))
    end
    if model.echo_tool
        for message in Iterators.reverse(request.messages)
            message.role == Roles.TOOL && return Response(
                PraxoCore.Models.message_assistant(something(message.content, "")),
            )
        end
    end
    Response(PraxoCore.Models.message_assistant("final"))
end

mutable struct HitlSink <: AbstractSink
    types::Vector{String}
end

HitlSink() = HitlSink(String[])

PraxoCore.emit(sink::HitlSink, event::Event) = push!(sink.types, event.type)

mutable struct HitlPolicy <: AbstractPolicy
    actions::Vector{Action}
    order::Vector{String}
end

HitlPolicy() = HitlPolicy(Action[], String[])

function PraxoCore.authorize(policy::HitlPolicy, action::Action)
    if action.kind == "model.generate"
        return Decision(true, "")
    end
    push!(policy.actions, action)
    push!(policy.order, "policy")
    value = action.arguments === nothing ? nothing : get(action.arguments, "value", nothing)
    Decision(value == "original", "only original arguments are permitted")
end

mutable struct HitlBeforeTool <: AbstractMiddleware
    order::Vector{String}
end

function PraxoCore.Middleware.before_tool!(middleware::HitlBeforeTool, call::ToolCallContext)
    push!(middleware.order, "before")
end

function hitl_agent(decision=nothing; approval=nothing, policy=nothing,
                    events=nothing, echo_tool::Bool=false, middleware=AbstractMiddleware[])
    calls = Dict{String,Any}[]
    tool = FuncTool("echo", "Echo", arguments -> (push!(calls, arguments); arguments))
    registry = ToolRegistry()
    PraxoCore.AgentRuntime.register!(registry, tool)
    options = AgentOptions(HitlModel(0, echo_tool);
        interrupt_on = ["echo"],
        on_interrupt_decision = decision,
        on_interrupt = approval)
    options.tools = registry
    options.policy = policy
    options.events = events
    append!(options.middleware, middleware)
    Agent(options), calls
end

@testset "PraxoCore HITL" begin
    events = HitlSink()
    agent, calls = hitl_agent(
        _ -> InterruptDecision(INTERRUPT_APPROVE);
        events = events)
    result = run_agent(agent, Session("hitl-approve"), "go")
    @test result.output == "final"
    @test calls == [Dict{String,Any}("value" => "original")]
    @test events.types == ["run.started", "tool.interrupt", "tool.call", "run.completed"]

    policy = HitlPolicy()
    middleware = HitlBeforeTool(policy.order)
    agent, calls = hitl_agent(
        interrupt -> begin
            push!(policy.order, "interrupt")
            InterruptDecision(INTERRUPT_EDIT;
                arguments = Dict{String,Any}("value" => "edited"))
        end;
        policy = policy,
        middleware = AbstractMiddleware[middleware])
    error = try
        run_agent(agent, Session("hitl-edit"), "go")
        nothing
    catch caught
        caught
    end
    @test error isa PraxoError
    @test error.code == "AGENT_POLICY_DENIED"
    @test isempty(calls)
    @test length(policy.actions) == 2
    @test [action.arguments["value"] for action in policy.actions] ==
          ["original", "edited"]
    @test policy.order == ["policy", "before", "interrupt", "policy"]

    agent, calls = hitl_agent(
        _ -> InterruptDecision(INTERRUPT_REJECT; reason = "not allowed"))
    error = try
        run_agent(agent, Session("hitl-reject"), "go")
        nothing
    catch caught
        caught
    end
    @test error isa PraxoError
    @test error.code == "AGENT_APPROVAL_DENIED"
    @test occursin("not allowed", error.message)
    @test isempty(calls)

    agent, calls = hitl_agent(
        _ -> InterruptDecision(INTERRUPT_RESPOND; response = "human answer");
        echo_tool = true)
    result = run_agent(agent, Session("hitl-respond"), "go")
    @test result.output == "\"human answer\""
    @test isempty(calls)

    agent, calls = hitl_agent(nothing)
    error = try
        run_agent(agent, Session("hitl-unhandled"), "go")
        nothing
    catch caught
        caught
    end
    @test error isa PraxoError
    @test error.code == "AGENT_INTERRUPT_UNHANDLED"
    @test isempty(calls)

    agent, calls = hitl_agent(_ -> InterruptDecision("invalid"))
    error = try
        run_agent(agent, Session("hitl-invalid"), "go")
        nothing
    catch caught
        caught
    end
    @test error isa PraxoError
    @test error.code == "AGENT_INTERRUPT_DECISION_INVALID"
    @test isempty(calls)

    agent, calls = hitl_agent(_ -> InterruptDecision(INTERRUPT_EDIT))
    error = try
        run_agent(agent, Session("hitl-edit-missing"), "go")
        nothing
    catch caught
        caught
    end
    @test error isa PraxoError
    @test error.code == "AGENT_INTERRUPT_DECISION_INVALID"
    @test isempty(calls)

    agent, calls = hitl_agent(nothing; approval = _ -> false)
    error = try
        run_agent(agent, Session("hitl-session"), "go")
        nothing
    catch caught
        caught
    end
    @test error isa PraxoError
    @test error.code == "AGENT_APPROVAL_DENIED"
    @test isempty(calls)

    agent, calls = hitl_agent(interrupt -> begin
        interrupt.call.arguments["value"] = "blocked"
        InterruptDecision(INTERRUPT_APPROVE)
    end)
    error = try
        run_agent(agent, Session("hitl-mutate"), "go")
        nothing
    catch caught
        caught
    end
    @test error isa PraxoError
    @test error.code == "AGENT_APPROVAL_DENIED"
    @test occursin("changed after approval", error.message)
    @test isempty(calls)

    agent, calls = hitl_agent(nothing; approval = interrupt -> begin
        interrupt.call.arguments["value"] = "blocked"
        true
    end)
    error = try
        run_agent(agent, Session("hitl-boolean-mutate"), "go")
        nothing
    catch caught
        caught
    end
    @test error isa PraxoError
    @test error.code == "AGENT_APPROVAL_DENIED"
    @test isempty(calls)
end

include("spec04_run.jl")
spec04_run_all()
include("policy_decision.jl")
