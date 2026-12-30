module Execution

using ..Errors: PraxoError

export with_deadline, current_deadline, remaining_time, deadline_expired,
       deadline_owned, deadline_active
export ExecutionCorrelation, current_correlation
export OutcomeRecord, OutcomeLedger, MemoryOutcomeLedger, outcome_record,
       validate_outcome_record, record_outcome!, load_outcome, all_records
export secondary_errors, attach_secondary!

const DEADLINE_KEY = :praxo_execution_deadline
const DEADLINE_OWNED_KEY = :praxo_execution_deadline_owned
const CORRELATION_KEY = :praxo_execution_correlation

struct ExecutionCorrelation
    run_id::String
    root_run_id::String
    parent_run_id::String
    session_id::String
end

current_correlation() = get(task_local_storage(), CORRELATION_KEY, nothing)

function _with_execution_correlation(f::Function, correlation::ExecutionCorrelation)
    storage = task_local_storage()
    had_previous = haskey(storage, CORRELATION_KEY)
    previous = get(storage, CORRELATION_KEY, nothing)
    storage[CORRELATION_KEY] = correlation
    try
        return f()
    finally
        if had_previous
            storage[CORRELATION_KEY] = previous
        else
            delete!(storage, CORRELATION_KEY)
        end
    end
end

function _run_correlation(run_id::String, session_id::String)
    parent = current_correlation()
    if parent === nothing
        return ExecutionCorrelation(run_id, run_id, "", session_id)
    end
    root_run_id = isempty(parent.root_run_id) ? run_id : parent.root_run_id
    ExecutionCorrelation(run_id, root_run_id, parent.run_id, session_id)
end
const EFFECT_CERTAINTIES = ("committed", "no-effect", "unknown")
const OUTCOME_STATES = ("succeeded", "failed", "cancelled")

const _FALLBACK_SECONDARY = IdDict{Any,Vector{Any}}()
const _FALLBACK_LOCK = ReentrantLock()

function with_deadline(f::Function, timeout_ms::Real)
    timeout_ms > 0 || throw(ArgumentError("deadline must be positive"))
    storage = task_local_storage()
    previous = get(storage, DEADLINE_KEY, nothing)
    previous_owned = get(storage, DEADLINE_OWNED_KEY, false)
    deadline = time_ns() + round(Int64, timeout_ms * 1_000_000)
    if previous !== nothing
        deadline = min(deadline, previous)
    end
    storage[DEADLINE_KEY] = deadline
    storage[DEADLINE_OWNED_KEY] = true
    try
        return f()
    finally
        if previous === nothing
            delete!(storage, DEADLINE_KEY)
        else
            storage[DEADLINE_KEY] = previous
        end
        if previous_owned
            storage[DEADLINE_OWNED_KEY] = true
        else
            delete!(storage, DEADLINE_OWNED_KEY)
        end
    end
end

current_deadline() = get(task_local_storage(), DEADLINE_KEY, nothing)

deadline_active() = current_deadline() !== nothing

function remaining_time()
    deadline = current_deadline()
    deadline === nothing && return nothing
    max(0.0, (deadline - time_ns()) / 1_000_000)
end

function deadline_expired()
    deadline = current_deadline()
    deadline === nothing && return false
    time_ns() >= deadline
end

deadline_owned() = deadline_active() && get(task_local_storage(), DEADLINE_OWNED_KEY, false) === true

struct OutcomeRecord
    run_id::String
    session_id::String
    state::String
    reason::String
    effect_certainty::String
    retry_authorized::Bool
end

OutcomeRecord(; run_id::String, session_id::String, state::String,
              reason::String, effect_certainty::String="unknown",
              retry_authorized::Bool=false) =
    OutcomeRecord(run_id, session_id, state, reason, effect_certainty,
                  retry_authorized)

outcome_record(run_id::AbstractString, session_id::AbstractString,
               state::AbstractString, reason::AbstractString;
               effect_certainty::AbstractString="unknown",
               retry_authorized::Bool=false) =
    OutcomeRecord(String(run_id), String(session_id), String(state), String(reason),
                  String(effect_certainty), retry_authorized)

abstract type OutcomeLedger end

mutable struct MemoryOutcomeLedger <: OutcomeLedger
    records::Dict{String,OutcomeRecord}
    order::Vector{String}
end

MemoryOutcomeLedger() = MemoryOutcomeLedger(Dict{String,OutcomeRecord}(), String[])

function validate_outcome_record(record::OutcomeRecord)
    isempty(record.run_id) &&
        throw(ArgumentError("execution: outcome run id required"))
    record.state in OUTCOME_STATES ||
        throw(ArgumentError("execution: invalid state: $(record.state)"))
    isempty(record.reason) &&
        throw(ArgumentError("execution: reason code required"))
    record.effect_certainty in EFFECT_CERTAINTIES ||
        throw(ArgumentError("execution: invalid effect certainty"))
    (record.retry_authorized && record.effect_certainty == "unknown") &&
        throw(ArgumentError("execution: retry requires known effect certainty"))
    true
end

function record_outcome!(ledger::MemoryOutcomeLedger, record::OutcomeRecord)
    validate_outcome_record(record)
    if !haskey(ledger.records, record.run_id)
        push!(ledger.order, record.run_id)
    end
    ledger.records[record.run_id] = record
    record
end

function record_outcome!(ledger::Function, record::OutcomeRecord)
    validate_outcome_record(record)
    result = ledger(record)
    result === false && throw(ArgumentError("execution: outcome ledger rejected record"))
    record
end

function record_outcome!(ledger, record::OutcomeRecord)
    validate_outcome_record(record)
    throw(ArgumentError("execution: outcome ledger must implement record_outcome!"))
end

load_outcome(ledger::MemoryOutcomeLedger, run_id::AbstractString) =
    get(ledger.records, String(run_id), nothing)

all_records(ledger::MemoryOutcomeLedger) =
    OutcomeRecord[ledger.records[id] for id in ledger.order
                  if haskey(ledger.records, id)]

function secondary_errors(value)
    value === nothing && return Any[]
    if hasproperty(value, :secondary_errors)
        return copy(getproperty(value, :secondary_errors))
    end
    lock(_FALLBACK_LOCK) do
        return copy(get(_FALLBACK_SECONDARY, value, Any[]))
    end
end

function attach_secondary!(primary, secondary)
    (secondary === nothing || primary === nothing || primary === secondary) &&
        return primary
    errors = if hasproperty(primary, :secondary_errors)
        getproperty(primary, :secondary_errors)
    else
        lock(_FALLBACK_LOCK) do
            get!(_FALLBACK_SECONDARY, primary, Any[])
        end
    end
    if !any(item -> item === secondary, errors)
        push!(errors, secondary)
    end
    primary
end

end
