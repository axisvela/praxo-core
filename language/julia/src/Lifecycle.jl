module Lifecycle

using ..Errors: PraxoError

export LIFECYCLE_MODE,
       LIFECYCLE_KINDS, LIFECYCLE_PHASES, LIFECYCLE_OUTCOMES,
       LIFECYCLE_SPAN_NAMES, LIFECYCLE_METRICS, LEGACY_FAILURE_METRIC,
       LifecycleError, LifecycleEvent,
       lifecycle_operation, lifecycle_error_class, lifecycle_outcome,
       lifecycle_event, lifecycle_observe, lifecycle_span, lifecycle_event_dict

const LIFECYCLE_MODE = "lifecycle-v1"
const LIFECYCLE_KINDS = ["run", "policy", "modelAction", "modelAttempt",
                         "toolAction", "toolAttempt"]
const LIFECYCLE_PHASES = ["start", "end"]
const LIFECYCLE_OUTCOMES = ["completed", "policy-denied", "failed",
                            "cancelled", "timeout", "unknown"]
const LIFECYCLE_SPAN_NAMES = Dict{String,String}(
    "run" => "agent.run",
    "policy" => "policy.evaluate",
    "modelAction" => "model.generate",
    "modelAttempt" => "model.attempt",
    "toolAction" => "tool.invoke",
    "toolAttempt" => "tool.attempt",
)
const LIFECYCLE_METRICS = ["praxo.execution.runs",
                           "praxo.execution.run.duration",
                           "praxo.execution.attempts"]
const LEGACY_FAILURE_METRIC = "praxo.execution.failures"

struct LifecycleError
    code::String
    category::String
    operation::String
end

struct LifecycleEvent
    kind::String
    phase::String
    run_id::String
    root_run_id::String
    parent_run_id::String
    action_id::String
    attempt_id::String
    session_id::String
    at::Float64
    outcome::String
    error::Union{Nothing,LifecycleError}
    traceparent::Union{Nothing,String}
    tracestate::Union{Nothing,String}
end

function lifecycle_operation(kind::AbstractString)
    kind = String(kind)
    kind == "policy" && return "policy.authorize"
    kind in ("modelAction", "modelAttempt") && return "model.generate"
    kind in ("toolAction", "toolAttempt") && return "tool.invoke"
    return "run.execute"
end

function _error_code(error)
    error === nothing && return ""
    error isa PraxoError && return error.code
    if hasproperty(error, :code)
        code = getproperty(error, :code)
        code isa AbstractString && return String(code)
    end
    error isa AbstractString && return String(error)
    return "EXECUTION_INTERNAL"
end

function _error_category(code::String)
    code in ("AGENT_POLICY_DENIED", "AGENT_APPROVAL_DENIED",
             "AGENT_TOOL_NOT_ALLOWED", "AGENT_TOOL_NOT_SELECTED",
             "POLICY_ERROR", "AGENT_INTERRUPT_DECISION_INVALID") &&
        return "governance"
    code in ("AGENT_INVALID_OPTIONS", "AGENT_MODEL_REQUIRED",
             "AGENT_POLICY_REQUIRED", "AGENT_TOOL_SCOPE_REQUIRED",
             "AGENT_INTERRUPT_UNHANDLED") && return "configuration"
    code in ("AGENT_MAX_STEPS", "AGENT_MAX_TOKENS", "AGENT_CONTEXT_BUDGET",
             "AGENT_TOOL_CALL_LIMIT", "AGENT_MODEL_CALL_LIMIT") &&
        return "resource"
    code in ("MODEL_CONFIG", "MODEL_HTTP", "MODEL_RESPONSE", "MODEL_STREAM",
             "MODEL_OPERATION_UNSUPPORTED") &&
        return code in ("MODEL_HTTP",) ? "transport" : "model"
    code in ("TOOL_NOT_FOUND", "TOOL_INVOCATION_FAILED", "TOOL_RESULT",
             "TOOL_ARGUMENTS_INVALID", "TOOL_ERROR", "AGENT_TOOL_CALL_LIMIT") &&
        return "tool"
    code in ("AGENT_CANCELLED", "AGENT_ABORTED", "AGENT_DEADLINE_EXCEEDED",
             "EXECUTION_CLEANUP_FAILED") && return "lifecycle"
    return "internal"
end

