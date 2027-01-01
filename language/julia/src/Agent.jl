module AgentRuntime

using ..Json
using ..Models
import ..Models: generate
using ..Errors
using ..Execution
using ..Hitl
using ..Runtime
import ..Runtime: register!
using ..Middleware
import ..Middleware: middleware_name
import ..Middleware: before_run!, before_model!, after_model!, before_tool!, after_tool!, after_run!
import ..Execution: _with_execution_correlation, _run_correlation
import ..Lifecycle

export AbstractModel, generate, StaticModel
export AbstractTool, FuncTool, ToolRegistry, tool_spec
export AbstractPolicy, authorize
export AgentOptions, Agent, run, toolspecs, RunState

struct StaticModel <: AbstractModel
    content::String
end

generate(model::StaticModel, ::Request) = Response(message_assistant(model.content))

abstract type AbstractTool end
tool_name(::AbstractTool) = ""
tool_description(::AbstractTool) = ""
invoke(::AbstractTool, ::Dict{String,Any}) = error("tool does not implement invoke")

struct FuncTool <: AbstractTool
    name::String
    description::String
    func::Function
    parameters::Union{Nothing,Dict{String,Any}}
    risk::Union{Nothing,String}
end

FuncTool(name::String, description::String, func::Function) =
    FuncTool(name, description, func, nothing, nothing)
FuncTool(name::String, description::String, func::Function,
         parameters::Union{Nothing,Dict{String,Any}}) =
    FuncTool(name, description, func, parameters, nothing)

tool_name(tool::FuncTool) = tool.name
tool_description(tool::FuncTool) = tool.description
tool_parameters(::AbstractTool) = nothing
tool_parameters(tool::FuncTool) = tool.parameters
tool_risk(::AbstractTool) = nothing
tool_risk(tool::FuncTool) = tool.risk
tool_spec(tool::AbstractTool) =
    ToolSpec(tool_name(tool), tool_description(tool),
             tool_parameters(tool), tool_risk(tool))
invoke(tool::FuncTool, arguments::Dict{String,Any}) = tool.func(arguments)

mutable struct ToolRegistry
    tools::Dict{String,AbstractTool}
end

ToolRegistry() = ToolRegistry(Dict{String,AbstractTool}())

register!(registry::ToolRegistry, tool::AbstractTool) = (registry.tools[tool_name(tool)] = tool)
get(registry::ToolRegistry, name::String) =
    haskey(registry.tools, name) ? registry.tools[name] :
    throw(PraxoError("TOOL_NOT_FOUND", "tool not found: $(name)"))

function specs(registry::ToolRegistry)
    specs_list = [tool_spec(tool) for tool in Base.values(registry.tools)]
    sort!(specs_list, by = tool -> tool.name)
    specs_list
end

abstract type AbstractPolicy end
authorize(::AbstractPolicy, ::Action) = Decision(true, "")

mutable struct AgentOptions
    model::AbstractModel
    tools::Union{Nothing,ToolRegistry}
    events::Union{Nothing,AbstractSink}
    policy::Union{Nothing,AbstractPolicy}
    system_prompt::String
    context::Union{Nothing,ContextBudget}
    middleware::Vector{AbstractMiddleware}
    model_middleware::Vector{Function}
    structured_output::Union{Nothing,StructuredOutput}
    allowed_tools::Vector{String}
    tool_selector::Union{Nothing,ToolSelector}
    pii_redactor::Union{Nothing,PiiRedactor}
    model_call_limit::Int
    tool_call_limit::Int
    fallback_model::Union{Nothing,AbstractModel}
    tool_choice::Union{Nothing,String}
    response_format::Union{Nothing,Dict{String,Any}}
    max_steps::Int
    max_tokens::Int
    interrupt_on::Set{String}
    on_interrupt_decision::Union{Nothing,Function}
    on_interrupt::Union{Nothing,Function}
    on_delta::Union{Nothing,Function}
    on_stream::Union{Nothing,Function}
    require_policy::Bool
    require_tool_scope::Bool
    deadline_ms::Union{Nothing,Real}
    outcome_ledger::Any
    lifecycle::Any
