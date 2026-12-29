const _DELEGATION_IDS = Threads.Atomic{UInt64}(0)

function _next_delegation_id()
    value = Threads.atomic_add!(_DELEGATION_IDS, UInt64(1))
    value + UInt64(1)
end

struct NodeHandle
    id::UInt64
    manager_id::UInt64
end

struct Reservation
    manager_id::UInt64
    id::String
end

struct AdmissionResult
    outcome::String
    handle::Union{Nothing,NodeHandle}
end

struct ReservationResult
    outcome::String
    reservation::Union{Nothing,Reservation}
end

struct ReservationEntry
    node_id::UInt64
    unit::String
    tool::Union{Nothing,String}
    arguments::Dict{String,Any}
end

mutable struct DelegationNode
    handle::NodeHandle
    parent::Union{Nothing,UInt64}
    depth::Int
    tools::Set{String}
    delegable::Set{String}
    denied::Set{String}
    policies::Vector{Any}
    policy_error::Bool
    cancelled::Bool
    status::Symbol
    result::Any
    error::Any
end

mutable struct DelegationManager
    id::UInt64
    lock::ReentrantLock
    max_depth::Int
    limits::Dict{String,Int}
    consumed::Dict{String,Int}
    reservations::Dict{String,ReservationEntry}
    used::Set{String}
    effects::Int
    nodes::Dict{UInt64,DelegationNode}
    identities::Set{String}
    root_handle::NodeHandle
    registry::Dict{String,AbstractTool}
    workers::Int
    queue_capacity::Int
    queue::Vector{Any}
    active::Int
    paused::Bool
    jobs::Dict{UInt64,Any}
    sequence::Int
end

function _delegation_invalid(message::String)
    throw(PraxoError("AGENT_INVALID_OPTIONS", message))
end

function _portable_nonnegative_int(value, message::String)
    (value isa Integer && !(value isa Bool) &&
     0 <= value <= 2_147_483_647) || _delegation_invalid(message)
    Int(value)
end

function _parse_delegation_limits(limits)
    limits isa AbstractDict || _delegation_invalid("three explicit budgets required")
    keys_set = Set{String}()
    for key in keys(limits)
        key isa AbstractString || _delegation_invalid("three explicit budgets required")
        push!(keys_set, String(key))
    end
    keys_set == Set(["childRuns", "modelCalls", "toolCalls"]) ||
        _delegation_invalid("three explicit budgets required")
    out = Dict{String,Int}()
    for unit in ("childRuns", "modelCalls", "toolCalls")
        value = nothing
        for (key, item) in limits
            if String(key) == unit
                value = item
                break
            end
        end
        out[unit] = _portable_nonnegative_int(value,
            "explicit portable integer budget required")
    end
    out
end

function _string_set(value, message::String)
    (value isa AbstractVector || value isa Set || value isa Tuple) ||
        _delegation_invalid(message)
    all(item -> item isa AbstractString, value) ||
        _delegation_invalid(message)
    Set{String}(String(item) for item in value)
end

function _copy_registry(registry)
    out = Dict{String,AbstractTool}()
    registry === nothing && return out
    source = registry isa ToolRegistry ? registry.tools : registry
    source isa AbstractDict ||
        _delegation_invalid("trusted tool registry is required")
    for (name, tool) in source
        name isa AbstractString ||
            _delegation_invalid("trusted tool name must be a string")
        tool isa AbstractTool ||
            _delegation_invalid("trusted tool must implement AbstractTool")
        out[String(name)] = tool
    end
    out
end

function DelegationManager(; max_depth, limits, tools=String[],
                           delegable=String[], ceiling=nothing,
                           denied_tools=String[], policy_error=false,
                           policies=Any[], registry=Dict{String,AbstractTool}(),
                           workers=1, queue_capacity=256, paused=false)
    max_depth_value = _portable_nonnegative_int(max_depth,
        "explicit portable integer maxDepth required")
    parsed_limits = _parse_delegation_limits(limits)
    root_tools = _string_set(tools, "root tools must be strings")
    ceiling_value = ceiling === nothing ? tools : ceiling
    ceiling_set = _string_set(ceiling_value, "root ceiling must be strings")
    delegable_set = _string_set(delegable, "root delegable scope must be strings")
    denied_set = _string_set(denied_tools, "root denied tools must be strings")
    policy_error isa Bool ||
        _delegation_invalid("policyError must be a boolean")
    worker_count = _portable_nonnegative_int(workers,
        "invalid worker bound")
    (1 <= worker_count <= 1024) || _delegation_invalid("invalid worker bound")
    capacity = _portable_nonnegative_int(queue_capacity,
        "invalid queue bound")
    capacity >= 1 || _delegation_invalid("invalid queue bound")
    paused isa Bool || _delegation_invalid("paused must be a boolean")
    policy_list = collect(Any, policies)
    all(item -> item isa AbstractPolicy || item isa Function, policy_list) ||
        _delegation_invalid("policies must be AbstractPolicy or Function values")
    manager_id = _next_delegation_id()
    root_id = _next_delegation_id()
    root_handle = NodeHandle(root_id, manager_id)
    frozen_tools = intersect(root_tools, ceiling_set)
    root_node = DelegationNode(root_handle, nothing, 0, frozen_tools,
        delegable_set, denied_set, policy_list, policy_error, false,
        :root, nothing, nothing)
    nodes = Dict{UInt64,DelegationNode}(root_id => root_node)
    consumed = Dict{String,Int}("childRuns" => 0, "modelCalls" => 0,
                                "toolCalls" => 0)
    DelegationManager(manager_id, ReentrantLock(), max_depth_value,
        parsed_limits, consumed, Dict{String,ReservationEntry}(), Set{String}(),
        0, nodes, Set{String}(["root"]), root_handle, _copy_registry(registry),
        worker_count, capacity, Any[], 0, paused, Dict{UInt64,Any}(), 0)
