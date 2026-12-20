mutable struct ExecToolMiddleware <: AbstractMiddleware
    transform::Function
end

function PraxoCore.Middleware.before_tool!(middleware::ExecToolMiddleware,
                                           context::ToolCallContext)
    middleware.transform(context)
end

function last_assistant_with_tools(messages)
    assistant = nothing
    for message in messages
        if message.role == Roles.ASSISTANT && !isempty(message.tool_calls)
            assistant = message
        end
    end
    assistant
end

function tool_messages(messages)
    [message for message in messages if message.role == Roles.TOOL]
end

@testset "EXEC-01 effective call history" begin
    registry = ToolRegistry()
    original_calls = Ref(0)
    replacement_calls = Ref(0)
    untouched_calls = Ref(0)
    replacement_args = Ref{Any}(nothing)
    PraxoCore.AgentRuntime.register!(registry,
        FuncTool("echo", "", arguments -> (original_calls[] += 1; "original")))
    PraxoCore.AgentRuntime.register!(registry,
        FuncTool("replacement", "", arguments -> (replacement_calls[] += 1;
                                                  replacement_args[] = arguments;
                                                  "replacement")))
    PraxoCore.AgentRuntime.register!(registry,
        FuncTool("other", "", arguments -> (untouched_calls[] += 1; arguments)))
    proposal = CandModels.message_assistant("tool proposal", [
        ToolCall("c1", "echo", Dict{String,Any}("text" => "original")),
        ToolCall("c2", "other", Dict{String,Any}("value" => "untouched")),
    ])
    captured = Ref{Any}(nothing)
    model = CandModel((request, call) -> begin
        call == 1 && return Response(proposal)
        captured[] = request
        Response(CandModels.message_assistant("final"))
    end)
    options = cand_options(model; policy=CandPolicy(true), tools=registry,
                           scope=["echo", "replacement", "other"])
    push!(options.base.middleware, ExecToolMiddleware(context -> begin
        if context.call.id == "c1"
            context.call.id = "replacement-id"
            context.call.name = "replacement"
            context.call.arguments = Dict{String,Any}("text" => "edited")
        end
    end))
    result = cand_run(options)
    @test result.output == "final"
    @test original_calls[] == 0
    @test replacement_calls[] == 1
    @test untouched_calls[] == 1
    @test replacement_args[]["text"] == "edited"
    @test proposal.tool_calls[1].id == "c1"
    @test proposal.tool_calls[1].name == "echo"
    @test proposal.tool_calls[1].arguments["text"] == "original"
    assistant = last_assistant_with_tools(captured[].messages)
    @test [call.id for call in assistant.tool_calls] == ["replacement-id", "c2"]
    @test [call.name for call in assistant.tool_calls] == ["replacement", "other"]
    @test assistant.tool_calls[1].arguments["text"] == "edited"
    @test [message.tool_id for message in tool_messages(captured[].messages)] ==
          ["replacement-id", "c2"]
end

@testset "EXEC-01 HITL edit history" begin
    registry = ToolRegistry()
    invoked = Ref{Any}(nothing)
    PraxoCore.AgentRuntime.register!(registry,
        FuncTool("echo", "", arguments -> (invoked[] = arguments; "hitl")))
    proposal = CandModels.message_assistant("proposal", [
        ToolCall("c1", "echo", Dict{String,Any}("text" => "original")),
    ])
    captured = Ref{Any}(nothing)
    model = CandModel((request, call) -> begin
        call == 1 && return Response(proposal)
        captured[] = request
        Response(CandModels.message_assistant("final"))
    end)
    options = cand_options(model; policy=CandPolicy(true), tools=registry,
                           scope=["echo"])
    options.base.interrupt_on = Set(["echo"])
    options.base.on_interrupt_decision = _ -> InterruptDecision(INTERRUPT_EDIT;
        arguments=Dict{String,Any}("text" => "approved"))
    result = cand_run(options)
    @test result.output == "final"
    @test invoked[]["text"] == "approved"
    @test proposal.tool_calls[1].arguments["text"] == "original"
    assistant = last_assistant_with_tools(captured[].messages)
    @test assistant.tool_calls[1].id == "c1"
    @test assistant.tool_calls[1].name == "echo"
    @test assistant.tool_calls[1].arguments["text"] == "approved"
    tool = tool_messages(captured[].messages)
    @test length(tool) == 1
    @test tool[1].tool_id == "c1"
end