end

function AgentOptions(model::AbstractModel;
                      require_policy::Bool = false,
                      require_tool_scope::Bool = false,
                      interrupt_on = String[],
                      on_interrupt_decision = nothing,
                      on_interrupt = nothing,
                      on_delta = nothing,
                      on_stream = nothing,
                      deadline_ms = nothing,
                      outcome_ledger = nothing,
                      lifecycle = nothing)
    AgentOptions(model, nothing, nothing, nothing, "", nothing,
        AbstractMiddleware[], Function[], nothing, String[], nothing, nothing,
        0, 0, nothing, nothing, nothing, 8, 0, Set{String}(interrupt_on),
        on_interrupt_decision, on_interrupt, on_delta, on_stream,
        require_policy, require_tool_scope, deadline_ms, outcome_ledger, lifecycle)
end

mutable struct Agent
    options::AgentOptions
    system_prompt::String
    middleware::Vector{AbstractMiddleware}
    model_middleware::Vector{Function}
end

function Agent(options::AgentOptions)
    options.require_policy && options.policy === nothing &&
        throw(PraxoError("AGENT_INVALID_OPTIONS", "agent: require policy: policy is required"))
    options.require_tool_scope && isempty(options.allowed_tools) &&
        throw(PraxoError("AGENT_INVALID_OPTIONS", "agent: require tool scope: allowed_tools must not be empty"))
    middleware = AbstractMiddleware[]
    append!(middleware, options.middleware)
    options.structured_output === nothing || push!(middleware, options.structured_output)
    options.pii_redactor === nothing || push!(middleware, PiiMiddleware(options.pii_redactor))
    options.tool_selector === nothing || push!(middleware, ToolSelectionMiddleware(options.tool_selector))
    (options.model_call_limit > 0 || options.tool_call_limit > 0) &&
        push!(middleware, CallLimitMiddleware(options.model_call_limit, options.tool_call_limit))
    merged = merge_middleware(middleware)
    model_middleware = copy(options.model_middleware)
    options.fallback_model === nothing || push!(model_middleware, fallback_model(options.fallback_model))
    Agent(options, options.system_prompt, merged, model_middleware)
end

const _RUN_SEQUENCE = Base.Threads.Atomic{Int}(0)

function run(agent::Agent, session::Session, prompt::String)
    deadline = agent.options.deadline_ms
    if deadline === nothing
        return _run_impl(agent, session, prompt)
    end
    deadline isa Real && isfinite(deadline) ||
        throw(PraxoError("AGENT_INVALID_OPTIONS", "agent: deadline must be finite"))
    deadline > 0 ||
        throw(PraxoError("AGENT_DEADLINE_EXCEEDED", "agent: execution deadline exceeded"))
    return with_deadline(() -> _run_impl(agent, session, prompt), deadline)
end

