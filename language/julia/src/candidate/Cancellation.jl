mutable struct Cancellation
    lock::ReentrantLock
    requested::Bool
    committed::Bool
end

Cancellation() = Cancellation(ReentrantLock(), false, false)

function request!(cancellation::Cancellation)
    lock(cancellation.lock) do
        cancellation.committed || (cancellation.requested = true)
    end
    nothing
end

function is_requested(cancellation::Cancellation)
    lock(cancellation.lock) do
        cancellation.requested
    end
end

function is_committed(cancellation::Cancellation)
    lock(cancellation.lock) do
        cancellation.committed
    end
end

function commit!(cancellation::Cancellation)
    lock(cancellation.lock) do
        cancellation.committed = true
        !cancellation.requested
    end
end

function cancellation_requested(value)
    value === nothing && return false
    value isa Cancellation && return is_requested(value)
    value isa Function || return false
    try
        return value() === true
    catch
        return false
    end
end

function terminal_commit(value)
    if value isa Cancellation
        commit!(value) && return nothing
        throw(ExecutionFailure("AGENT_CANCELLED", "lifecycle", "run.execute"))
    end
    cancellation_requested(value) || return nothing
    throw(ExecutionFailure("AGENT_CANCELLED", "lifecycle", "run.execute"))
end