@testset "EXEC-02 model middleware ordering" begin
    order = String[]
    entry(name) = next -> function (request)
        push!(order, name)
        next(request)
    end
    model = CandStreamModel(
        (request, call) -> Response(CandModels.message_assistant("non-stream")),
        on_delta -> (on_delta("delta");
                     Response(CandModels.message_assistant("streamed"))))
    plain = cand_options(model; policy=CandPolicy(true), scope=String[])
    push!(plain.base.model_middleware, entry("first"), entry("second"))
    @test cand_run(plain).output == "non-stream"
    @test order == ["first", "second"]
    empty!(order)
    streaming = cand_options(model; policy=CandPolicy(true), scope=String[])
    push!(streaming.base.model_middleware, entry("first"), entry("second"))
    streaming.base.on_delta = delta -> nothing
    @test cand_run(streaming).output == "streamed"
    @test order == ["first", "second"]
end

@testset "EXEC-03 batch outcome observation" begin
    native = ErrorException("tool failed")
    fail_calls = Ref(0)
    ok_calls = Ref(0)
    registry = ToolRegistry()
    PraxoCore.AgentRuntime.register!(registry,
        FuncTool("fail", "", arguments -> (fail_calls[] += 1; throw(native))))
    PraxoCore.AgentRuntime.register!(registry,
        FuncTool("ok", "", arguments -> (ok_calls[] += 1; "ok-result")))
    model = CandModel((request, call) -> call == 1 ?
        Response(CandModels.message_assistant("", [
            ToolCall("one", "fail", Dict{String,Any}()),
            ToolCall("two", "ok", Dict{String,Any}()),
        ])) :
        Response(CandModels.message_assistant("done")))
    observed = NamedTuple[]
    options = cand_options(model; policy=CandPolicy(true), tools=registry,
                           scope=["fail", "ok"])
    options.on_tool_result = (call, value, error) ->
        push!(observed, (name=call.name, value=value, error=error))
    error = candidate_failure("TOOL_INVOCATION_FAILED", "tool.invoke",
        () -> cand_run(options))
    @test error.cause === native
    @test fail_calls[] == 1
    @test ok_calls[] == 1
    @test length(observed) == 2
    @test observed[1].name == "fail"
    @test observed[1].error !== nothing
    @test observed[2].name == "ok"
    @test observed[2].value == "ok-result"
    @test observed[2].error === nothing
end

@testset "EXEC-04 cancellation commit ordering" begin
    cancelled = Ref(false)
    events = String[]
    sink = CandSink(on_event = event -> push!(events, event.type))
    options = cand_options(cand_static("done"); policy=CandPolicy(true),
                           scope=String[], events=sink)
    options.cancellation = () -> cancelled[]
    push!(options.base.middleware,
          CandMiddleware(after = (result, error) -> (cancelled[] = true)))
    candidate_failure("AGENT_CANCELLED", "run.execute", () -> cand_run(options))
    @test events == ["run.started", "run.failed"]
    @test count(event -> event in ("run.completed", "run.failed"), events) == 1

    cancelled[] = false
    committed = String[]
    committed_sink = CandSink(on_event = event -> begin
        push!(committed, event.type)
        event.type == "run.completed" && (cancelled[] = true)
    end)
    committed_options = cand_options(cand_static("done"); policy=CandPolicy(true),
                                     scope=String[], events=committed_sink)
    committed_options.cancellation = () -> cancelled[]
    @test cand_run(committed_options).output == "done"
    @test committed == ["run.started", "run.completed"]
    @test count(event -> event in ("run.completed", "run.failed"), committed) == 1

    token = Candidate.Cancellation()
    token_events = String[]
    token_sink = CandSink(on_event = event -> push!(token_events, event.type))
    token_options = cand_options(cand_static("done"); policy=CandPolicy(true),
                                 scope=String[], events=token_sink)
    token_options.cancellation = token
    push!(token_options.base.middleware,
          CandMiddleware(after = (result, error) -> Candidate.request!(token)))
    candidate_failure("AGENT_CANCELLED", "run.execute", () -> cand_run(token_options))
    @test token_events == ["run.started", "run.failed"]
    @test Candidate.is_requested(token)
    @test !Candidate.is_committed(token)

    committed_token = Candidate.Cancellation()
    committed_events = String[]
    committed_token_sink = CandSink(on_event = event -> begin
        push!(committed_events, event.type)
        event.type == "run.completed" && Candidate.request!(committed_token)
    end)
    committed_token_options = cand_options(cand_static("done");
        policy=CandPolicy(true), scope=String[], events=committed_token_sink)
    committed_token_options.cancellation = committed_token
    @test cand_run(committed_token_options).output == "done"
    @test committed_events == ["run.started", "run.completed"]
    @test Candidate.is_committed(committed_token)
    @test !Candidate.is_requested(committed_token)