function _run_impl(agent::Agent, session::Session, prompt::String)
    max_steps = agent.options.max_steps > 0 ? agent.options.max_steps : 8
    sequence = Base.Threads.atomic_add!(_RUN_SEQUENCE, 1)
    run_id = "run-$(time_ns())-$(sequence)"
    correlation = _run_correlation(run_id, session.id)
    return _with_execution_correlation(correlation) do
    lifecycle = agent.options.lifecycle
    attempt_counter = 0
    run_lifecycle_finished = false
    run_lifecycle = function(phase, error=nothing)
        lifecycle === nothing && return
        run_lifecycle_finished && return
        phase == "end" && (run_lifecycle_finished = true)
        Lifecycle.lifecycle_observe(lifecycle, Lifecycle.lifecycle_event("run", phase;
            run_id=correlation.run_id, root_run_id=correlation.root_run_id,
            parent_run_id=correlation.parent_run_id, session_id=correlation.session_id,
            error=error))
    end
    messages = copy(session.messages)
    isempty(agent.system_prompt) || pushfirst!(messages, Message(Roles.SYSTEM, agent.system_prompt))
    push!(messages, Message(Roles.USER, prompt))
    usage = Usage()

    before_run!(agent, RunState(run_id, prompt))
    run_lifecycle("start")
    after_run_invoked = false
    try
        emit_stream(agent, run_id, session.id, STREAM_VALUES, 0,
                    Dict{String,Any}("prompt" => prompt, "messages" => length(messages)))
        emit_event(agent, "run.started", session.id, run_id, nothing)
        for step in 1:max_steps
            model_action_id = "$(run_id):model:$(step)"
            response = Lifecycle.lifecycle_span(lifecycle, "modelAction",
                model_action_id, "", "model.generate", correlation, () -> begin
                ensure_deadline()
                authorize(agent, Action("model.generate", session.id);
                          action_id=model_action_id)
                messages = compact(agent, messages)
                request = Request(messages, toolspecs(agent), agent.options.tool_choice,
                                  agent.options.response_format, 0.0)
                call = ModelCall(run_id, session.id, request)
                before_model!(agent, call)
                attempt_counter += 1
                attempt_id = "$(model_action_id):model:$(attempt_counter)"
                result = Lifecycle.lifecycle_span(lifecycle, "modelAttempt",
                    model_action_id, attempt_id, "model.generate", correlation, () -> begin
                    if call.skip
                        call.response === nothing && throw(PraxoError("AGENT_MIDDLEWARE", "agent: skipped without response"))
                        call.response
                    else
                        agent.options.on_delta === nothing ?
                            generate_chain(agent, call.request) :
                            generate_chain_stream(agent, call.request, agent.options.on_delta)
                    end
                end)
                ensure_deadline()
                after_model!(agent, call, result)
                result
            end)
            emit_stream(agent, run_id, session.id, STREAM_MESSAGES, step,
                        response.message)
            usage = plus(usage, response.usage)
            if agent.options.max_tokens > 0 &&
               usage.input_tokens + usage.output_tokens > agent.options.max_tokens
                throw(PraxoError("AGENT_MAX_TOKENS", "agent: token budget exceeded"))
            end
            push!(messages, response.message)
            if isempty(response.message.tool_calls)
                result = RunResult(run_id, something(response.message.content, ""), step, usage)
                after_run_invoked = true
                after_run!(agent, result, nothing)
                ensure_deadline()
                emit_stream(agent, run_id, session.id, STREAM_CHECKPOINT, result.steps,
                            result)
                emit_event(agent, "run.completed", session.id, run_id, nothing)
                record_terminal_outcome(agent, run_id, session.id, "succeeded",
                                        "OK", nothing, result)
                run_lifecycle("end")
                return result
            end
            for (tool_index, tool_call) in enumerate(response.message.tool_calls)
                ensure_deadline()
                message = invoke_tool(agent, tool_call, run_id, session.id, step, tool_index)
                ensure_deadline()
                push!(messages, message)
                emit_stream(agent, run_id, session.id, STREAM_UPDATES, step,
                            Dict{String,Any}("messages" => length(messages),
                                             "tool" => tool_call.name))
            end
        end
        throw(PraxoError("AGENT_MAX_STEPS", "agent: maximum steps exceeded"))
    catch error
        primary = error
        if deadline_expired() &&
                !(primary isa PraxoError && primary.code == "AGENT_DEADLINE_EXCEEDED")
            deadline_error = PraxoError("AGENT_DEADLINE_EXCEEDED",
                                        "agent: execution deadline exceeded")
            attach_secondary!(deadline_error, primary)
            primary = deadline_error
        end
        if !after_run_invoked
            after_run_invoked = true
            try
                after_run!(agent, nothing, primary)
            catch cleanup_error
                attach_secondary!(primary, cleanup_error)
            end
        end
        try
            emit_event(agent, "run.failed", session.id, run_id,
                       Dict{String,Any}("error" => sprint(showerror, primary)))
        catch report_error
            attach_secondary!(primary, report_error)
        end
        code = primary isa PraxoError ? primary.code : "EXECUTION_INTERNAL"
        state = code in ("AGENT_CANCELLED", "AGENT_ABORTED") ? "cancelled" : "failed"
        reason = code in ("AGENT_CANCELLED", "AGENT_ABORTED") ? "AGENT_CANCELLED" :
                 (isempty(code) ? "EXECUTION_INTERNAL" : code)
        record_terminal_outcome(agent, run_id, session.id, state, reason, primary, nothing)
        run_lifecycle("end", primary)
        throw(primary)
    end
    end