end

root(manager::DelegationManager) = manager.root_handle

function snapshot(manager::DelegationManager)
    lock(manager.lock) do
        (consumed=copy(manager.consumed), effects=manager.effects)
    end
end

effects(manager::DelegationManager) =
    lock(manager.lock) do
        manager.effects
    end

function status(manager::DelegationManager, handle::NodeHandle)
    lock(manager.lock) do
        if handle.manager_id != manager.id || !haskey(manager.nodes, handle.id)
            return (state=:unknown, result=nothing, error=nothing)
        end
        node = manager.nodes[handle.id]
        (state=node.status, result=node.result, error=node.error)
    end
end

function _available_locked(manager::DelegationManager, unit::String)
    held = 0
    for entry in values(manager.reservations)
        entry.unit == unit && (held += 1)
    end
    manager.consumed[unit] + held < manager.limits[unit]
end

function _policy_decision(policy, action::Action)
    if policy isa AbstractPolicy
        return authorize(policy, action)
    elseif policy isa Function
        return policy(action)
    end
    throw(PraxoError("POLICY_ERROR", "policy is not callable"))
end

function _authorize_node_locked(manager::DelegationManager, node_id::UInt64,
                                unit, tool, arguments)
    node = get(manager.nodes, node_id, nothing)
    node === nothing && return "parent-denied"
    node.cancelled && return "cancelled"
    unit_string = unit isa AbstractString ? String(unit) : ""
    (unit_string == "modelCalls" || unit_string == "toolCalls") ||
        return "unit-denied"
    tool_name = tool isa AbstractString ? String(tool) : (tool === nothing ? nothing : string(tool))
    if unit_string == "toolCalls"
        (tool_name !== nothing && tool_name in node.tools) ||
            return "scope-denied"
    end
    node.policy_error && return "policy-error"
    if unit_string == "toolCalls" && tool_name in node.denied
        return "policy-denied"
    end
    args = Dict{String,Any}()
    if arguments isa AbstractDict
        for (key, value) in arguments
            args[String(key)] = deepcopy(value)
        end
    end
    action = Action(unit_string == "modelCalls" ? "model.generate" :
                    "tool.invoke", "delegation", tool_name, args)
    for policy in node.policies
        try
            decision = _policy_decision(policy, action)
            decision isa Decision ||
                return "policy-error"
            decision.allowed || return "policy-denied"
        catch
            return "policy-error"
        end
    end
    "allowed"
end

function _node_from_handle(manager::DelegationManager, handle)
    (handle isa NodeHandle && handle.manager_id == manager.id &&
     haskey(manager.nodes, handle.id)) || return nothing
    manager.nodes[handle.id]
end

function _admit_locked(manager::DelegationManager, parent,
                       request::AbstractDict;
                       policy=nothing, tools_override=nothing)
    forbidden = Set(["depth", "maxDepth", "limits", "ledger",
                     "allowNoPolicy", "policy"])
    for key in keys(request)
        key isa AbstractString && String(key) in forbidden &&
            return AdmissionResult("reset-denied", nothing)
    end
    parent_node = _node_from_handle(manager, parent)
    parent_node === nothing && return AdmissionResult("parent-denied", nothing)
    parent_node.cancelled && return AdmissionResult("cancelled", nothing)
    identity = nothing
    if haskey(request, "id") && request["id"] isa AbstractString
        identity = String(request["id"])
    end
    if identity === nothing
        manager.sequence += 1
        identity = "child-$(manager.sequence)"
    end
    identity in manager.identities &&
        return AdmissionResult("identity-denied", nothing)
    parent_node.depth + 1 > manager.max_depth &&
        return AdmissionResult("depth-denied", nothing)
    tools_value = tools_override === nothing ?
        get(request, "tools", String[]) : tools_override
    tools_set = try
        _string_set(tools_value, "tools must be strings")
    catch
        return AdmissionResult("scope-denied", nothing)
    end
    allowed_scope = intersect(parent_node.tools, parent_node.delegable)
    issubset(tools_set, allowed_scope) ||
        return AdmissionResult("scope-denied", nothing)
    denied_extra = try
        _string_set(get(request, "deniedTools", String[]),
                    "deniedTools must be strings")
    catch
        return AdmissionResult("policy-denied", nothing)
    end
    _available_locked(manager, "childRuns") ||
        return AdmissionResult("budget-denied", nothing)
    manager.consumed["childRuns"] += 1
    denied_set = union(parent_node.denied, denied_extra)
    policy_list = copy(parent_node.policies)
    policy !== nothing && push!(policy_list, policy)
    child_id = _next_delegation_id()
    child_handle = NodeHandle(child_id, manager.id)
    child = DelegationNode(child_handle, parent.id, parent_node.depth + 1,
        tools_set, intersect(tools_set, parent_node.delegable), denied_set,
        policy_list, parent_node.policy_error, false, :admitted, nothing,
        nothing)
    manager.nodes[child_id] = child
    push!(manager.identities, identity)
    AdmissionResult("admitted", child_handle)
