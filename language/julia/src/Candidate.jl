module Candidate

using ..Json
using ..Models
using ..Errors
using ..Runtime
using ..Middleware
using ..Hitl
import ..Runtime: AbstractSink, emit
import ..Middleware: ModelCall, ToolCallContext, ToolResult
import ..AgentRuntime
import ..AgentRuntime: Agent, AgentOptions, AbstractTool, RunState

export VERSION, TARGET_SPEC_VERSION
export Options, Runner, ExecutionFailure, all_registered_tools!
export classify, projection

const VERSION = "0.13.0"
const TARGET_SPEC_VERSION = "0.3.0"

include("candidate/Boundary.jl")

using .Boundary: ExecutionFailure

classify(error, operation::String; also::Vector{String}=String[]) =
    Boundary.classify(error, operation; also=also)

projection(error::ExecutionFailure) = Boundary.projection(error)

struct BoundarySink <: AbstractSink
    inner::AbstractSink
end

emit(sink::BoundarySink, event::Event) = Boundary.call("sink.emit") do
    emit(sink.inner, event)
end

mutable struct Options
    base::AgentOptions
    scope::Union{Nothing,Vector{String}}
    allow_no_policy::Bool
    allow_all_tools::Bool
end

function Options(base::AgentOptions; scope::Union{Nothing,Vector{String}}=nothing,
                 allow_no_policy::Bool=false, allow_all_tools::Bool=false)
    Options(base, scope, allow_no_policy, allow_all_tools)
end

Options(model::AbstractModel; require_policy::Bool=false, require_tool_scope::Bool=false,
        kwargs...) =
    Options(AgentOptions(model; require_policy=require_policy,
                         require_tool_scope=require_tool_scope); kwargs...)

function all_registered_tools!(options::Options)
    options.scope = options.base.tools === nothing ? String[] :
        sort!(String[AgentRuntime.tool_name(tool)
                     for tool in Base.values(options.base.tools.tools)])
    options
end

struct Prepared
    agent::Agent
    scope::Vector{String}
    specs::Vector{ToolSpec}
    tools::Dict{String,AbstractTool}
end

struct Runner
    options::Options
end

function run(runner::Runner, session::Session, prompt::String)
    prepared = Boundary.call("run.validate") do
        prepare(runner.options)
    end
    execute(prepared, session, prompt)
end

function prepare(source::Options)
    base = source.base
    if base.policy === nothing && (!source.allow_no_policy || base.require_policy)
        throw(PraxoError("AGENT_POLICY_REQUIRED", "agent: policy is required"))
    end
    if source.scope === nothing && (!source.allow_all_tools || base.require_tool_scope)
        throw(PraxoError("AGENT_TOOL_SCOPE_REQUIRED", "agent: tool scope is required"))
    end
    if source.allow_all_tools && source.scope !== nothing
        throw(PraxoError("AGENT_INVALID_OPTIONS",
            "agent: scope conflicts with the all-tools opt-out"))
    end
    if source.scope !== nothing
        for name in source.scope
            (name isa AbstractString && !isempty(name)) ||
                throw(PraxoError("AGENT_INVALID_OPTIONS",
                    "agent: scope names must be nonempty strings"))
        end
    end
    scope = resolve_scope(source)
    registry = base.tools === nothing ? Dict{String,AbstractTool}() :
        Dict{String,AbstractTool}(base.tools.tools)
    tools = Dict{String,AbstractTool}()
    for name in scope
        haskey(registry, name) && (tools[name] = registry[name])
    end
    specs = ToolSpec[]
    for name in scope
        haskey(tools, name) || continue
        tool = tools[name]
        push!(specs, ToolSpec(AgentRuntime.tool_name(tool),
                              AgentRuntime.tool_description(tool),
                              AgentRuntime.tool_parameters(tool), nothing))
    end
    sort!(specs, by = spec -> spec.name)
    effective = copy_options(source, scope)
    agent = Agent(effective)
    Prepared(agent, scope, specs, tools)
end

function resolve_scope(source::Options)
    scope = if source.scope !== nothing
        String[String(name) for name in source.scope]
    elseif source.allow_all_tools
        source.base.tools === nothing ? String[] :
            sort!(String[AgentRuntime.tool_name(tool)
                         for tool in Base.values(source.base.tools.tools)])
    else
        throw(PraxoError("AGENT_TOOL_SCOPE_REQUIRED", "agent: tool scope is required"))
    end
    if !isempty(source.base.allowed_tools)
        allowed = Set(source.base.allowed_tools)
        scope = String[name for name in scope if name in allowed]
    end
    scope
