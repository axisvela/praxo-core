const Candidate = PraxoCore.Candidate
const CandModels = PraxoCore.Models

mutable struct CandModel <: AbstractModel
    responder::Function
    calls::Int
end

CandModel(responder) = CandModel(responder, 0)

function PraxoCore.AgentRuntime.generate(model::CandModel, request::Request)
    model.calls += 1
    model.responder(request, model.calls)
end

mutable struct CandStreamModel <: AbstractModel
    responder::Function
    on_stream::Function
    calls::Int
end

CandStreamModel(responder, on_stream) = CandStreamModel(responder, on_stream, 0)

function PraxoCore.AgentRuntime.generate(model::CandStreamModel, request::Request)
    model.calls += 1
    model.responder(request, model.calls)
end

function PraxoCore.AgentRuntime.generate_stream(model::CandStreamModel,
                                                request::Request,
                                                on_delta::Function)
    model.on_stream(on_delta)
end

mutable struct CandPolicy <: AbstractPolicy
    allow::Bool
    failure::Union{Nothing,Any}
    calls::Int
end

CandPolicy(allow::Bool=true; failure=nothing) = CandPolicy(allow, failure, 0)

function PraxoCore.AgentRuntime.authorize(policy::CandPolicy, action::Action)
    policy.calls += 1
    policy.failure === nothing || throw(policy.failure)
    Decision(policy.allow, policy.allow ? "" : "denied")
end

mutable struct CandMiddleware <: AbstractMiddleware
    before::Union{Nothing,Function}
    after::Union{Nothing,Function}
end

CandMiddleware(; before=nothing, after=nothing) = CandMiddleware(before, after)

function PraxoCore.Middleware.before_run!(middleware::CandMiddleware, state)
    middleware.before === nothing || middleware.before(state)
end

function PraxoCore.Middleware.after_run!(middleware::CandMiddleware, result, error)
    middleware.after === nothing || middleware.after(result, error)
end

mutable struct CandSink <: AbstractSink
    events::Vector{Event}
    on_event::Union{Nothing,Function}
end

CandSink(; on_event=nothing) = CandSink(Event[], on_event)

function PraxoCore.Runtime.emit(sink::CandSink, event::Event)
    push!(sink.events, event)
    sink.on_event === nothing || sink.on_event(event)
end

struct CandSpoofError <: Exception
    code::String
end

function cand_options(model; policy=nothing, scope=nothing, allow_no_policy::Bool=false,
                      allow_all_tools::Bool=false, tools=nothing, events=nothing,
                      require_policy::Bool=false, require_tool_scope::Bool=false,
                      deadline_ms=nothing, outcome_ledger=nothing)
    base = AgentOptions(model; require_policy=require_policy,
                        require_tool_scope=require_tool_scope,
                        deadline_ms=deadline_ms, outcome_ledger=outcome_ledger)
    base.policy = policy
    base.tools = tools
    base.events = events
    Candidate.Options(base; scope=scope, allow_no_policy=allow_no_policy,
                      allow_all_tools=allow_all_tools)
end

cand_run(options) = Candidate.run(Candidate.Runner(options), Session("candidate"), "go")

cand_static(text) =
    CandModel((request, call) -> Response(CandModels.message_assistant(text)))

function cand_tool_model(name::String="echo")
    CandModel((request, call) -> call == 1 ?
        Response(CandModels.message_assistant("", [ToolCall("c1", name, Dict{String,Any}())])) :
        Response(CandModels.message_assistant("done")))
end

function candidate_failure(code::String, operation::Union{Nothing,String}, f)
    try
        f()
    catch error
        @test error isa Candidate.ExecutionFailure
        @test error.code == code
        operation === nothing || @test error.operation == operation
        return error
    end
    error("expected candidate failure $(code)")
end

include("candidate_metadata.jl")

