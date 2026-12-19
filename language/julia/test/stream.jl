@testset "PraxoCore typed run stream" begin
    model = CandModel((request, call) -> call == 1 ?
        Response(CandModels.message_assistant("", [
            ToolCall("c1", "echo", Dict{String,Any}("text" => "hi")),
        ])) :
        Response(CandModels.message_assistant("final")))
    parts = StreamPart[]
    options = AgentOptions(model; on_stream = part -> push!(parts, part))
    registry = ToolRegistry()
    PraxoCore.AgentRuntime.register!(registry,
        FuncTool("echo", "Echo", arguments ->
            Dict{String,Any}("ok" => true, "text" => arguments["text"])))
    options.tools = registry
    result = run_agent(Agent(options), Session("stream-session"), "go")
    @test result.output == "final"
    @test result.steps == 2
    @test [part.kind for part in parts] == [
        STREAM_VALUES, STREAM_MESSAGES, STREAM_TASKS, STREAM_TASKS,
        STREAM_UPDATES, STREAM_MESSAGES, STREAM_CHECKPOINT,
    ]
    for part in parts
        @test part.run_id == result.run_id
        @test part.session_id == "stream-session"
        @test !isempty(part.at)
        @test part isa StreamPart
    end
    values = parts[1]
    @test values.step == 0
    @test values.data["prompt"] == "go"
    @test values.data["messages"] == 1
    first_message = parts[2]
    @test first_message.step == 1
    @test first_message.data isa Message
    @test first_message.data.role == Roles.ASSISTANT
    @test length(first_message.data.tool_calls) == 1
    start = parts[3]
    @test start.step == 1
    @test start.data == Dict{String,Any}("status" => "start", "name" => "echo",
                                         "arguments" => Dict{String,Any}("text" => "hi"))
    finished = parts[4]
    @test finished.step == 1
    @test finished.data["status"] == "end"
    @test finished.data["name"] == "echo"
    @test finished.data["result"]["ok"] === true
    @test !haskey(finished.data, "error")
    update = parts[5]
    @test update.step == 1
    @test update.data == Dict{String,Any}("messages" => 3, "tool" => "echo")
    @test parts[6].step == 2
    @test parts[6].data.content == "final"
    checkpoint = parts[7]
    @test checkpoint.step == 2
    @test checkpoint.data.output == "final"
    @test checkpoint.data.steps == 2
end

@testset "PraxoCore stream callback error aborts legacy run" begin
    sentinel = ErrorException("stream down")
    calls = Ref(0)
    tools = Ref(0)
    model = CandModel((request, call) -> begin
        calls[] += 1
        Response(CandModels.message_assistant("", [
            ToolCall("c1", "echo", Dict{String,Any}("text" => "hi")),
        ]))
    end)
    options = AgentOptions(model; on_stream = part -> begin
        part.kind == STREAM_MESSAGES && throw(sentinel)
    end)
    registry = ToolRegistry()
    PraxoCore.AgentRuntime.register!(registry,
        FuncTool("echo", "Echo", arguments -> (tools[] += 1; "ok")))
    options.tools = registry
    error = try
        run_agent(Agent(options), Session("stream-error"), "go")
        nothing
    catch caught
        caught
    end
    @test error === sentinel
    @test calls[] == 1
    @test tools[] == 0

    values_sentinel = ErrorException("values failed")
    values_calls = Ref(0)
    values_model = CandModel((request, call) -> begin
        values_calls[] += 1
        Response(CandModels.message_assistant("done"))
    end)
    values_options = AgentOptions(values_model;
        on_stream = part -> throw(values_sentinel))
    error = try
        run_agent(Agent(values_options), Session("stream-values"), "go")
        nothing
    catch caught
        caught
    end
    @test error === values_sentinel
    @test values_calls[] == 0
end