end

function copy_options(source::Options, scope::Vector{String})
    base = source.base
    AgentOptions(
        base.model,
        base.tools,
        base.events === nothing ? nothing : BoundarySink(base.events),
        base.policy,
        String(base.system_prompt),
        base.context === nothing ? nothing :
            ContextBudget(base.context.max_tokens, base.context.keep_recent),
        copy(base.middleware),
        copy(base.model_middleware),
        copy_structured(base.structured_output),
        copy(scope),
        base.tool_selector,
        base.pii_redactor,
        base.model_call_limit,
        base.tool_call_limit,
        base.fallback_model,
        base.tool_choice,
        base.response_format === nothing ? nothing : deepcopy(base.response_format),
        base.max_steps,
        base.max_tokens,
        copy(base.interrupt_on),
        wrap_hook(base.on_interrupt_decision),
        wrap_hook(base.on_interrupt),
        wrap_delta(base.on_delta),
        false,
        false,
    )
end

copy_structured(::Nothing) = nothing

copy_structured(value::StructuredOutput) =
    StructuredOutput(deepcopy(value.schema), value.output_name, value.strategy,
                     value.max_repairs, value.repairer)

wrap_hook(::Nothing) = nothing

wrap_hook(handler::Function) = interrupt -> Boundary.call("hook.invoke") do
    handler(interrupt)
end

wrap_delta(::Nothing) = nothing

wrap_delta(handler::Function) = delta -> Boundary.call("stream.deliver") do
    handler(delta)
end

function execute(prepared::Prepared, session::Session, prompt::String)
    agent = prepared.agent
    options = agent.options
    max_steps = options.max_steps > 0 ? options.max_steps : 8
    sequence = Base.Threads.atomic_add!(AgentRuntime._RUN_SEQUENCE, 1)
    run_id = "run-$(time_ns())-$(sequence)"
    messages = copy(session.messages)
    isempty(agent.system_prompt) ||
        pushfirst!(messages, Message(Roles.SYSTEM, agent.system_prompt))
    push!(messages, Message(Roles.USER, prompt))
    usage = Usage()
    entered = false
    after_run_invoked = false
    completion_attempted = false
    try
        Boundary.call("middleware.invoke") do
            AgentRuntime.before_run!(agent, RunState(run_id, prompt))
        end
        entered = true
        AgentRuntime.emit_event(agent, "run.started", session.id, run_id, nothing)
        for step in 1:max_steps
            Boundary.call("policy.authorize") do
                AgentRuntime.authorize(agent, Action("model.generate", session.id))
            end
            messages = Boundary.call("context.prepare") do
                AgentRuntime.compact(agent, messages)
            end
            request = Request(messages, copy(prepared.specs), options.tool_choice,
                              options.response_format, 0.0)
            call = ModelCall(run_id, session.id, request)
            Boundary.call("middleware.invoke"; also=["model.generate", "model.stream"]) do
                AgentRuntime.before_model!(agent, call)
            end
            response = if call.skip
                call.response === nothing &&
                    throw(PraxoError("AGENT_MIDDLEWARE", "agent: skipped without response"))
                call.response
            elseif options.on_delta === nothing
                Boundary.call("model.generate") do
                    validate_response(AgentRuntime.generate_chain(agent, call.request))
                end
            else
                stream_response(agent, call.request)
            end
            Boundary.call("middleware.invoke"; also=["model.generate", "model.stream"]) do
                AgentRuntime.after_model!(agent, call, response)
            end
            usage = plus(usage, response.usage)
            if options.max_tokens > 0 &&
               usage.input_tokens + usage.output_tokens > options.max_tokens
                throw(PraxoError("AGENT_MAX_TOKENS", "agent: token budget exceeded"))
            end
            push!(messages, response.message)
            if isempty(response.message.tool_calls)
                result = RunResult(run_id, something(response.message.content, ""),
                                   step, usage)
                after_run_invoked = true
                Boundary.call("middleware.invoke") do
                    AgentRuntime.after_run!(agent, result, nothing)
                end
                completion_attempted = true
                AgentRuntime.emit_event(agent, "run.completed", session.id, run_id, nothing)
                return result
            end
            for tool_call in response.message.tool_calls
                push!(messages, invoke_tool(prepared, agent, tool_call, run_id, session.id))
            end
        end
        throw(PraxoError("AGENT_MAX_STEPS", "agent: maximum steps exceeded"))
    catch error
        if entered && !after_run_invoked
            try
                Boundary.call("middleware.invoke") do
                    AgentRuntime.after_run!(agent, nothing, error)
                end
            catch
            end
        end
        primary = Boundary.classify(error, "run.execute")
        if !completion_attempted
            try
                AgentRuntime.emit_event(agent, "run.failed", session.id, run_id,
                                        Boundary.projection(primary))
            catch
            end
        end
        throw(primary)
    end