end

function ensure_deadline()
    deadline_expired() &&
        throw(PraxoError("AGENT_DEADLINE_EXCEEDED",
                         "agent: execution deadline exceeded"))
    nothing
end

function record_terminal_outcome(agent::Agent, run_id::String, session_id::String,
                                 state::String, reason::String, primary,
                                 result)
    ledger = agent.options.outcome_ledger
    ledger === nothing && return nothing
    record = outcome_record(run_id, session_id, state, reason)
    try
        record_outcome!(ledger, record)
    catch ledger_error
        if primary !== nothing
            attach_secondary!(primary, ledger_error)
        elseif result !== nothing
            push!(result.secondary_errors, ledger_error)
        end
    end
    nothing
end

function emit_stream(agent::Agent, run_id::String, session_id::String,
                     kind::String, step::Integer, data)
    handler = agent.options.on_stream
    handler === nothing && return nothing
    handler(StreamPart(run_id, session_id, kind, step, data, nothing))
    nothing
end

function compact(agent::Agent, messages::Vector{Message})
    budget = agent.options.context
    budget === nothing && return messages
    budget.max_tokens == 0 && return messages
    output, ok = compact(budget, messages)
    ok || throw(PraxoError("AGENT_CONTEXT_BUDGET", "agent: context budget cannot fit"))
    output
end

function toolspecs(agent::Agent)
    agent.options.tools === nothing && return ToolSpec[]
    values = specs(agent.options.tools)
    isempty(agent.options.allowed_tools) ? values :
        [tool for tool in values if tool.name in agent.options.allowed_tools]
end

function generate_chain(agent::Agent, request::Request)
    handler = req -> generate(agent.options.model, req)
    for middleware in reverse(agent.model_middleware)
        handler = middleware(handler)
    end
    handler(request)
end

function generate_stream(model::AbstractModel, request::Request, on_delta::Function)
    response = generate(model, request)
    content = response.message.content
    if content !== nothing && !isempty(content)
        on_delta(content)
    end
    return response
end

function generate_chain_stream(agent::Agent, request::Request, on_delta::Function)
    handler = req -> generate_stream(agent.options.model, req, on_delta)
    for middleware in reverse(agent.model_middleware)
        handler = middleware(handler)
    end
    handler(request)
end

struct InterruptOutcome
    skip::Bool
    response::String
    call::ToolCall
    edited::Bool
end

