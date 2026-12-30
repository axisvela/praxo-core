struct StrictMalformedDecision
    allowed::Bool
    reason::String
end

struct LooseFunctionPolicy <: AbstractPolicy
    func::Function
end

PraxoCore.AgentRuntime.authorize(policy::LooseFunctionPolicy, action::Action) =
    policy.func(action)

struct StrictBeforeTool <: AbstractMiddleware
    transform::Function
end

function PraxoCore.Middleware.before_tool!(middleware::StrictBeforeTool,
                                           context::ToolCallContext)
    middleware.transform(context)
end

function strict_malformed()
    Any[
        nothing, false, true, 1, "false", :invalid, missing,
        Dict{String,Any}(), Any[],
        Dict{String,Any}("allowed" => true),
        Dict{String,Any}("allowed" => "false"),
        (allowed = true, reason = ""),
        (allowed = "false", reason = ""),
        StrictMalformedDecision(true, ""),
        ErrorException("not a decision"),
    ]
end

function strict_policy_code(f)
    try
        f()
        nothing
    catch caught
        caught
    end
end

function strict_fixture(policy, kind)
    model_calls = Ref(0)
    tool_calls = Ref(0)
    model = CandModel((request, call) -> begin
        model_calls[] += 1
        if call == 1
            Response(CandModels.message_assistant("",
                [ToolCall("c1", "echo", Dict{String,Any}())]))
        else
            Response(CandModels.message_assistant("done"))
        end
    end)
    registry = ToolRegistry()
    PraxoCore.AgentRuntime.register!(registry,
        FuncTool("echo", "echo", arguments -> (tool_calls[] += 1; "ok")))
    return model, registry, model_calls, tool_calls
end

