module Candidate

using ..Json
using ..Models
using ..Errors
using ..Execution
import ..Execution: _with_execution_correlation, _run_correlation
using ..Runtime
using ..Middleware
using ..Hitl
import ..Lifecycle
import ..Runtime: AbstractSink, emit
import ..Middleware: ModelCall, ToolCallContext, ToolResult
import ..AgentRuntime
import ..AgentRuntime: Agent, AgentOptions, AbstractTool, RunState

export VERSION, TARGET_SPEC_VERSION, RELEASED_SPEC_VERSION
export Options, Runner, ExecutionFailure, all_registered_tools!
export classify, projection
export Cancellation, request!, is_requested, is_committed
export effect_certainty, retry_authorized, with_effect, effects, outcome, metric_labels
export EFFECT_CERTAINTIES, EXECUTION_STATES, METRIC_LABELS

const VERSION = "0.13.0"
const TARGET_SPEC_VERSION = "0.3.0"
const RELEASED_SPEC_VERSION = "0.3.0"

include("candidate/Boundary.jl")

using .Boundary: ExecutionFailure

include("candidate/Outcome.jl")
include("candidate/Cancellation.jl")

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
    cancellation::Union{Nothing,Function,Cancellation}
    on_tool_result::Union{Nothing,Function}
end

function Options(base::AgentOptions; scope::Union{Nothing,Vector{String}}=nothing,
                 allow_no_policy::Bool=false, allow_all_tools::Bool=false,
                 cancellation=nothing, on_tool_result=nothing)
    Options(base, scope, allow_no_policy, allow_all_tools,
            cancellation, on_tool_result)
end

Options(model::AbstractModel; require_policy::Bool=false, require_tool_scope::Bool=false,
        deadline_ms=nothing, outcome_ledger=nothing, kwargs...) =
    Options(AgentOptions(model; require_policy=require_policy,
                         require_tool_scope=require_tool_scope,
                         deadline_ms=deadline_ms,
                         outcome_ledger=outcome_ledger); kwargs...)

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
    cancellation::Union{Nothing,Function,Cancellation}
    on_tool_result::Union{Nothing,Function}
end

struct Runner
    options::Options
    assembly_scope::Vector{String}
    assembly_tools::Dict{String,AbstractTool}
    assembly_specs::Vector{ToolSpec}
    assembly_error::Union{Nothing,Exception}

    function Runner(options::Options)
        tools = Dict{String,AbstractTool}()
        specs = ToolSpec[]
        scope = String[]
        if options.base.tools !== nothing
            try
                for (name, tool) in options.base.tools.tools
                    tools[name] = tool
                    push!(specs, AgentRuntime.tool_spec(tool))
                end
                sort!(specs, by = spec -> spec.name)
                if options.allow_all_tools && options.scope === nothing
                    scope = String[spec.name for spec in specs]
                end
            catch error
                error isa Exception && !(error isa InterruptException) || rethrow()
                return new(options, String[], tools, ToolSpec[], error)
            end
        end
        new(options, scope, tools, specs, nothing)
    end
end

function run(runner::Runner, session::Session, prompt::String)
    prepared = Boundary.call("run.validate") do
        prepare(runner.options, runner.assembly_scope, runner.assembly_tools,
                runner.assembly_specs, runner.assembly_error)
    end
    execute(prepared, session, prompt)
end

function prepare(source::Options, assembly_scope::Vector{String},
                 assembly_tools::Dict{String,AbstractTool},
                 assembly_specs::Vector{ToolSpec}, assembly_error)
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
    assembly_error === nothing || throw(assembly_error)
    scope = resolve_scope(source, assembly_scope)
    tools = Dict{String,AbstractTool}()
    for name in scope
        haskey(assembly_tools, name) && (tools[name] = assembly_tools[name])
    end
    allowed = Set(scope)
    specs = ToolSpec[spec for spec in assembly_specs if spec.name in allowed]
    sort!(specs, by = spec -> spec.name)
    effective = copy_options(source, scope)
    agent = Agent(effective)
    Prepared(agent, scope, specs, tools, source.cancellation, source.on_tool_result)
end

function resolve_scope(source::Options, assembly_scope::Vector{String})
    scope = if source.scope !== nothing
        String[String(name) for name in source.scope]
    elseif source.allow_all_tools
        copy(assembly_scope)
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
        wrap_stream(base.on_stream),
        false,
        false,
        base.deadline_ms,
        base.outcome_ledger,
        base.lifecycle,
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

wrap_stream(::Nothing) = nothing

wrap_stream(handler::Function) = part -> Boundary.call("stream.deliver") do
    handler(part)
end

include("candidate/Execution.jl")

end