function _error_operation(code::String, operation::String)
    code in ("AGENT_POLICY_DENIED", "AGENT_POLICY_FAILED", "POLICY_ERROR") &&
        return "policy.authorize"
    code in ("AGENT_APPROVAL_DENIED", "AGENT_INTERRUPT_UNHANDLED",
             "AGENT_INTERRUPT_DECISION_INVALID") && return "approval.decide"
    code == "TOOL_NOT_FOUND" && return "tool.resolve"
    code == "TOOL_RESULT" && return "tool.result"
    code == "TOOL_ARGUMENTS_INVALID" && return "tool.validate"
    code in ("TOOL_INVOCATION_FAILED", "TOOL_ERROR") && return "tool.invoke"
    !isempty(operation) && return operation
    code in ("AGENT_CANCELLED", "AGENT_ABORTED", "AGENT_DEADLINE_EXCEEDED") &&
        return "run.execute"
    code in ("MODEL_CONFIG", "MODEL_RESPONSE", "MODEL_STREAM",
             "MODEL_OPERATION_UNSUPPORTED") && return "model.generate"
    return "run.execute"
end

function lifecycle_error_class(error, operation::AbstractString="")
    code = _error_code(error)
    category = _error_category(code)
    owned = _error_operation(code, String(operation))
    return LifecycleError(code, category, owned)
end

function lifecycle_outcome(error)
    error === nothing && return "completed"
    code = _error_code(error)
    code in ("AGENT_POLICY_DENIED", "AGENT_APPROVAL_DENIED") &&
        return "policy-denied"
    code in ("AGENT_CANCELLED", "AGENT_ABORTED") && return "cancelled"
    code in ("AGENT_DEADLINE_EXCEEDED",) && return "timeout"
    return "failed"
end

function lifecycle_event(kind::AbstractString, phase::AbstractString;
                         run_id::AbstractString="",
                         root_run_id::AbstractString="",
                         parent_run_id::AbstractString="",
                         action_id::AbstractString="",
                         attempt_id::AbstractString="",
                         session_id::AbstractString="",
                         at::Real=time(),
                         outcome::AbstractString="",
                         error=nothing,
                         operation::AbstractString="",
                         traceparent=nothing,
                         tracestate=nothing)
    kind_text = String(kind)
    phase_text = String(phase)
    error_class = nothing
    outcome_text = String(outcome)
    if error !== nothing
        error_class = lifecycle_error_class(error, operation)
        outcome_text = isempty(outcome_text) ?
            lifecycle_outcome(error) : outcome_text
    elseif phase_text == "end" && isempty(outcome_text)
        outcome_text = "completed"
    end
    return LifecycleEvent(
        kind_text, phase_text, String(run_id), String(root_run_id),
        String(parent_run_id), String(action_id), String(attempt_id),
        String(session_id), Float64(at), outcome_text, error_class,
        traceparent === nothing ? nothing : String(traceparent),
        tracestate === nothing ? nothing : String(tracestate),
    )
end

function lifecycle_observe(observer, event::LifecycleEvent)
    observer === nothing && return nothing
    try
        observer(event)
    catch
    end
    return nothing
end

function lifecycle_span(observer, kind::AbstractString, action_id::AbstractString,
                        attempt_id::AbstractString, operation::AbstractString,
                        correlation, action::Function)
    observer === nothing && return action()
    run_id = correlation === nothing ? "" : String(correlation.run_id)
    root_id = correlation === nothing ? "" : String(correlation.root_run_id)
    parent_id = correlation === nothing ? "" : String(correlation.parent_run_id)
    session_id = correlation === nothing ? "" : String(correlation.session_id)
    lifecycle_observe(observer, lifecycle_event(kind, "start";
        run_id=run_id, root_run_id=root_id, parent_run_id=parent_id,
        action_id=action_id, attempt_id=attempt_id, session_id=session_id))
    caught = nothing
    value = nothing
    try
        value = action()
    catch error
        caught = error
    end
    if caught === nothing
        lifecycle_observe(observer, lifecycle_event(kind, "end";
            run_id=run_id, root_run_id=root_id, parent_run_id=parent_id,
            action_id=action_id, attempt_id=attempt_id, session_id=session_id,
            operation=operation))
        return value
    end
    lifecycle_observe(observer, lifecycle_event(kind, "end";
        run_id=run_id, root_run_id=root_id, parent_run_id=parent_id,
        action_id=action_id, attempt_id=attempt_id, session_id=session_id,
        error=caught, operation=operation))
    throw(caught)
end

function lifecycle_event_dict(event::LifecycleEvent)
    result = Dict{String,Any}(
        "kind" => event.kind,
        "phase" => event.phase,
        "runId" => event.run_id,
        "rootRunId" => event.root_run_id,
        "parentRunId" => event.parent_run_id,
        "actionId" => event.action_id,
        "attemptId" => event.attempt_id,
        "sessionId" => event.session_id,
        "at" => event.at,
        "outcome" => event.outcome,
    )
    event.error === nothing || (result["error"] = Dict{String,Any}(
        "code" => event.error.code,
        "category" => event.error.category,
        "operation" => event.error.operation,
    ))
    event.traceparent === nothing || (result["traceparent"] = event.traceparent)
    event.tracestate === nothing || (result["tracestate"] = event.tracestate)
    return result
end

end