end

function admit(manager::DelegationManager, parent,
               request::AbstractDict; policy=nothing, tools=nothing)
    lock(manager.lock) do
        _admit_locked(manager, parent, request; policy=policy,
                      tools_override=tools)
    end
end

function _reserve_locked(manager::DelegationManager, handle, unit,
                         tool, arguments; reservation=nothing)
    node = _node_from_handle(manager, handle)
    node === nothing && return ReservationResult("parent-denied", nothing)
    reason = _authorize_node_locked(manager, node.handle.id, unit, tool,
                                    arguments)
    reason != "allowed" && return ReservationResult(reason, nothing)
    key = reservation === nothing ?
        (manager.sequence += 1; "r-$(manager.sequence)") :
        String(reservation)
    key in manager.used &&
        return ReservationResult("reservation-denied", nothing)
    unit_string = String(unit)
    _available_locked(manager, unit_string) ||
        return ReservationResult("budget-denied", nothing)
    stored_args = Dict{String,Any}()
    if arguments isa AbstractDict
        for (name, value) in arguments
            stored_args[String(name)] = deepcopy(value)
        end
    end
    manager.reservations[key] = ReservationEntry(node.handle.id,
        unit_string, tool === nothing ? nothing : String(tool), stored_args)
    push!(manager.used, key)
    ReservationResult("reserved", Reservation(manager.id, key))
end

function reserve(manager::DelegationManager, handle, unit, tool=nothing,
                 arguments=Dict{String,Any}(); reservation=nothing)
    lock(manager.lock) do
        _reserve_locked(manager, handle, unit, tool, arguments;
                        reservation=reservation)
    end
end

function _dispatch_locked(manager::DelegationManager, reservation)
    (reservation isa Reservation &&
     reservation.manager_id == manager.id) || return "reservation-denied"
    entry = pop!(manager.reservations, reservation.id, nothing)
    entry === nothing && return "reservation-denied"
    reason = _authorize_node_locked(manager, entry.node_id, entry.unit,
                                    entry.tool, entry.arguments)
    reason != "allowed" && return reason
    manager.consumed[entry.unit] += 1
    entry.unit == "toolCalls" && (manager.effects += 1)
    "dispatched"
end

function dispatch(manager::DelegationManager, reservation)
    lock(manager.lock) do
        _dispatch_locked(manager, reservation)
    end
end

function release(manager::DelegationManager, reservation::Reservation)
    lock(manager.lock) do
        if reservation.manager_id != manager.id
            return "reservation-denied"
        end
        entry = pop!(manager.reservations, reservation.id, nothing)
        entry === nothing ? "reservation-denied" : "released"
    end
end

function call(manager::DelegationManager, handle, unit, tool=nothing;
              arguments=Dict{String,Any}())
    lock(manager.lock) do
        reserved = _reserve_locked(manager, handle, unit, tool, arguments)
        reserved.outcome == "reserved" ||
            return reserved.outcome
        _dispatch_locked(manager, reserved.reservation)
    end
end

function cancel(manager::DelegationManager, handle::NodeHandle)
    lock(manager.lock) do
        handle.manager_id == manager.id &&
            haskey(manager.nodes, handle.id) ||
            return "parent-denied"
        target = handle.id
        cancelled_ids = Set{UInt64}([target])
        changed = true
        while changed
            changed = false
            for (id, node) in manager.nodes
                if !(id in cancelled_ids) && node.parent !== nothing &&
                   node.parent in cancelled_ids
                    push!(cancelled_ids, id)
                    changed = true
                end
            end
        end
        for id in cancelled_ids
            node = manager.nodes[id]
            node.cancelled = true
            if node.status == :queued
                node.status = :cancelled
                node.result = nothing
                node.error = nothing
            end
        end
        kept = Any[]
        for handle in manager.queue
            node = get(manager.nodes, handle.id, nothing)
            if node === nothing || node.cancelled
                continue
            end
            push!(kept, handle)
        end
        manager.queue = kept
        for (key, entry) in collect(manager.reservations)
            if entry.node_id in cancelled_ids
                delete!(manager.reservations, key)
            end
        end
        "cancelled"
    end
end

cancel(manager::DelegationManager, handle) = "parent-denied"

pause!(manager::DelegationManager) =
    lock(manager.lock) do
        manager.paused = true
        nothing
    end

function resume!(manager::DelegationManager)
    lock(manager.lock) do
        manager.paused = false
        _schedule_locked(manager)
    end
    nothing
end