@testset "Julia strict policy decisions" begin
    for decision in strict_malformed()
        for kind in ("model.generate", "tool.invoke")
            model, registry, model_calls, tool_calls = strict_fixture(decision, kind)
            options = AgentOptions(model)
            options.tools = registry
            options.policy = LooseFunctionPolicy(action ->
                action.kind == kind ? decision : Decision(true, ""))
            options.allowed_tools = ["echo"]
            error = strict_policy_code(() ->
                run_agent(Agent(options), Session("legacy-$kind"), "go"))
            @test error isa PraxoError
            @test error.code == "AGENT_POLICY_FAILED"
            @test tool_calls[] == 0
            @test model_calls[] == (kind == "model.generate" ? 0 : 1)
        end
    end

    for decision in strict_malformed()
        for kind in ("model.generate", "tool.invoke")
            _, registry, model_calls, tool_calls = strict_fixture(decision, kind)
            model = CandModel((request, call) -> begin
                model_calls[] += 1
                if call == 1
                    Response(CandModels.message_assistant("",
                        [ToolCall("c1", "echo", Dict{String,Any}())]))
                else
                    Response(CandModels.message_assistant("done"))
                end
            end)
            options = cand_options(model;
                policy = LooseFunctionPolicy(_ -> Decision(true, "")),
                scope = ["echo"], tools = registry)
            options.base.policy = LooseFunctionPolicy(action ->
                action.kind == kind ? decision : Decision(true, ""))
            error = candidate_failure("AGENT_POLICY_FAILED", "policy.authorize",
                () -> cand_run(options))
            @test error isa Candidate.ExecutionFailure
            @test tool_calls[] == 0
            @test model_calls[] == (kind == "model.generate" ? 0 : 1)
        end
    end

    model, registry, model_calls, tool_calls = strict_fixture(nothing, "model.generate")
    options = AgentOptions(model)
    options.tools = registry
    options.policy = LooseFunctionPolicy(_ -> Decision(false, "no"))
    error = strict_policy_code(() ->
        run_agent(Agent(options), Session("denied"), "go"))
    @test error isa PraxoError
    @test error.code == "AGENT_POLICY_DENIED"
    @test model_calls[] == 0 && tool_calls[] == 0

    native = ErrorException("policy backend unavailable")
    options = AgentOptions(CandModel((request, call) ->
        Response(CandModels.message_assistant("done"))))
    options.policy = LooseFunctionPolicy(_ -> throw(native))
    error = strict_policy_code(() ->
        run_agent(Agent(options), Session("exception"), "go"))
    @test error === native

    options.policy = Contract04.FunctionPolicy(_ -> StrictMalformedDecision(true, ""))
    error = strict_policy_code(() ->
        run_agent(Agent(options), Session("function-policy"), "go"))
    @test error isa PraxoError
    @test error.code == "AGENT_POLICY_FAILED"

    for edit in ("middleware", "hitl")
        model_calls = Ref(0)
        tool_calls = Ref(0)
        model = CandModel((request, call) -> begin
            model_calls[] += 1
            if call == 1
                Response(CandModels.message_assistant("",
                    [ToolCall("c1", "echo",
                        Dict{String,Any}("value" => "original"))]))
            else
                Response(CandModels.message_assistant("done"))
            end
        end)
        registry = ToolRegistry()
        PraxoCore.AgentRuntime.register!(registry,
            FuncTool("echo", "echo", arguments -> (tool_calls[] += 1; "ok")))
        policy = LooseFunctionPolicy(action ->
            action.kind == "tool.invoke" &&
                get(action.arguments, "value", "original") == "changed" ?
                StrictMalformedDecision(true, "") : Decision(true, ""))
        options = cand_options(model; policy = policy,
            scope = ["echo"], tools = registry)
        if edit == "middleware"
            push!(options.base.middleware, StrictBeforeTool(context -> begin
                context.call.arguments["value"] = "changed"
            end))
        else
            options.base.interrupt_on = Set(["echo"])
            options.base.on_interrupt_decision = _ -> InterruptDecision(
                INTERRUPT_EDIT; arguments = Dict{String,Any}("value" => "changed"))
        end
        candidate_failure("AGENT_POLICY_FAILED", "policy.authorize",
            () -> cand_run(options))
        @test tool_calls[] == 0
    end

    for edit in ("middleware", "hitl")
        model_calls = Ref(0)
        tool_calls = Ref(0)
        model = CandModel((request, call) -> begin
            model_calls[] += 1
            if call == 1
                Response(CandModels.message_assistant("",
                    [ToolCall("c1", "echo",
                        Dict{String,Any}("value" => "original"))]))
            else
                Response(CandModels.message_assistant("done"))
            end
        end)
        registry = ToolRegistry()
        PraxoCore.AgentRuntime.register!(registry,
            FuncTool("echo", "echo", arguments -> (tool_calls[] += 1; "ok")))
        policy = LooseFunctionPolicy(action ->
            action.kind == "tool.invoke" &&
                get(action.arguments, "value", "original") == "changed" ?
                StrictMalformedDecision(true, "") : Decision(true, ""))
        options = AgentOptions(model)
        options.tools = registry
        options.policy = policy
        options.allowed_tools = ["echo"]
        if edit == "middleware"
            push!(options.middleware, StrictBeforeTool(context -> begin
                context.call.arguments["value"] = "changed"
            end))
        else
            options.interrupt_on = Set(["echo"])
            options.on_interrupt_decision = _ -> InterruptDecision(
                INTERRUPT_EDIT; arguments = Dict{String,Any}("value" => "changed"))
        end
        error = strict_policy_code(() ->
            run_agent(Agent(options), Session("legacy-final-$edit"), "go"))
        @test error isa PraxoError
        @test error.code == "AGENT_POLICY_FAILED"
        @test tool_calls[] == 0
    end

    for malformed in strict_malformed(), final in (false, true)
        decision = Ref{Any}(Decision(true, ""))
        manager = Contract04.DelegationManager(
            max_depth = 1,
            limits = Dict{String,Any}(
                "childRuns" => 1, "modelCalls" => 1, "toolCalls" => 1),
            tools = ["echo"], delegable = ["echo"], ceiling = ["echo"],
            policies = Any[action -> decision[]])
        if final
            prepared = Contract04.reserve(manager, Contract04.root(manager),
                "toolCalls", "echo", Dict{String,Any}())
            @test prepared.outcome == "reserved"
            decision[] = malformed
            @test Contract04.dispatch(manager, prepared.reservation) ==
                  "policy-error"
        else
            decision[] = malformed
            @test Contract04.reserve(manager, Contract04.root(manager),
                "toolCalls", "echo", Dict{String,Any}()).outcome ==
                  "policy-error"
        end
        @test Contract04.effects(manager) == 0
    end

    read_calls = Ref(0)
    registry = Dict{String,PraxoCore.AgentRuntime.AbstractTool}(
        "read" => FuncTool("read", "read", args -> begin
            read_calls[] += 1
            "read"
        end),
    )
    manager = spec04_delegation_manager(; registry = registry,
        policies = Any[action -> action.kind == "tool.invoke" ?
            (allowed = true, reason = "") : Decision(true, "")])
    task = Contract04.launch_agent(manager, Contract04.root(manager),
        spec04_loop_model("read"), Session("malformed-inherited"), "go";
        tools = String["read"])
    outcome = Contract04.await_task(task)
    @test outcome.state == :failed
    @test spec04_error_code(outcome.error) == "AGENT_POLICY_FAILED"
    @test read_calls[] == 0
end