function invoke_tool(agent::Agent, call::ToolCall, run_id::String, session_id::String,
                     step::Integer=0, tool_index::Integer=0)
    original_name = call.name
    original_arguments = deepcopy(call.arguments)
    tool_action_id = "$(run_id):tool:$(step):$(tool_index)"
    (isempty(agent.options.allowed_tools) || original_name in agent.options.allowed_tools) ||
        throw(PraxoError("AGENT_TOOL_NOT_ALLOWED",
            "agent: tool $(original_name) is not allowed"))
    authorize(agent, Action("tool.invoke", session_id, original_name, original_arguments);
              action_id=tool_action_id)
    agent.options.tools === nothing &&
        throw(PraxoError("TOOL_NOT_FOUND", "tool $(original_name) is not registered"))
    context = ToolCallContext(run_id, session_id, call)
    before_tool!(agent, context)
    if context.skip
        return finish_tool(agent, context, context.result, context.error,
                           context.call.id, step)
    end
    outcome = apply_interrupt(agent, context.call, run_id, session_id)
    if outcome.skip
        context.call = outcome.call
        return finish_tool(agent, context, outcome.response, nothing,
                           outcome.call.id, step)
    end
    active = outcome.call
    context.call = active
    (isempty(agent.options.allowed_tools) || active.name in agent.options.allowed_tools) ||
        throw(PraxoError("AGENT_TOOL_NOT_ALLOWED",
            "agent: tool $(active.name) is not allowed"))
    if outcome.edited || active.name != original_name ||
       !Json.equals(active.arguments, original_arguments)
        authorize(agent, Action("tool.invoke", session_id, active.name, active.arguments);
                  action_id=tool_action_id)
    end
    tool = get(agent.options.tools, active.name)
    emit_event(agent, "tool.call", session_id, run_id,
               Dict{String,Any}("name" => active.name, "arguments" => active.arguments))
    emit_stream(agent, run_id, session_id, STREAM_TASKS, step,
                Dict{String,Any}("status" => "start", "name" => active.name,
                                 "arguments" => active.arguments))
    value = nothing
    error = nothing
    lifecycle = agent.options.lifecycle
    try
        value = Lifecycle.lifecycle_span(lifecycle, "toolAction",
            tool_action_id, "", "tool.invoke", current_correlation(), () -> begin
            attempt_id = "$(tool_action_id):tool:$(time_ns())"
            Lifecycle.lifecycle_span(lifecycle, "toolAttempt",
                tool_action_id, attempt_id, "tool.invoke", current_correlation(),
                () -> invoke(tool, active.arguments))
        end)
    catch exception
        error = exception isa PraxoError ? exception :
            PraxoError("TOOL_ERROR", sprint(showerror, exception))
    end
    finish_tool(agent, context, value, error, active.id, step)
end

function finish_tool(agent::Agent, context::ToolCallContext, value, error,
                     tool_id::String, step::Integer=0)
    result = ToolResult(value, error)
    after_tool!(agent, context, result)
    task_data = Dict{String,Any}("status" => "end", "name" => context.call.name,
                                 "result" => result.value)
    result.error === nothing ||
        (task_data["error"] = sprint(showerror, result.error))
    emit_stream(agent, context.run_id, context.session_id, STREAM_TASKS, step,
                task_data)
    result.error !== nothing && throw(result.error)
    Message(Roles.TOOL, Json.stringify(result.value), ContentBlock[], ToolCall[], tool_id)
end

function apply_interrupt(agent::Agent, call::ToolCall, run_id::String, session_id::String)
    if !(call.name in agent.options.interrupt_on)
        return InterruptOutcome(false, "", call, false)
    end
    if agent.options.on_interrupt_decision === nothing && agent.options.on_interrupt === nothing
        throw(PraxoError("AGENT_INTERRUPT_UNHANDLED",
            "agent: approval handler not configured: $(call.name)"))
    end
    emit_event(agent, "tool.interrupt", session_id, run_id,
               Dict{String,Any}("name" => call.name, "arguments" => call.arguments))
    snapshot = deepcopy(call)
    interrupt_call = deepcopy(call)
    interrupt = Interrupt(run_id, session_id, interrupt_call)
    function ensure_unchanged()
        same = call.id == snapshot.id && call.name == snapshot.name &&
               Json.equals(call.arguments, snapshot.arguments) &&
               interrupt.call.id == snapshot.id &&
               interrupt.call.name == snapshot.name &&
               Json.equals(interrupt.call.arguments, snapshot.arguments)
        same || throw(PraxoError("AGENT_APPROVAL_DENIED",
            "agent: tool call denied by approval: $(snapshot.name): arguments changed after approval"))
    end
    if agent.options.on_interrupt_decision !== nothing
        decision = agent.options.on_interrupt_decision(interrupt)
        ensure_unchanged()
        decision isa InterruptDecision ||
            throw(PraxoError("AGENT_INTERRUPT_DECISION_INVALID",
                "agent: invalid interrupt decision"))
        if decision.action == INTERRUPT_APPROVE
            return InterruptOutcome(false, "", call, false)
        elseif decision.action == INTERRUPT_EDIT
            decision.arguments === nothing &&
                throw(PraxoError("AGENT_INTERRUPT_DECISION_INVALID",
                    "agent: edit requires arguments"))
            active = ToolCall(snapshot.id, snapshot.name, deepcopy(decision.arguments))
            return InterruptOutcome(false, "", active, true)
        elseif decision.action == INTERRUPT_REJECT
            throw(PraxoError("AGENT_APPROVAL_DENIED",
                "agent: tool call denied by approval: $(snapshot.name): $(decision.reason)"))
        elseif decision.action == INTERRUPT_RESPOND
            return InterruptOutcome(true, decision.response, call, false)
        end
        throw(PraxoError("AGENT_INTERRUPT_DECISION_INVALID",
            "agent: invalid interrupt decision: $(decision.action)"))
    end
    approved = agent.options.on_interrupt(interrupt)
    ensure_unchanged()
    approved isa Bool ||
        throw(PraxoError("AGENT_INTERRUPT_DECISION_INVALID",
            "agent: invalid interrupt decision"))
    approved || throw(PraxoError("AGENT_APPROVAL_DENIED",
        "agent: tool call denied by approval: $(snapshot.name)"))
    InterruptOutcome(false, "", call, false)