@testset "Julia candidate governance" begin
    accessed = Ref(0)
    guarded = CandModel((request, call) -> begin
        accessed[] += 1
        Response(CandModels.message_assistant("done"))
    end)
    before_calls = Ref(0)
    sink = CandSink()
    options = cand_options(guarded; events=sink)
    push!(options.base.middleware,
          CandMiddleware(before = state -> (before_calls[] += 1;
                                            error("validation must precede callbacks"))))
    runner = Candidate.Runner(options)
    candidate_failure("AGENT_POLICY_REQUIRED", "run.validate",
        () -> Candidate.run(runner, Session("candidate"), "go"))
    @test accessed[] == 0
    @test isempty(sink.events)
    @test before_calls[] == 0

    options.allow_no_policy = true
    candidate_failure("AGENT_TOOL_SCOPE_REQUIRED", "run.validate",
        () -> Candidate.run(runner, Session("candidate"), "go"))
    @test accessed[] == 0

    options.allow_no_policy = false
    options.allow_all_tools = true
    candidate_failure("AGENT_POLICY_REQUIRED", "run.validate",
        () -> Candidate.run(runner, Session("candidate"), "go"))
    @test accessed[] == 0

    options.base.events = nothing
    empty!(options.base.middleware)
    options.allow_no_policy = true
    @test Candidate.run(runner, Session("candidate"), "go").output == "done"

    options.scope = String[]
    candidate_failure("AGENT_INVALID_OPTIONS", "run.validate",
        () -> Candidate.run(runner, Session("candidate"), "go"))

    options.allow_all_tools = false
    options.allow_no_policy = true
    options.scope = [""]
    candidate_failure("AGENT_INVALID_OPTIONS", "run.validate",
        () -> Candidate.run(runner, Session("candidate"), "go"))

    options.scope = nothing
    options.base.require_policy = true
    candidate_failure("AGENT_POLICY_REQUIRED", "run.validate",
        () -> Candidate.run(runner, Session("candidate"), "go"))

    options.base.require_policy = false
    options.allow_all_tools = true
    options.base.require_tool_scope = true
    candidate_failure("AGENT_TOOL_SCOPE_REQUIRED", "run.validate",
        () -> Candidate.run(runner, Session("candidate"), "go"))
end

@testset "Julia candidate scope" begin
    calls = Ref(0)
    registry = ToolRegistry()
    PraxoCore.AgentRuntime.register!(registry,
        FuncTool("echo", "Echo", arguments -> (calls[] += 1;
                                               Dict{String,Any}("ok" => true))))
    policy = CandPolicy(true)

    empty_scope = cand_options(cand_tool_model("echo"); policy=policy,
                               scope=String[], tools=registry)
    candidate_failure("AGENT_TOOL_NOT_ALLOWED", "tool.authorize",
        () -> cand_run(empty_scope))
    @test calls[] == 0

    captured = Ref{Any}(nothing)
    advertised = CandModel((request, call) -> begin
        captured[] = request.tools
        Response(CandModels.message_assistant("done"))
    end)
    empty_advertise = cand_options(advertised; policy=policy, scope=String[],
                                   tools=registry)
    @test cand_run(empty_advertise).output == "done"
    @test isempty(captured[])

    required_empty = cand_options(cand_static("done"); policy=policy,
                                  scope=String[], require_tool_scope=true)
    @test cand_run(required_empty).output == "done"

    denied = cand_options(cand_tool_model("echo"); policy=CandPolicy(false),
                          allow_all_tools=true, tools=registry)
    candidate_failure("AGENT_POLICY_DENIED", "policy.authorize",
        () -> cand_run(denied))

    combined = cand_options(cand_static("done"); allow_no_policy=true,
                            allow_all_tools=true, tools=registry)
    @test cand_run(combined).output == "done"

    two_calls = CandModel((request, call) -> call == 1 ?
        Response(CandModels.message_assistant("", [
            ToolCall("a", "echo", Dict{String,Any}()),
            ToolCall("b", "echo", Dict{String,Any}()),
        ])) :
        Response(CandModels.message_assistant("done")))
    limited = cand_options(two_calls; allow_no_policy=true, allow_all_tools=true,
                           tools=registry)
    push!(limited.base.middleware, CallLimitMiddleware(0, 1))
    candidate_failure("AGENT_TOOL_CALL_LIMIT", "tool.invoke",
        () -> cand_run(limited))

    interrupts = cand_options(cand_tool_model("echo"); allow_no_policy=true,
                              allow_all_tools=true, tools=registry)
    interrupts.base.interrupt_on = Set(["echo"])
    candidate_failure("AGENT_INTERRUPT_UNHANDLED", "approval.decide",
        () -> cand_run(interrupts))
    interrupts.base.model = cand_tool_model("echo")
    interrupts.base.on_interrupt = interrupt -> false
    candidate_failure("AGENT_APPROVAL_DENIED", "approval.decide",
        () -> cand_run(interrupts))
    native = ErrorException("credential=hook")
    interrupts.base.model = cand_tool_model("echo")
    interrupts.base.on_interrupt = interrupt -> throw(native)
    error = candidate_failure("HOOK_FAILED", "hook.invoke",
        () -> cand_run(interrupts))
    @test error.cause === native
    interrupts.base.model = cand_tool_model("echo")
    interrupts.base.on_interrupt = nothing
    interrupts.base.on_interrupt_decision =
        interrupt -> InterruptDecision("invalid")
    candidate_failure("AGENT_INTERRUPT_DECISION_INVALID", "approval.decide",
        () -> cand_run(interrupts))

    steps = cand_options(cand_tool_model("echo"); policy=CandPolicy(true),
                         scope=["echo"], tools=registry)
    steps.base.max_steps = 1
    candidate_failure("AGENT_MAX_STEPS", "run.execute", () -> cand_run(steps))
