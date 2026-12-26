mutable struct Spec04EventSink <: AbstractSink
    events::Vector{String}
end

Spec04EventSink() = Spec04EventSink(String[])

PraxoCore.Runtime.emit(sink::Spec04EventSink, event::Event) =
    push!(sink.events, event.type)

mutable struct Spec04BeforeTool <: AbstractMiddleware
    transform::Function
end

function PraxoCore.Middleware.before_tool!(middleware::Spec04BeforeTool,
                                          context::ToolCallContext)
    middleware.transform(context)
end

function spec04_deep_patch!(target::AbstractDict, patch::AbstractDict)
    for (key, value) in patch
        name = String(key)
        if value isa AbstractDict && haskey(target, name) &&
           target[name] isa AbstractDict
            spec04_deep_patch!(target[name], value)
        else
            target[name] = copy04(value)
        end
    end
    target
end

function spec04_error_code(error)
    error isa PraxoError && return error.code
    error isa PraxoCore.Candidate.ExecutionFailure && return error.code
    ""
end

function spec04_error_text(error)
    if error isa PraxoCore.Candidate.ExecutionFailure &&
       error.cause isa Exception
        return sprint(showerror, error.cause)
    end
    sprint(showerror, error)
end

function spec04_nested_value(value, path::String)
    current = value
    for part in split(path, ".")
        current isa AbstractDict || return nothing
        current = get(current, part, nothing)
    end
    current
end

function spec04_governance_tests()
    fixture = spec04_fixture("contract-0.4.0/governance.json")
    common = 0
    skipped = 0
    for raw in fixture["vectors"]
        vector = raw
        if vector["scope"] == "seam"
            skipped += 1
            continue
        end
        names = String[String(name) for name in vector["tools"]]
        effects = Any[]
        invoked_names = String[]
        registry = ToolRegistry()
        for name in names
            tool = FuncTool(name, name, arguments -> begin
                push!(effects, (name=name, arguments=copy04(arguments)))
                push!(invoked_names, name)
                "recorded"
            end)
            PraxoCore.AgentRuntime.register!(registry, tool)
        end
        sink = Spec04EventSink()
        model = Spec04ScriptModel(vector["script"])
        last_authorized = Ref{Union{Nothing,String}}(nothing)
        policy_fn = action -> begin
            action.kind != "tool.invoke" && return Decision(true, "")
            last_authorized[] = action.tool_name
            if String(get(vector, "policyErrorOnTool", "")) == action.tool_name
                error("backend unavailable")
            end
            definition = get(vector, "policy", Dict{String,Any}())
            deny_tools = String[String(item) for item in
                get(definition, "denyTools", Any[])]
            action.tool_name in deny_tools &&
                return Decision(false, "denied")
            path = get(definition, "allowNestedPath",
                       get(definition, "allowArgument", nothing))
            if path !== nothing
                value = spec04_nested_value(action.arguments, String(path))
                allowed_values = get(definition, "allowValues", Any[])
                Json.equals(value, nothing) &&
                    all(item -> item !== nothing, allowed_values) &&
                    return Decision(false, "denied")
                any(item -> Json.equals(value, item), allowed_values) ||
                    return Decision(false, "denied")
            end
            Decision(true, "")
        end
        base = AgentOptions(model)
        base.tools = registry
        base.policy = Spec04FunctionPolicy(policy_fn)
        base.events = sink
        base.max_steps = Int(get(vector, "maxSteps", 8))
        if haskey(vector, "interruptTool") && vector["interruptTool"] !== nothing
            base.interrupt_on = Set(String[String(vector["interruptTool"])])
            base.on_interrupt_decision = interrupt -> begin
                patch = get(vector, "approvalCallbackPatch", nothing)
                patch === nothing ||
                    spec04_deep_patch!(interrupt.call.arguments, patch)
                action = String(vector["interrupt"])
                if action == "edit"
                    arguments = Dict{String,Any}()
                    for (key, value) in get(vector, "interruptArguments",
                                            Dict{String,Any}())
                        arguments[String(key)] = copy04(value)
                    end
                    return InterruptDecision(INTERRUPT_EDIT;
                        arguments=arguments)
                elseif action == "reject"
                    return InterruptDecision(INTERRUPT_REJECT;
                        reason="fixture rejected")
                end
                InterruptDecision(INTERRUPT_APPROVE)
            end
        end
        patch = get(vector, "beforeToolDeepPatch",
                    get(vector, "beforeToolPatch", nothing))
        rename = get(vector, "beforeToolRename", nothing)
        if patch !== nothing || rename !== nothing
            middleware = Spec04BeforeTool(context -> begin
                if patch !== nothing
                    spec04_deep_patch!(context.call.arguments, patch)
                end
                rename === nothing || (context.call.name = String(rename))
                nothing
            end)
            push!(base.middleware, middleware)
        end
        options = PraxoCore.Candidate.Options(base; scope=names)
        result = nothing
        failure = nothing
        try
            result = PraxoCore.Candidate.run(PraxoCore.Candidate.Runner(options),
                Session("gov04"), "go")
        catch error
            failure = error
        end
        expectation = vector["expect"]
        alternatives = haskey(expectation, "acceptedOutcomes") ?
            expectation["acceptedOutcomes"] : Any[expectation]
        function matches(expected)
            error_expected = get(expected, "error", false) === true
            (error_expected == (failure !== nothing)) || return false
            if haskey(expected, "errorCode")
                spec04_error_code(failure) == expected["errorCode"] ||
                    return false
            end
            if haskey(expected, "errorContains")
                occursin(String(expected["errorContains"]),
                         spec04_error_text(failure)) || return false
            end
            if haskey(expected, "output")
                (result !== nothing && result.output == expected["output"]) ||
                    return false
            end
            length(effects) == get(expected, "toolInvocations", length(effects)) ||
                return false
            if haskey(expected, "events")
                Json.equals(sink.events, expected["events"]) || return false
            end
            if haskey(expected, "invokedArguments")
                actual_args = Any[item.arguments for item in effects]
                Json.equals(actual_args, expected["invokedArguments"]) ||
                    return false
            end
            if haskey(expected, "invokedToolNames")
                Json.equals(invoked_names, expected["invokedToolNames"]) ||
                    return false
            end
            if haskey(expected, "lastAuthorizedToolName")
                last_authorized[] == expected["lastAuthorizedToolName"] ||
                    return false
            end
            true
        end
        matched = findfirst(item -> matches(item), alternatives)
        matched === nothing &&
            error("SPEC04 governance $(vector["id"]): failure=$(repr(failure)) " *
                  "effects=$(repr(effects)) result=$(result === nothing ? "none" : result.output)")
        final_expectation = alternatives[matched]
        if haskey(final_expectation, "invokedArguments")
            equal04(Any[item.arguments for item in effects],
                    final_expectation["invokedArguments"],
                    "$(vector["id"]) invoked arguments")
        end
        if haskey(final_expectation, "invokedToolNames")
            equal04(invoked_names, final_expectation["invokedToolNames"],
                    "$(vector["id"]) invoked names")
        end
        if haskey(final_expectation, "lastAuthorizedToolName")
            check04(last_authorized[] ==
                    final_expectation["lastAuthorizedToolName"],
                    "$(vector["id"]) final authorization target")
        end
        if failure === nothing && !isempty(effects)
            history = model.history[end]
            calls = ToolCall[]
            results = Message[]
            for message in history
                append!(calls, message.tool_calls)
                message.role == Roles.TOOL && push!(results, message)
            end
            equal04(Any[call.arguments for call in calls],
                    Any[item.arguments for item in effects],
                    "$(vector["id"]) history args")
            equal04(String[call.name for call in calls], invoked_names,
                    "$(vector["id"]) history names")
            equal04(String[call.id for call in calls],
                    String[message.tool_id for message in results],
                    "$(vector["id"]) history result ids")
        end
        common += 1
    end
    check04(common == 11 && skipped == 1,
            "complete active governance inventory")
    edges = spec04_governance_edges()
    println("spec04 governance common=$(common) passed; skipped=$(skipped) " *
            "unsupported Go on-tool-call seam")
    println("spec04 governance public-entry edge checks=$(edges) passed")
    common