end

@testset "Cancellation stream projection" begin
    cancelled = Ref(false)
    parts = StreamPart[]
    events = String[]
    order = Symbol[]
    sink = CandSink(on_event = event -> begin
        push!(events, event.type)
        event.type == "run.completed" && push!(order, :completed)
        event.type == "run.failed" && push!(order, :failed)
    end)
    options = cand_options(cand_static("done"); policy=CandPolicy(true),
                           scope=String[], events=sink)
    options.base.on_stream = part -> begin
        push!(parts, part)
        if part.kind == STREAM_VALUES && part.step == 0 &&
           part.data isa Dict &&
           get(part.data, "status", nothing) == "cancelled"
            push!(order, :projection)
        end
    end
    options.cancellation = () -> cancelled[]
    push!(options.base.middleware,
          CandMiddleware(after = (result, error) -> (cancelled[] = true)))
    candidate_failure("AGENT_CANCELLED", "run.execute", () -> cand_run(options))
    projections = [part for part in parts if part.kind == STREAM_VALUES &&
        part.step == 0 && part.data isa Dict &&
        get(part.data, "status", nothing) == "cancelled"]
    @test length(projections) == 1
    @test projections[1].data == Dict{String,Any}("status" => "cancelled",
        "reason" => "AGENT_CANCELLED")
    @test events == ["run.started", "run.failed"]
    @test count(event -> event in ("run.completed", "run.failed"), events) == 1
    @test findfirst(==(:projection), order) < findfirst(==(:failed), order)

    late_cancel = Ref(false)
    attempts = Ref(0)
    failing_events = String[]
    failing_sink = CandSink(on_event = event -> push!(failing_events, event.type))
    failing_options = cand_options(cand_static("done"); policy=CandPolicy(true),
                                   scope=String[], events=failing_sink)
    failing_options.base.on_stream = part -> begin
        if part.kind == STREAM_VALUES && part.step == 0 &&
           part.data isa Dict &&
           get(part.data, "status", nothing) == "cancelled"
            attempts[] += 1
            error("projection stream failed")
        end
    end
    failing_options.cancellation = () -> late_cancel[]
    push!(failing_options.base.middleware,
          CandMiddleware(after = (result, error) -> (late_cancel[] = true)))
    error = candidate_failure("AGENT_CANCELLED", "run.execute",
                              () -> cand_run(failing_options))
    @test attempts[] == 1
    @test error.code == "AGENT_CANCELLED"
    @test error.operation == "run.execute"
    @test failing_events == ["run.started", "run.failed"]
    @test count(event -> event in ("run.completed", "run.failed"),
                failing_events) == 1

    committed_cancel = Ref(false)
    committed_parts = StreamPart[]
    committed_events = String[]
    committed_sink = CandSink(on_event = event -> begin
        push!(committed_events, event.type)
        event.type == "run.completed" && (committed_cancel[] = true)
    end)
    committed_options = cand_options(cand_static("done");
                                     policy=CandPolicy(true), scope=String[],
                                     events=committed_sink)
    committed_options.base.on_stream = part -> push!(committed_parts, part)
    committed_options.cancellation = () -> committed_cancel[]
    @test cand_run(committed_options).output == "done"
    @test committed_events == ["run.started", "run.completed"]
    @test isempty([part for part in committed_parts if
        part.kind == STREAM_VALUES && part.step == 0 &&
        part.data isa Dict &&
        get(part.data, "status", nothing) == "cancelled"])
end

@testset "EXEC-05 primary error precedence" begin
    native = ErrorException("tool failed")
    registry = ToolRegistry()
    PraxoCore.AgentRuntime.register!(registry,
        FuncTool("boom", "", arguments -> throw(native)))
    model = CandModel((request, call) -> call == 1 ?
        Response(CandModels.message_assistant("", [
            ToolCall("one", "boom", Dict{String,Any}()),
        ])) :
        Response(CandModels.message_assistant("done")))
    sink = CandSink(on_event = event ->
        event.type == "run.failed" && error("report failed"))
    options = cand_options(model; policy=CandPolicy(true), tools=registry,
                           scope=["boom"], events=sink)
    push!(options.base.middleware,
          CandMiddleware(after = (result, error) -> error("cleanup failed")))
    error = candidate_failure("TOOL_INVOCATION_FAILED", "tool.invoke",
        () -> cand_run(options))
    @test error.cause === native
end