end

function before_run!(agent::Agent, state)
    entered = AbstractMiddleware[]
    try
        for middleware in agent.middleware
            push!(entered, middleware)
            before_run!(middleware, state)
        end
    catch error
        for middleware in entered
            try
                after_run!(middleware, nothing, error)
            catch
            end
        end
        rethrow()
    end
end

function before_model!(agent::Agent, call::ModelCall)
    for middleware in agent.middleware
        before_model!(middleware, call)
        call.skip && break
    end
end

function after_model!(agent::Agent, call::ModelCall, response::Response)
    for middleware in agent.middleware
        after_model!(middleware, call, response)
    end
end

function before_tool!(agent::Agent, call::ToolCallContext)
    for middleware in agent.middleware
        before_tool!(middleware, call)
        call.skip && break
    end
end

function after_tool!(agent::Agent, call::ToolCallContext, result::ToolResult)
    for middleware in agent.middleware
        after_tool!(middleware, call, result)
    end
end

function after_run!(agent::Agent, result, error)
    for middleware in agent.middleware
        after_run!(middleware, result, error)
    end
end

function validate_decision(decision)
    decision isa Decision ||
        throw(PraxoError("AGENT_POLICY_FAILED",
            "policy: invalid authorization decision"))
    decision.allowed isa Bool ||
        throw(PraxoError("AGENT_POLICY_FAILED",
            "policy: invalid authorization decision"))
    decision.reason isa String ||
        throw(PraxoError("AGENT_POLICY_FAILED",
            "policy: invalid authorization decision"))
    decision
end

function authorize(agent::Agent, action::Action; action_id::String="")
    agent.options.policy === nothing && return
    check = () -> begin
        decision = validate_decision(authorize(agent.options.policy, action))
        decision.allowed || throw(PraxoError("AGENT_POLICY_DENIED",
            "agent: $(action.kind) denied: $(decision.reason)"))
        nothing
    end
    lifecycle = agent.options.lifecycle
    lifecycle === nothing && return check()
    attempt_id = "$(isempty(action_id) ? "policy" : action_id):policy:$(time_ns())"
    Lifecycle.lifecycle_span(lifecycle, "policy", action_id, attempt_id,
        "policy.authorize", current_correlation(), check)
    nothing
end

function emit_event(agent::Agent, type::String, session_id::String, run_id::String, data)
    agent.options.events === nothing && return
    emit(agent.options.events, Event(type, session_id, run_id, data, nothing))
end

function merge_middleware(items::Vector{AbstractMiddleware})
    output = AbstractMiddleware[]
    positions = Dict{String,Int}()
    for item in items
        name = middleware_name(item)
        if isempty(name)
            push!(output, item)
        elseif haskey(positions, name)
            output[positions[name]] = item
        else
            positions[name] = length(output) + 1
            push!(output, item)
        end
    end
    output
end

struct RunState
    run_id::String
    prompt::String
end

end