end

@testset "Julia candidate snapshot" begin
    calls = Ref(0)
    registry = ToolRegistry()
    PraxoCore.AgentRuntime.register!(registry,
        FuncTool("echo", "", arguments -> (calls[] += 1; "echo")))
    options = cand_options(cand_tool_model("later"); policy=CandPolicy(true),
                           tools=registry)
    Candidate.all_registered_tools!(options)
    @test options.scope == ["echo"]
    PraxoCore.AgentRuntime.register!(registry,
        FuncTool("later", "", arguments -> (calls[] += 1; "later")))
    candidate_failure("AGENT_TOOL_NOT_ALLOWED", "tool.authorize",
        () -> cand_run(options))
    @test calls[] == 0

    later_calls = Ref(0)
    registry2 = ToolRegistry()
    PraxoCore.AgentRuntime.register!(registry2,
        FuncTool("echo", "", arguments -> (calls[] += 1; "echo")))
    PraxoCore.AgentRuntime.register!(registry2,
        FuncTool("later", "", arguments -> (later_calls[] += 1; "later")))
    fresh = cand_options(cand_tool_model("later"); policy=CandPolicy(true),
                         tools=registry2)
    Candidate.all_registered_tools!(fresh)
    @test cand_run(fresh).output == "done"
    @test later_calls[] == 1

    registry3 = ToolRegistry()
    empty = cand_options(cand_tool_model("later"); policy=CandPolicy(true),
                         tools=registry3)
    Candidate.all_registered_tools!(empty)
    @test isempty(empty.scope)
    PraxoCore.AgentRuntime.register!(registry3,
        FuncTool("later", "", arguments -> (later_calls[] += 1; "later")))
    candidate_failure("AGENT_TOOL_NOT_ALLOWED", "tool.authorize",
        () -> cand_run(empty))

    for all_at_assembly in (true, false)
        registry = ToolRegistry()
        PraxoCore.AgentRuntime.register!(registry,
            FuncTool("echo", "", arguments -> error("scope widened")))
        scoped = cand_options(cand_static("done"); allow_no_policy=true,
            scope=all_at_assembly ? nothing : String[],
            allow_all_tools=all_at_assembly, tools=registry)
        runner = Candidate.Runner(scoped)
        scoped.scope = nothing
        scoped.allow_all_tools = true
        PraxoCore.AgentRuntime.register!(registry,
            FuncTool("before", "", arguments -> error("late tool invoked")))
        scoped.base.model = cand_tool_model(all_at_assembly ? "before" : "echo")
        candidate_failure("AGENT_TOOL_NOT_ALLOWED", "tool.authorize",
            () -> Candidate.run(runner, Session("scope"), "go"))
        scoped.base.model = cand_static("done")
        @test Candidate.run(runner, Session("scope"), "go").output == "done"
        PraxoCore.AgentRuntime.register!(registry,
            FuncTool("between", "", arguments -> error("late tool invoked")))
        scoped.base.model = cand_tool_model("between")
        candidate_failure("AGENT_TOOL_NOT_ALLOWED", "tool.authorize",
            () -> Candidate.run(runner, Session("scope"), "go"))
        scoped.allow_all_tools = false
        scoped.scope = String[]
        scoped.base.model = cand_tool_model("echo")
        candidate_failure("AGENT_TOOL_NOT_ALLOWED", "tool.authorize",
            () -> Candidate.run(runner, Session("scope"), "go"))
    end
end