end

function spec04_governance_edges()
    missing = try
        options = PraxoCore.Candidate.Options(StaticModel("done");
            scope=String[])
        PraxoCore.Candidate.run(PraxoCore.Candidate.Runner(options),
                                Session("edge"), "go")
        nothing
    catch error
        error
    end
    check04(spec04_error_code(missing) == "AGENT_POLICY_REQUIRED",
            "public entry requires policy")
    missing_scope = try
        options = PraxoCore.Candidate.Options(StaticModel("done");
            allow_no_policy=true)
        PraxoCore.Candidate.run(PraxoCore.Candidate.Runner(options),
                                Session("edge"), "go")
        nothing
    catch error
        error
    end
    check04(spec04_error_code(missing_scope) == "AGENT_TOOL_SCOPE_REQUIRED",
            "public entry requires scope")
    registry = ToolRegistry()
    PraxoCore.AgentRuntime.register!(registry,
        FuncTool("read", "read", args -> args))
    options = PraxoCore.Candidate.Options(StaticModel("done");
        allow_no_policy=true)
    options.base.tools = registry
    PraxoCore.Candidate.all_registered_tools!(options)
    frozen = PraxoCore.Candidate.Runner(options)
    PraxoCore.AgentRuntime.register!(registry,
        FuncTool("admin", "admin", args -> args))
    result = PraxoCore.Candidate.run(frozen, Session("edge"), "go")
    check04(result.output == "done", "frozen public entry runs")
    equal04(options.scope, String["read"], "all-registered snapshot names")
    check04(!("admin" in options.scope), "later registration cannot widen")
    policy_error = try
        base = AgentOptions(StaticModel("done"))
        base.policy = Spec04FunctionPolicy(action -> error("policy backend"))
        options = PraxoCore.Candidate.Options(base; scope=String[])
        PraxoCore.Candidate.run(PraxoCore.Candidate.Runner(options),
                                Session("edge"), "go")
        nothing
    catch error
        error
    end
    check04(spec04_error_code(policy_error) == "AGENT_POLICY_FAILED",
            "policy backend fails closed")
    4
end
