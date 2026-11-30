@testset "Provider tool result buffers" begin
    for provider in (anthropic, gemini)
        is_anthropic = provider === anthropic
        captured = Any[]
        transport = (path, payload) -> begin
            push!(captured, Json.parse_json(Json.stringify(payload)))
            Json.parse_json(is_anthropic ?
                """{"content":[{"type":"text","text":"done"}],"stop_reason":"end_turn"}""" :
                """{"candidates":[{"content":{"parts":[{"text":"done"}]},"finishReason":"STOP"}]}""")
        end
        adapter = provider("https://example.test", "test"; api_key = "key", transport = transport)
        messages = [
            PraxoCore.Models.message_assistant("", [
                ToolCall("c1", "echo", Dict{String,Any}()),
                ToolCall("c2", "other", Dict{String,Any}()),
            ]),
            PraxoCore.Models.message_tool("first", "c1"),
            PraxoCore.Models.message_tool("second", "c2"),
            Message(Roles.ASSISTANT, "continue"),
            PraxoCore.Models.message_tool("third", "c1"),
        ]
        generate(adapter, Request(messages))
        history = captured[1][is_anthropic ? "messages" : "contents"]
        field = is_anthropic ? "content" : "parts"
        @test length(history[2][field]) == 2
        @test length(history[4][field]) == 1
        if is_anthropic
            @test [item["tool_use_id"] for item in history[2][field]] == ["c1", "c2"]
            @test [item["content"] for item in history[2][field]] == ["first", "second"]
            @test history[4][field][1]["content"] == "third"
        else
            @test [item["functionResponse"]["name"] for item in history[2][field]] == ["echo", "other"]
            @test [item["functionResponse"]["response"]["result"] for item in history[2][field]] == ["first", "second"]
            @test history[4][field][1]["functionResponse"]["response"]["result"] == "third"
        end

        empty!(captured)
        calls = String[]
        agent_transport = (path, payload) -> begin
            if isempty(captured)
                push!(captured, payload)
                return Json.parse_json(is_anthropic ?
                    """{"content":[{"type":"tool_use","id":"c1","name":"echo","input":{"text":"hi"}}],"stop_reason":"tool_use"}""" :
                    """{"candidates":[{"content":{"parts":[{"functionCall":{"name":"echo","args":{"text":"hi"}}}]},"finishReason":"STOP"}]}""")
            end
            transport(path, payload)
        end
        options = AgentOptions(provider("https://example.test", "test";
            api_key = "key", transport = agent_transport))
        registry = ToolRegistry()
        PraxoCore.AgentRuntime.register!(registry, FuncTool("echo", "Echo", arguments -> begin
            push!(calls, arguments["text"])
            "tool output"
        end))
        options.tools = registry
        result = run_agent(Agent(options), Session("provider-results"), "go")
        @test result.output == "done"
        @test calls == ["hi"]
        history = captured[2][is_anthropic ? "messages" : "contents"]
        @test length(history[3][field]) == 1
        block = history[3][field][1]
        if is_anthropic
            @test block["tool_use_id"] == "c1"
            @test occursin("tool output", block["content"])
        else
            @test block["functionResponse"]["name"] == "echo"
            @test occursin("tool output", block["functionResponse"]["response"]["result"])
        end
    end
end