@testset "Julia candidate entry" begin
    options = cand_options(cand_static("ok"); policy=CandPolicy(true), scope=String[])
    runner = Candidate.Runner(options)
    options.base.policy = nothing
    candidate_failure("AGENT_POLICY_REQUIRED", "run.validate",
        () -> Candidate.run(runner, Session("candidate"), "go"))
    options.base.policy = CandPolicy(true)
    options.scope = nothing
    candidate_failure("AGENT_TOOL_SCOPE_REQUIRED", "run.validate",
        () -> Candidate.run(runner, Session("candidate"), "go"))

    tool_calls = Ref(0)
    replacement_calls = Ref(0)
    registry = ToolRegistry()
    PraxoCore.AgentRuntime.register!(registry,
        FuncTool("echo", "", arguments -> (tool_calls[] += 1; "original")))
    captured = Ref{Any}(nothing)
    model = CandModel((request, call) -> begin
        call == 1 && (captured[] = request)
        if call == 1
            Response(CandModels.message_assistant("",
                [ToolCall("c1", "echo", Dict{String,Any}())]))
        else
            Response(CandModels.message_assistant("done"))
        end
    end)
    policy = CandPolicy(true)
    frozen = cand_options(model; policy=policy, scope=["echo"], tools=registry)
    frozen.base.system_prompt = "original"
    frozen.base.tool_choice = "auto"
    frozen.base.response_format =
        Dict{String,Any}("nested" => Dict{String,Any}("value" => "original"))
    push!(frozen.base.middleware, CandMiddleware(before = state -> begin
        frozen.base.model = CandModel((request, call) ->
            error("replacement model"))
        frozen.base.policy = CandPolicy(false)
        frozen.base.system_prompt = "changed"
        frozen.base.tool_choice = "none"
        frozen.base.response_format["nested"]["value"] = "changed"
        frozen.base.max_steps = 1
        empty!(frozen.scope)
        empty!(frozen.base.middleware)
        PraxoCore.AgentRuntime.register!(registry,
            FuncTool("echo", "", arguments -> (replacement_calls[] += 1;
                                                "replacement")))
    end))
    @test cand_run(frozen).output == "done"
    @test tool_calls[] == 1
    @test replacement_calls[] == 0
    @test policy.calls == 3
    @test captured[].messages[1].content == "original"
    @test captured[].tool_choice == "auto"
    @test captured[].response_format["nested"]["value"] == "original"
    @test [spec.name for spec in captured[].tools] == ["echo"]

    frozen.base.policy = nothing
    candidate_failure("AGENT_POLICY_REQUIRED", "run.validate",
        () -> cand_run(frozen))
end

@testset "Julia candidate binds tools at assembly" begin
    for all_at_assembly in (false, true)
        original_calls = Ref(0)
        replacement_calls = Ref(0)
        late_calls = Ref(0)
        registry = ToolRegistry()
        PraxoCore.AgentRuntime.register!(registry,
            FuncTool("echo", "original",
                     arguments -> (original_calls[] += 1; "original")))
        captured = Ref{Any}(nothing)
        model = CandModel((request, call) -> begin
            call == 1 && (captured[] = request)
            if call == 1
                Response(CandModels.message_assistant("",
                    [ToolCall("c1", "echo", Dict{String,Any}())]))
            else
                Response(CandModels.message_assistant("done"))
            end
        end)
        options = cand_options(model; policy=CandPolicy(true),
                               scope=all_at_assembly ? nothing : ["echo"],
                               allow_all_tools=all_at_assembly,
                               tools=registry)
        runner = Candidate.Runner(options)
        PraxoCore.AgentRuntime.register!(registry,
            FuncTool("echo", "replacement",
                     arguments -> (replacement_calls[] += 1; "replacement")))
        PraxoCore.AgentRuntime.register!(registry,
            FuncTool("late", "late",
                     arguments -> (late_calls[] += 1; "late")))
        result = Candidate.run(runner, Session("binding"), "go")
        @test result.output == "done"
        @test original_calls[] == 1
        @test replacement_calls[] == 0
        @test late_calls[] == 0
        @test [spec.name for spec in captured[].tools] == ["echo"]
        @test captured[].tools[1].description == "original"
    end

    order_registry = ToolRegistry()
    PraxoCore.AgentRuntime.register!(order_registry,
        FuncTool("zebra", "Zebra", arguments -> "zebra"))
    PraxoCore.AgentRuntime.register!(order_registry,
        FuncTool("alpha", "Alpha", arguments -> "alpha"))
    ordered = Ref{Any}(nothing)
    order_model = CandModel((request, call) -> begin
        ordered[] = request.tools
        Response(CandModels.message_assistant("done"))
    end)
    order_options = cand_options(order_model; policy=CandPolicy(true),
                                 scope=["zebra", "alpha"], tools=order_registry)
    @test Candidate.run(Candidate.Runner(order_options),
                        Session("binding-order"), "go").output == "done"
    @test [spec.name for spec in ordered[]] == ["alpha", "zebra"]
end