@testset "PraxoCore candidate stream delivery and precedence" begin
    model = CandModel((request, call) -> call == 1 ?
        Response(CandModels.message_assistant("", [
            ToolCall("c1", "echo", Dict{String,Any}("text" => "hi")),
        ])) :
        Response(CandModels.message_assistant("final")))
    registry = ToolRegistry()
    PraxoCore.AgentRuntime.register!(registry,
        FuncTool("echo", "Echo", arguments ->
            Dict{String,Any}("ok" => true, "text" => arguments["text"])))
    parts = StreamPart[]
    base = AgentOptions(model; on_stream = part -> push!(parts, part))
    base.policy = CandPolicy(true)
    base.tools = registry
    options = Candidate.Options(base; scope=["echo"])
    result = Candidate.run(Candidate.Runner(options), Session("candidate-stream"), "go")
    @test result.output == "final"
    @test [part.kind for part in parts] == [
        STREAM_VALUES, STREAM_MESSAGES, STREAM_TASKS, STREAM_TASKS,
        STREAM_UPDATES, STREAM_MESSAGES, STREAM_CHECKPOINT,
    ]
    @test parts[5].data == Dict{String,Any}("messages" => 3, "tool" => "echo")
    @test parts[end].step == 2
    @test parts[end].data.output == "final"

    native = ErrorException("stream failed")
    failure_calls = Ref(0)
    failing_model = CandModel((request, call) -> begin
        failure_calls[] += 1
        Response(CandModels.message_assistant("done"))
    end)
    failing_base = AgentOptions(failing_model;
        on_stream = part -> throw(native))
    failing_base.policy = CandPolicy(true)
    failing_options = Candidate.Options(failing_base; scope=String[])
    failure = try
        Candidate.run(Candidate.Runner(failing_options),
                      Session("candidate-stream-fail"), "go")
        nothing
    catch caught
        caught
    end
    @test failure isa Candidate.ExecutionFailure
    @test failure.code == "STREAM_DELIVERY_FAILED"
    @test failure.operation == "stream.deliver"
    @test failure.cause === native
    @test failure_calls[] == 0

    updates_native = ErrorException("update stream failed")
    updates_model = CandModel((request, call) -> call == 1 ?
        Response(CandModels.message_assistant("", [
            ToolCall("c1", "echo", Dict{String,Any}("text" => "hi")),
        ])) :
        Response(CandModels.message_assistant("done")))
    updates_base = AgentOptions(updates_model; on_stream = part -> begin
        part.kind == STREAM_UPDATES && throw(updates_native)
    end)
    updates_base.policy = CandPolicy(true)
    updates_base.tools = registry
    updates_options = Candidate.Options(updates_base; scope=["echo"])
    updates_failure = try
        Candidate.run(Candidate.Runner(updates_options),
                      Session("candidate-update-fail"), "go")
        nothing
    catch caught
        caught
    end
    @test updates_failure isa Candidate.ExecutionFailure
    @test updates_failure.code == "STREAM_DELIVERY_FAILED"
    @test updates_failure.operation == "stream.deliver"
    @test updates_failure.cause === updates_native

    tool_native = ErrorException("tool failed")
    stream_native = ErrorException("late stream failure")
    precedence_registry = ToolRegistry()
    PraxoCore.AgentRuntime.register!(precedence_registry,
        FuncTool("fail", "Fail", arguments -> throw(tool_native)))
    PraxoCore.AgentRuntime.register!(precedence_registry,
        FuncTool("ok", "Ok", arguments -> "ok-result"))
    precedence_model = CandModel((request, call) -> call == 1 ?
        Response(CandModels.message_assistant("", [
            ToolCall("one", "fail", Dict{String,Any}()),
            ToolCall("two", "ok", Dict{String,Any}()),
        ])) :
        Response(CandModels.message_assistant("done")))
    precedence_base = AgentOptions(precedence_model;
        on_stream = part -> begin
            part.kind == STREAM_TASKS && part.data["status"] == "end" &&
                part.data["name"] == "ok" && throw(stream_native)
        end)
    precedence_base.policy = CandPolicy(true)
    precedence_base.tools = precedence_registry
    precedence_options = Candidate.Options(precedence_base; scope=["fail", "ok"])
    precedence = try
        Candidate.run(Candidate.Runner(precedence_options),
                      Session("candidate-stream-precedence"), "go")
        nothing
    catch caught
        caught
    end
    @test precedence isa Candidate.ExecutionFailure
    @test precedence.code == "TOOL_INVOCATION_FAILED"
    @test precedence.operation == "tool.invoke"
    @test precedence.cause === tool_native
end