end

function validate_response(value)
    value isa Response ||
        throw(PraxoError("MODEL_RESPONSE", "agent: invalid model response"))
    value
end

function streaming_supported(model::AbstractModel)
    generic = which(AgentRuntime.generate_stream,
                    Tuple{AbstractModel, Request, Function})
    specific = which(AgentRuntime.generate_stream,
                     Tuple{typeof(model), Request, Function})
    specific !== generic
end

function stream_response(agent::Agent, request::Request)
    Boundary.call("model.stream") do
        streaming_supported(agent.options.model) ||
            throw(PraxoError("MODEL_OPERATION_UNSUPPORTED",
                "agent: streaming is unsupported"))
        validate_response(AgentRuntime.generate_chain_stream(agent, request,
                                                             agent.options.on_delta))
    end
end

function invoke_tool(prepared::Prepared, agent::Agent, call::ToolCall,
                     run_id::String, session_id::String)
    original_name = call.name
    original_arguments = deepcopy(call.arguments)
    ensure_scope(prepared, original_name)
    Boundary.call("policy.authorize") do
        AgentRuntime.authorize(agent, Action("tool.invoke", session_id, original_name,
                                             original_arguments))
    end
    context = ToolCallContext(run_id, session_id, call)
    Boundary.call("middleware.invoke"; also=["tool.invoke"]) do
        AgentRuntime.before_tool!(agent, context)
    end
    context.skip &&
        return finish_tool(agent, context, context.result, context.error, context.call.id)
    outcome = Boundary.call("approval.decide") do
        AgentRuntime.apply_interrupt(agent, context.call, run_id, session_id)
    end
    if outcome.skip
        context.call = outcome.call
        return finish_tool(agent, context, outcome.response, nothing, outcome.call.id)
    end
    active = outcome.call
    context.call = active
    ensure_scope(prepared, active.name)
    if outcome.edited || active.name != original_name ||
       !Json.equals(active.arguments, original_arguments)
        Boundary.call("policy.authorize") do
            AgentRuntime.authorize(agent, Action("tool.invoke", session_id, active.name,
                                                 active.arguments))
        end
    end
    tool = resolve_tool(prepared, active.name)
    AgentRuntime.emit_event(agent, "tool.call", session_id, run_id,
                            Dict{String,Any}("name" => active.name,
                                             "arguments" => active.arguments))
    value = nothing
    caught = nothing
    try
        value = Boundary.call("tool.invoke") do
            AgentRuntime.invoke(tool, active.arguments)
        end
    catch exception
        caught = exception
    end
    caught === nothing &&
        return finish_tool(agent, context, value, nothing, active.id)
    proxy = caught isa PraxoError ? caught :
        PraxoError(caught isa ExecutionFailure ? caught.code : "TOOL_INVOCATION_FAILED",
                   "agent: tool invocation failed")
    result = ToolResult(nothing, proxy)
    try
        Boundary.call("middleware.invoke"; also=["tool.invoke"]) do
            AgentRuntime.after_tool!(agent, context, result)
        end
    catch
    end
    throw(caught)
end

function finish_tool(agent::Agent, context::ToolCallContext, value, error, tool_id::String)
    result = ToolResult(value, error)
    Boundary.call("middleware.invoke"; also=["tool.invoke"]) do
        AgentRuntime.after_tool!(agent, context, result)
    end
    result.error !== nothing && throw(result.error)
    text = Boundary.call("tool.result") do
        Json.stringify(result.value)
    end
    Message(Roles.TOOL, text, ContentBlock[], ToolCall[], tool_id)
end

function ensure_scope(prepared::Prepared, name::String)
    name in prepared.scope ||
        throw(PraxoError("AGENT_TOOL_NOT_ALLOWED", "agent: tool $(name) is not allowed"))
end

function resolve_tool(prepared::Prepared, name::String)
    Boundary.call("tool.resolve") do
        haskey(prepared.tools, name) ? prepared.tools[name] :
            throw(PraxoError("TOOL_NOT_FOUND", "agent: tool $(name) is not registered"))
    end
end

end
