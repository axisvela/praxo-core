mutable struct CorrelationPolicy <: AbstractPolicy
    seen::Vector{Any}
end

function PraxoCore.AgentRuntime.authorize(policy::CorrelationPolicy, action::Action)
    push!(policy.seen, current_correlation())
    Decision(true, "")
end

mutable struct CorrelationMiddleware <: AbstractMiddleware
    seen::Vector{Any}
end

function PraxoCore.Middleware.before_run!(middleware::CorrelationMiddleware, state)
    push!(middleware.seen, current_correlation())
end

function PraxoCore.Middleware.before_tool!(middleware::CorrelationMiddleware,
                                           context::ToolCallContext)
    push!(middleware.seen, current_correlation())
end

@testset "PraxoCore execution correlation" begin
    @test current_correlation() === nothing
    child_seen = Ref{Any}(nothing)
    child_model = CandModel((request, call) -> begin
        child_seen[] = current_correlation()
        Response(CandModels.message_assistant("child"))
    end)
    child_agent = Agent(AgentOptions(child_model))
    parent_seen = Ref{Any}(nothing)
    parent_after = Ref{Any}(nothing)
    tool_seen = Any[]
    parent_model = CandModel((request, call) -> begin
        if call == 1
            parent_seen[] = current_correlation()
            run_agent(child_agent, Session("child-session"), "child")
            parent_after[] = current_correlation()
            return Response(CandModels.message_assistant("", [
                ToolCall("c1", "echo", Dict{String,Any}()),
            ]))
        end
        Response(CandModels.message_assistant("done"))
    end)
    registry = ToolRegistry()
    register!(registry, FuncTool("echo", "Echo", arguments -> begin
        push!(tool_seen, current_correlation())
        arguments
    end))
    policy = CorrelationPolicy(Any[])
    middleware = CorrelationMiddleware(Any[])
    options = AgentOptions(parent_model)
    options.tools = registry
    options.policy = policy
    push!(options.middleware, middleware)
    result = run_agent(Agent(options), Session("parent-session"), "go")
    @test current_correlation() === nothing
    parent_correlation = parent_seen[]
    @test parent_correlation !== nothing
    @test parent_correlation.run_id == result.run_id
    @test parent_correlation.root_run_id == result.run_id
    @test parent_correlation.parent_run_id == ""
    @test parent_correlation.session_id == "parent-session"
    @test parent_after[] == parent_correlation
    @test !isempty(policy.seen) && all(item -> item == parent_correlation, policy.seen)
    @test length(middleware.seen) == 2 &&
          all(item -> item == parent_correlation, middleware.seen)
    @test !isempty(tool_seen) && all(item -> item == parent_correlation, tool_seen)
    child_correlation = child_seen[]
    @test child_correlation !== nothing
    @test child_correlation.run_id != parent_correlation.run_id
    @test child_correlation.root_run_id == parent_correlation.run_id
    @test child_correlation.parent_run_id == parent_correlation.run_id
    @test child_correlation.session_id == "child-session"

    error_seen = Ref{Any}(nothing)
    failing_model = CandModel((request, call) -> begin
        error_seen[] = current_correlation()
        throw(PraxoError("MODEL_ERROR", "boom"))
    end)
    failed = try
        run_agent(Agent(AgentOptions(failing_model)), Session("error-session"), "go")
        nothing
    catch caught
        caught
    end
    @test failed isa PraxoError && failed.code == "MODEL_ERROR"
    @test error_seen[] !== nothing
    @test current_correlation() === nothing

    started_a = Channel{Nothing}(1)
    started_b = Channel{Nothing}(1)
    release = Channel{Nothing}(2)
    seen_a = Ref{Any}(nothing)
    seen_b = Ref{Any}(nothing)
    model_a = CandModel((request, call) -> begin
        seen_a[] = current_correlation()
        put!(started_a, nothing)
        take!(release)
        Response(CandModels.message_assistant("a"))
    end)
    model_b = CandModel((request, call) -> begin
        seen_b[] = current_correlation()
        put!(started_b, nothing)
        take!(release)
        Response(CandModels.message_assistant("b"))
    end)
    task_a = @async run_agent(Agent(AgentOptions(model_a)), Session("session-a"), "go")
    take!(started_a)
    task_b = @async run_agent(Agent(AgentOptions(model_b)), Session("session-b"), "go")
    take!(started_b)
    put!(release, nothing)
    put!(release, nothing)
    result_a = fetch(task_a)
    result_b = fetch(task_b)
    @test result_a.run_id != result_b.run_id
    @test seen_a[] !== nothing && seen_b[] !== nothing
    @test seen_a[].run_id != seen_b[].run_id
    @test seen_a[].session_id == "session-a"
    @test seen_b[].session_id == "session-b"
    @test seen_a[].root_run_id == seen_a[].run_id
    @test seen_b[].root_run_id == seen_b[].run_id
    @test current_correlation() === nothing
