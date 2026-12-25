function spec04_delegation_tests()
    fixture = spec04_fixture("contract-0.4.0/delegation.json")
    cases = fixture["cases"]
    check04(length(cases) == 17, "delegation trace cardinality")
    root_fixture = fixture["root"]
    traces = 0
    total_steps = 0
    for raw_case in cases
        item = raw_case
        merged = Dict{String,Any}(String(k) => copy04(v)
            for (k, v) in root_fixture)
        for (k, v) in get(item, "root", Dict{String,Any}())
            merged[String(k)] = copy04(v)
        end
        manager = Contract04.DelegationManager(
            max_depth=merged["maxDepth"],
            limits=merged["limits"],
            tools=merged["tools"],
            delegable=merged["delegable"],
            ceiling=merged["ceiling"],
            denied_tools=get(merged, "deniedTools", String[]),
            policy_error=get(merged, "policyError", false),
        )
        handles = Dict{String,Any}("root" => Contract04.root(manager))
        reservations = Dict{String,Any}()
        invalid_handle() = Contract04.NodeHandle(UInt64(0), manager.id)
        steps = 0
        for raw_step in item["steps"]
            step = raw_step
            op = String(step["op"])
            id = get(step, "id", nothing)
            outcome = ""
            if op == "launch"
                parent = get(handles, String(get(step, "parent", "")),
                             invalid_handle())
                admission = Contract04.admit(manager, parent, step)
                outcome = admission.outcome
                if admission.outcome == "admitted"
                    handles[String(id)] = admission.handle
                end
            elseif op == "reserve"
                handle = get(handles, String(id), invalid_handle())
                result = Contract04.reserve(manager, handle,
                    String(step["unit"]),
                    get(step, "tool", nothing), Dict{String,Any}();
                    reservation=get(step, "reservation", nothing))
                outcome = result.outcome
                if result.reservation !== nothing
                    reservations[String(step["reservation"])] =
                        result.reservation
                end
            elseif op == "dispatch"
                key = String(step["reservation"])
                reservation = get(reservations, key,
                    Contract04.Reservation(manager.id, key))
                outcome = Contract04.dispatch(manager, reservation)
            elseif op == "release"
                key = String(step["reservation"])
                reservation = get(reservations, key,
                    Contract04.Reservation(manager.id, key))
                outcome = Contract04.release(manager, reservation)
            elseif op == "cancel"
                handle = get(handles, String(id), invalid_handle())
                outcome = Contract04.cancel(manager, handle)
            elseif op == "call"
                handle = get(handles, String(id), invalid_handle())
                outcome = Contract04.call(manager, handle,
                    String(step["unit"]), get(step, "tool", nothing))
            else
                error("SPEC04: unknown delegation trace operation $(op)")
            end
            check04(outcome == step["expect"],
                "$(item["id"]) step $(steps): got $(outcome) expected $(step["expect"])")
            steps += 1
            total_steps += 1
        end
        snap = Contract04.snapshot(manager)
        equal04(snap.consumed, item["expect"]["consumed"],
                "$(item["id"]) consumed")
        check04(snap.effects == item["expect"]["effects"],
            "$(item["id"]) effects got $(snap.effects)")
        traces += 1
    end
    edges = spec04_delegation_input_edges()
    println("spec04 delegation traces=$(traces) steps=$(total_steps) passed")
    println("spec04 delegation root/reservation edges=$(edges) passed")
    traces
end

function spec04_delegation_input_edges()
    checks = 0
    invalid_limits = Any[
        Dict{String,Any}(),
        Dict{String,Any}("childRuns" => 1, "modelCalls" => 1),
        Dict{String,Any}("childRuns" => true, "modelCalls" => 1,
                         "toolCalls" => 1),
        Dict{String,Any}("childRuns" => 1.0, "modelCalls" => 1,
                         "toolCalls" => 1),
        Dict{String,Any}("childRuns" => -1, "modelCalls" => 1,
                         "toolCalls" => 1),
        Dict{String,Any}("childRuns" => 2_147_483_648, "modelCalls" => 1,
                         "toolCalls" => 1),
        Dict{String,Any}("childRuns" => 1, "modelCalls" => 1,
                         "toolCalls" => 1, "other" => 1),
    ]
    for bad in invalid_limits
        error_value = try
            Contract04.DelegationManager(max_depth=1, limits=bad,
                tools=String[], delegable=String[], ceiling=String[])
            nothing
        catch error
            error
        end
        check04(error_value isa PraxoError &&
                error_value.code == "AGENT_INVALID_OPTIONS",
            "invalid explicit root limits $(repr(bad))")
        checks += 1
    end
    for depth in Any[nothing, true, 0.5, -1, 2_147_483_648]
        error_value = try
            Contract04.DelegationManager(max_depth=depth,
                limits=Dict{String,Any}("childRuns" => 0, "modelCalls" => 0,
                                        "toolCalls" => 0),
                tools=String[], delegable=String[], ceiling=String[])
            nothing
        catch error
            error
        end
        check04(error_value isa PraxoError &&
                error_value.code == "AGENT_INVALID_OPTIONS",
            "invalid explicit depth $(repr(depth))")
        checks += 1
    end
    manager = Contract04.DelegationManager(max_depth=1,
        limits=Dict{String,Any}("childRuns" => 1, "modelCalls" => 1,
                                "toolCalls" => 1),
        tools=["read"], delegable=["read"], ceiling=["read"])
    first = Contract04.reserve(manager, Contract04.root(manager),
        "modelCalls"; reservation="once")
    check04(first.outcome == "reserved", "reservation admitted")
    check04(Contract04.release(manager, first.reservation) == "released",
        "reservation release")
    checks += 1
    reused = Contract04.reserve(manager, Contract04.root(manager),
        "modelCalls"; reservation="once")
    check04(reused.outcome == "reservation-denied",
        "released identity cannot be reused")
    checks += 1
    check04(Contract04.dispatch(manager, first.reservation) ==
            "reservation-denied", "released handle cannot dispatch")
    checks += 1
    foreign = Contract04.DelegationManager(max_depth=1,
        limits=Dict{String,Any}("childRuns" => 1, "modelCalls" => 1,
                                "toolCalls" => 1),
        tools=String[], delegable=String[], ceiling=String[])
    foreign_admit = Contract04.admit(manager, Contract04.root(foreign),
        Dict{String,Any}("tools" => String[]))
    check04(foreign_admit.outcome == "parent-denied",
        "foreign parent handle denied")
    checks += 1
    arguments = Dict{String,Any}("value" => "original")
    policy = action -> Decision(
        action.arguments !== nothing &&
        get(action.arguments, "value", nothing) == "original",
        "snapshot policy")
    snapshots = Contract04.DelegationManager(max_depth=1,
        limits=Dict{String,Any}("childRuns" => 1, "modelCalls" => 1,
                                "toolCalls" => 1),
        tools=["read"], delegable=["read"], ceiling=["read"],
        policies=[policy])
    reserved = Contract04.reserve(snapshots, Contract04.root(snapshots),
        "toolCalls", "read", arguments; reservation="snapshot")
    arguments["value"] = "changed"
    check04(reserved.outcome == "reserved" &&
            Contract04.dispatch(snapshots, reserved.reservation) ==
            "dispatched", "reservation owns private argument snapshot")
    checks += 1
    checks
end