@testset "EXEC-06 completion delivery" begin
    native = ErrorException("delivery failed")
    events = String[]
    sink = CandSink(on_event = event -> begin
        push!(events, event.type)
        event.type == "run.completed" && throw(native)
    end)
    options = cand_options(cand_static("done"); policy=CandPolicy(true),
                           scope=String[], events=sink)
    error = candidate_failure("SINK_DELIVERY_FAILED", "sink.emit",
        () -> cand_run(options))
    @test error.cause === native
    @test events == ["run.started", "run.completed"]
    @test count(event -> event in ("run.completed", "run.failed"), events) == 1
end

@testset "ERR-03 effect certainty" begin
    unknown = Candidate.effects(code="AGENT_CANCELLED")
    @test unknown.effect_certainty == "unknown"
    @test unknown.retry_authorized == false
    deadline = Candidate.effects(code="AGENT_DEADLINE_EXCEEDED")
    @test deadline.effect_certainty == "unknown"
    @test Candidate.effects(code="MODEL_HTTP").effect_certainty == "unknown"
    committed = Candidate.effects(effect_verified=true)
    @test committed.effect_certainty == "committed"
    @test committed.retry_authorized == false
    no_effect = Candidate.effects(pre_effect_verified=true)
    @test no_effect.effect_certainty == "no-effect"
    @test no_effect.retry_authorized == false
    retry = Candidate.effects(effect_verified=true, retry_safe=true)
    @test retry.retry_authorized == true
    @test Candidate.effects(retry_safe=true).retry_authorized == false
    @test_throws ArgumentError Candidate.effects(effect_verified=true,
                                                 pre_effect_verified=true)
    result = Candidate.outcome(execution_state="failed", reason_code="AGENT_CANCELLED")
    @test result.execution_state == "failed"
    @test result.reason_code == "AGENT_CANCELLED"
    @test result.effect_certainty == "unknown"
    @test result.retry_authorized == false
    @test Set(Candidate.EFFECT_CERTAINTIES) ==
          Set(["committed", "no-effect", "unknown"])
    @test Set(Candidate.EXECUTION_STATES) ==
          Set(["completed", "failed", "cancelled"])
    @test_throws ArgumentError Candidate.outcome(execution_state="unknown",
                                                 reason_code="X")
    @test_throws ArgumentError Candidate.outcome(execution_state="failed")
    failure = Candidate.ExecutionFailure("AGENT_CANCELLED", "lifecycle", "run.execute")
    @test Candidate.effect_certainty(failure) == "unknown"
    @test Candidate.retry_authorized(failure) == false
    committed_failure = Candidate.with_effect(failure, "committed"; retry_safe=true)
    @test Candidate.effect_certainty(committed_failure) == "committed"
    @test Candidate.retry_authorized(committed_failure) == true
end

@testset "OBS-01 bounded metric labels" begin
    labels = Candidate.metric_labels(code="AGENT_MAX_STEPS", category="resource",
                                     operation="run.execute")
    @test labels.code == "AGENT_MAX_STEPS"
    @test labels.category == "resource"
    @test labels.operation == "run.execute"
    @test Set(propertynames(labels)) == Set((:code, :category, :operation))
    from_dict = Candidate.metric_labels(Dict{String,Any}(
        "code" => "AGENT_MAX_STEPS", "category" => "resource",
        "operation" => "run.execute"))
    @test from_dict == labels
    for name in ["run_id", "session_id", "message", "tool_name", "url",
                 "arguments", "cause"]
        value = Dict{String,Any}("code" => "AGENT_MAX_STEPS",
                                 "category" => "resource",
                                 "operation" => "run.execute", name => "unbounded")
        @test_throws ArgumentError Candidate.metric_labels(value)
    end
    @test_throws ArgumentError Candidate.metric_labels(code="AGENT_MAX_STEPS",
        category="resource", operation="run.execute", run_id="run-1")
    @test_throws ArgumentError Candidate.metric_labels(code="AGENT_MAX_STEPS",
        category="governance", operation="run.execute")
    @test_throws ArgumentError Candidate.metric_labels(code="AGENT_MAX_STEPS",
        category="resource", operation="tool.invoke")
    @test_throws ArgumentError Candidate.metric_labels(code="NOT_A_CATALOG_CODE",
        category="internal", operation="run.execute")
    first = Candidate.metric_labels(
        Candidate.ExecutionFailure("TOOL_INVOCATION_FAILED", "tool", "tool.invoke"))
    second = Candidate.metric_labels(
        Candidate.ExecutionFailure("TOOL_INVOCATION_FAILED", "tool", "tool.invoke",
                                   ErrorException("run-123")))
    @test first == second
    @test !occursin("run-123", string(first))
end