end

@testset "PraxoCore candidate execution correlation" begin
    @test current_correlation() === nothing
    model_seen = Any[]
    tool_seen = Any[]
    model = CandModel((request, call) -> begin
        push!(model_seen, current_correlation())
        if call == 1
            return Response(CandModels.message_assistant("", [
                ToolCall("c1", "echo", Dict{String,Any}()),
            ]))
        end
        Response(CandModels.message_assistant("done"))
    end)
    registry = ToolRegistry()
    register!(registry, FuncTool("echo", "Echo", arguments -> begin
        push!(tool_seen, current_correlation())
        arguments
    end))
    policy = CorrelationPolicy(Any[])
    middleware = CorrelationMiddleware(Any[])
    options = cand_options(model; policy=policy, scope=["echo"], tools=registry)
    push!(options.base.middleware, middleware)
    result = Candidate.run(Candidate.Runner(options), Session("candidate-session"), "go")
    @test current_correlation() === nothing
    expected = ExecutionCorrelation(result.run_id, result.run_id, "",
                                    "candidate-session")
    @test !isempty(model_seen) && all(item -> item == expected, model_seen)
    @test !isempty(policy.seen) && all(item -> item == expected, policy.seen)
    @test length(middleware.seen) == 2 &&
          all(item -> item == expected, middleware.seen)
    @test length(tool_seen) == 1 && all(item -> item == expected, tool_seen)

    child_seen = Ref{Any}(nothing)
    child_model = CandModel((request, call) -> begin
        child_seen[] = current_correlation()
        Response(CandModels.message_assistant("child"))
    end)
    child_options = cand_options(child_model; allow_no_policy=true,
                                 scope=String[])
    parent_before = Ref{Any}(nothing)
    parent_after = Ref{Any}(nothing)
    child_result = Ref{Any}(nothing)
    parent_model = CandModel((request, call) -> begin
        parent_before[] = current_correlation()
        child_result[] = Candidate.run(Candidate.Runner(child_options),
                                       Session("child-session"), "child")
        parent_after[] = current_correlation()
        Response(CandModels.message_assistant("parent"))
    end)
    parent_options = cand_options(parent_model; allow_no_policy=true,
                                  scope=String[])
    parent_result = Candidate.run(Candidate.Runner(parent_options),
                                  Session("parent-session"), "parent")
    @test current_correlation() === nothing
    parent_correlation = parent_before[]
    @test parent_correlation !== nothing
    @test parent_correlation.run_id == parent_result.run_id
    @test parent_correlation.root_run_id == parent_result.run_id
    @test parent_correlation.parent_run_id == ""
    @test parent_correlation.session_id == "parent-session"
    @test parent_after[] == parent_correlation
    child_correlation = child_seen[]
    @test child_correlation !== nothing
    @test child_correlation.run_id == child_result[].run_id
    @test child_correlation.run_id != parent_result.run_id
    @test child_correlation.root_run_id == parent_result.run_id
    @test child_correlation.parent_run_id == parent_result.run_id
    @test child_correlation.session_id == "child-session"

    error_seen = Ref{Any}(nothing)
    failing_model = CandModel((request, call) -> begin
        error_seen[] = current_correlation()
        throw(ErrorException("boom"))
    end)
    failing_options = cand_options(failing_model; allow_no_policy=true,
                                   scope=String[])
    failure = try
        Candidate.run(Candidate.Runner(failing_options),
                      Session("error-session"), "go")
        nothing
    catch caught
        caught
    end
    @test failure isa Candidate.ExecutionFailure
    @test error_seen[] !== nothing
    @test current_correlation() === nothing
end
