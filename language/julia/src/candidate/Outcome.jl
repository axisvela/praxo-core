const EFFECT_CERTAINTIES = ("committed", "no-effect", "unknown")
const EXECUTION_STATES = ("completed", "failed", "cancelled")
const METRIC_LABELS = ("code", "category", "operation")

effect_certainty(error::ExecutionFailure) = error.effect_certainty
retry_authorized(error::ExecutionFailure) = error.retry_authorized

function with_effect(error::ExecutionFailure, certainty::String; retry_safe::Bool=false)
    certainty in EFFECT_CERTAINTIES ||
        throw(ArgumentError("unknown effect certainty: $(certainty)"))
    ExecutionFailure(error.code, error.category, error.operation, error.cause,
                     certainty, retry_safe && certainty != "unknown",
                     copy(error.secondary_errors))
end

function effects(; primary::Union{Nothing,ExecutionFailure}=nothing,
                 effect_verified::Bool=false, pre_effect_verified::Bool=false,
                 retry_safe::Bool=false, code=nothing)
    effect_verified && pre_effect_verified &&
        throw(ArgumentError("contradictory effect evidence"))
    certainty = primary === nothing ?
        (effect_verified ? "committed" :
         pre_effect_verified ? "no-effect" : "unknown") :
        primary.effect_certainty
    (effect_certainty=certainty,
     retry_authorized=retry_safe && certainty != "unknown")
end

function outcome(; execution_state::String="failed",
                 reason_code::Union{Nothing,String}=nothing,
                 code::Union{Nothing,String}=nothing, kwargs...)
    execution_state in EXECUTION_STATES ||
        throw(ArgumentError("invalid execution state: $(execution_state)"))
    reason = reason_code === nothing ? code : reason_code
    (reason isa String && !isempty(reason)) ||
        throw(ArgumentError("reason code required"))
    value = effects(; kwargs...)
    (execution_state=execution_state,
     reason_code=reason,
     effect_certainty=value.effect_certainty,
     retry_authorized=value.retry_authorized)
end

function metric_labels(; code::String, category::String, operation::String, kwargs...)
    isempty(kwargs) ||
        throw(ArgumentError("unbounded metric label: $(first(keys(kwargs)))"))
    known = get(Boundary.KNOWN, code, nothing)
    known === nothing && throw(ArgumentError("unknown metric code: $(code)"))
    known[1] == category || throw(ArgumentError("metric category mismatch"))
    operations = get(Boundary.MULTI, code, nothing)
    if operations === nothing
        known[2] == operation || throw(ArgumentError("metric operation mismatch"))
    else
        operation in operations || throw(ArgumentError("metric operation mismatch"))
    end
    (code=code, category=category, operation=operation)
end

function metric_labels(labels::AbstractDict)
    all(key -> String(key) in METRIC_LABELS, keys(labels)) ||
        throw(ArgumentError("unbounded metric label"))
    metric_labels(; code=String(labels["code"]), category=String(labels["category"]),
                    operation=String(labels["operation"]))
end

metric_labels(error::ExecutionFailure) =
    metric_labels(; code=error.code, category=error.category, operation=error.operation)
