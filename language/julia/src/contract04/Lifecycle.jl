const CONFIG_CLEANUP_FAILED = "CONFIG_CLEANUP_FAILED"
const CONFIG_CLEANUP_INCOMPLETE = "CONFIG_CLEANUP_INCOMPLETE"
const _CLEANUP_MESSAGE = "candidate resource cleanup did not complete successfully"

mutable struct OwnedLease
    lock::ReentrantLock
    resource::Any
    closer::Union{Nothing,Function}
    open_error::Any
    open_failed::Bool
    open_finished::Bool
    release_requested::Bool
    close_started::Bool
    close_done::Bool
    close_error::Any
end

OwnedLease(closer::Union{Nothing,Function}) =
    OwnedLease(ReentrantLock(), nothing, closer, nothing, false, false,
               false, false, false, nothing)

mutable struct Lifetime
    lock::ReentrantLock
    entries::Vector{Tuple{Vector{Any},OwnedLease}}
    release_started::Bool
    release_done::Bool
    diagnostics::Vector{Diagnostic}
    cleanup_timeout::Float64
end

Lifetime(cleanup_timeout::Real) =
    Lifetime(ReentrantLock(), Tuple{Vector{Any},OwnedLease}[],
             false, false, Diagnostic[], Float64(cleanup_timeout))

function _try_start_close!(lease::OwnedLease)
    resource = nothing
    closer = nothing
    should_close = false
    lock(lease.lock) do
        if lease.release_requested && lease.open_finished && !lease.close_started
            lease.close_started = true
            if lease.resource === nothing || lease.closer === nothing
                lease.close_done = true
            else
                resource = lease.resource
                closer = lease.closer
                should_close = true
            end
        end
    end
    should_close || return nothing
    captured_resource = resource
    captured_closer = closer
    @async begin
        failure = nothing
        try
            captured_closer(captured_resource)
        catch error
            failure = error
        end
        lock(lease.lock) do
            lease.close_error = failure
            lease.close_done = true
        end
    end
    nothing
end

function _register_lifetime!(lifetime::Lifetime, path::Vector{Any},
                             lease::OwnedLease)
    lock(lifetime.lock) do
        lifetime.release_started &&
            error("candidate cleanup has already started")
        push!(lifetime.entries, (copy(path), lease))
    end
    nothing
end

function open_owned!(lifetime::Lifetime, path::Vector{Any},
                     open_fn::Function, close_fn::Union{Nothing,Function};
                     open_timeout::Real=5.0,
                     failure_stage::String="binding",
                     failure_code::String="CONFIG_BINDING_UNRESOLVED")
    open_timeout > 0 ||
        throw(ConfigError(Diagnostic[Diagnostic(failure_stage, failure_code,
            path, "candidate preparation bounds are unavailable")]))
    lease = OwnedLease(close_fn)
    _register_lifetime!(lifetime, path, lease)
    @async begin
        try
            value = open_fn()
            lock(lease.lock) do
                lease.resource = value
                if value === nothing
                    lease.open_failed = true
                    lease.open_error = ErrorException("open returned no owned resource")
                end
            end
        catch error
            lock(lease.lock) do
                if error isa PartialResourceException &&
                   error.resource !== nothing
                    lease.resource = error.resource
                end
                lease.open_failed = true
                lease.open_error = error
            end
        finally
            lock(lease.lock) do
                lease.open_finished = true
                lease.open_failed && (lease.release_requested = true)
            end
            _try_start_close!(lease)
        end
    end
    deadline = time() + Float64(open_timeout)
    while true
        finished = lock(lease.lock) do
            lease.open_finished
        end
        finished && break
        if time() >= deadline
            lock(lease.lock) do
                lease.release_requested = true
            end
            _try_start_close!(lease)
            throw(ConfigError(Diagnostic[Diagnostic(failure_stage, failure_code,
                path, "candidate resource preparation timed out")]))
        end
        sleep(0.002)
    end
    failed = false
    resource = nothing
    lock(lease.lock) do
        failed = lease.open_failed || lease.resource === nothing
        resource = lease.resource
    end
    if failed
        lock(lease.lock) do
            lease.release_requested = true
        end
        _try_start_close!(lease)
        throw(ConfigError(Diagnostic[Diagnostic(failure_stage, failure_code,
            path, "candidate resource preparation failed")]))
    end
    resource
end

function _release_lease(lease::OwnedLease, path::Vector{Any},
                        timeout::Float64)
    lock(lease.lock) do
        lease.release_requested = true
    end
    _try_start_close!(lease)
    deadline = time() + timeout
    while true
        done = false
        failure = nothing
        lock(lease.lock) do
            done = lease.close_done
            failure = lease.close_error
        end
        if done
            failure === nothing && return nothing
            return Diagnostic("binding", CONFIG_CLEANUP_FAILED, copy(path),
                              _CLEANUP_MESSAGE)
        end
        if time() >= deadline
            return Diagnostic("binding", CONFIG_CLEANUP_INCOMPLETE, copy(path),
                              _CLEANUP_MESSAGE)
        end
        sleep(0.002)
    end
end

function release!(lifetime::Lifetime)
    owner = false
    existing = nothing
    lock(lifetime.lock) do
        if lifetime.release_done
            existing = copy(lifetime.diagnostics)
        elseif !lifetime.release_started
            lifetime.release_started = true
            owner = true
        end
    end
    existing !== nothing && return existing
    if !owner
        while true
            done, diagnostics = lock(lifetime.lock) do
                (lifetime.release_done, copy(lifetime.diagnostics))
            end
            done && return diagnostics
            sleep(0.002)
        end
    end
    entries = lock(lifetime.lock) do
        copy(lifetime.entries)
    end
    diagnostics = Diagnostic[]
    for (path, lease) in Iterators.reverse(entries)
        item = _release_lease(lease, path, lifetime.cleanup_timeout)
        item === nothing || push!(diagnostics, item)
    end
    lock(lifetime.lock) do
        lifetime.diagnostics = diagnostics
        lifetime.release_done = true
    end
    copy(diagnostics)
end
