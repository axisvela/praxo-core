function spec04_delegation_manager(;
        limits=Dict{String,Any}("childRuns" => 4, "modelCalls" => 6,
                                "toolCalls" => 2),
        max_depth=2, tools=String["read", "write"],
        delegable=String["read", "write"],
        ceiling=String["read", "write"], policies=Any[],
        denied_tools=String[], policy_error=false,
        registry=Dict{String,PraxoCore.AgentRuntime.AbstractTool}(), workers=1,
        queue_capacity=256, paused=false)
    Contract04.DelegationManager(
        max_depth=max_depth, limits=limits, tools=tools,
        delegable=delegable, ceiling=ceiling, policies=policies,
        denied_tools=denied_tools, policy_error=policy_error,
        registry=registry, workers=workers, queue_capacity=queue_capacity,
        paused=paused)
end

function spec04_loop_model(name::String; value::String="ok")
    Spec04CallbackModel((request, model) -> begin
        last = isempty(request.messages) ? nothing : request.messages[end]
        if last !== nothing && last.role == Roles.TOOL
            return Response(PraxoCore.Models.message_assistant("done"))
        end
        Response(PraxoCore.Models.message_assistant("", [
            ToolCall("c1", name, Dict{String,Any}("value" => value)),
        ]))
    end)
end

function spec04_extract_code(outcome::Contract04.TaskOutcome)
    outcome.error === nothing && return ""
    spec04_error_code(outcome.error)
end

function spec04_delegation_agent_tests()
    spec04_real_policy_and_budget()
    spec04_failed_model_debit()
    spec04_empty_scope_and_inheritance()
    spec04_frozen_child_binding()
    spec04_queued_cancel()
    spec04_running_cancel()
    spec04_concurrent_admission()
    spec04_inherited_final_edit()
    spec04_inherited_policy_error()
    println("spec04 real Agent tests=8 concurrency=1 passed")
    nothing
end

function spec04_real_policy_and_budget()
    read_calls = Ref(0)
    write_calls = Ref(0)
    registry = Dict{String,PraxoCore.AgentRuntime.AbstractTool}(
        "read" => FuncTool("read", "read", args -> begin
            read_calls[] += 1
            "read"
        end),
        "write" => FuncTool("write", "write", args -> begin
            write_calls[] += 1
            "write"
        end),
    )
    parent_policy = action -> Decision(action.kind != "tool.invoke" ||
        action.tool_name != "write", "parent denies write")
    manager = spec04_delegation_manager(;
        limits=Dict{String,Any}("childRuns" => 4, "modelCalls" => 6,
                                "toolCalls" => 2),
        policies=Any[parent_policy], registry=registry)
    write_task = Contract04.launch_agent(manager, Contract04.root(manager),
        spec04_loop_model("write"), Session("write-child"), "go";
        tools=String["write"], policy=Spec04AllowPolicy())
    write_outcome = Contract04.await_task(write_task)
    check04(write_outcome.state == :failed,
        "parent denial fails child")
    check04(spec04_extract_code(write_outcome) == "AGENT_POLICY_DENIED",
        "parent denial inherited despite child allow")
    check04(write_calls[] == 0, "parent deny zero write effects")
    child = Contract04.launch_agent(manager, Contract04.root(manager),
        spec04_loop_model("read"), Session("child"), "go";
        tools=String["read"])
    child_outcome = Contract04.await_task(child)
    check04(child_outcome.state == :completed, "read child completes")
    check04(read_calls[] == 1, "read child effect")
    sibling = Contract04.launch_agent(manager, Contract04.root(manager),
        spec04_loop_model("read"), Session("sibling"), "go";
        tools=String["read"])
    sibling_outcome = Contract04.await_task(sibling)
    check04(sibling_outcome.state == :completed, "sibling completes")
    check04(read_calls[] == 2, "sibling effect")
    exhausted = Contract04.launch_agent(manager, Contract04.root(manager),
        spec04_loop_model("read"), Session("exhausted"), "go";
        tools=String["read"])
    exhausted_outcome = Contract04.await_task(exhausted)
    check04(exhausted_outcome.state == :failed, "exhausted child fails")
    check04(spec04_extract_code(exhausted_outcome) ==
            "AGENT_TOOL_CALL_LIMIT", "shared tool budget limit")
    check04(read_calls[] == 2, "tool limit before invocation")
    before = Contract04.snapshot(manager)
    rejected = try
        Contract04.launch_agent(manager, Contract04.root(manager),
            spec04_loop_model("read"), Session("rejected"), "go";
            tools=String["read"])
        nothing
    catch error
        error
    end
    check04(rejected isa PraxoError &&
            rejected.code == "AGENT_INVALID_OPTIONS",
        "exhausted cumulative admission")
    after = Contract04.snapshot(manager)
    equal04(after.consumed, before.consumed, "denied launch no debit")
    equal04(after.consumed, Dict("childRuns" => 4, "modelCalls" => 6,
                                 "toolCalls" => 2), "shared real ledger")
    equal04(after.consumed, Dict("childRuns" => 4, "modelCalls" => 6,
                                 "toolCalls" => 2), "shared real ledger")
    check04(after.effects == 2, "tool effects counted")
end

function spec04_failed_model_debit()
    models = Ref(0)
    model = Spec04CallbackModel((request, state) -> begin
        models[] += 1
        error("model failed")
    end)
    manager = spec04_delegation_manager(;
        limits=Dict{String,Any}("childRuns" => 3, "modelCalls" => 1,
                                "toolCalls" => 1))
    first = Contract04.launch_agent(manager, Contract04.root(manager), model,
        Session("first"), "go"; tools=String[])
    first_outcome = Contract04.await_task(first)
    check04(first_outcome.state == :failed, "failed model child state")
    second = Contract04.launch_agent(manager, Contract04.root(manager), model,
        Session("second"), "go"; tools=String[])
    second_outcome = Contract04.await_task(second)
    check04(spec04_extract_code(second_outcome) ==
            "AGENT_MODEL_CALL_LIMIT", "failed model debit retained")
    check04(models[] == 1, "zero extra model effect")
    check04(Contract04.snapshot(manager).consumed["modelCalls"] == 1,
        "model ledger not reset")
end

function spec04_empty_scope_and_inheritance()
    read_calls = Ref(0)
    registry = Dict{String,PraxoCore.AgentRuntime.AbstractTool}(
        "read" => FuncTool("read", "read", args -> begin
            read_calls[] += 1
            "read"
        end),
    )
    deny_policy = action -> Decision(action.kind != "tool.invoke", "denied")
    manager = spec04_delegation_manager(; registry=registry)
    denied = Contract04.launch_agent(manager, Contract04.root(manager),
        spec04_loop_model("read"), Session("narrow"), "go";
        tools=String["read"], policy=deny_policy)
    denied_outcome = Contract04.await_task(denied)
    check04(spec04_extract_code(denied_outcome) == "AGENT_POLICY_DENIED",
        "child policy narrows inherited chain")
    check04(read_calls[] == 0, "narrowed policy zero effects")
    empty_model = Spec04CallbackModel((request, state) ->
        Response(PraxoCore.Models.message_assistant("empty")))
    empty = Contract04.launch_agent(manager, Contract04.root(manager),
        empty_model, Session("empty"), "go"; tools=String[])
    empty_outcome = Contract04.await_task(empty)
    check04(empty_outcome.state == :completed &&
            empty_outcome.result.output == "empty",
        "empty tool scope is valid")
    widened = Contract04.admit(manager, Contract04.root(manager),
        Dict{String,Any}("tools" => String["admin"]))
    check04(widened.outcome == "scope-denied",
        "launch widening rejected")
    foreign = Contract04.DelegationManager(max_depth=1,
        limits=Dict{String,Any}("childRuns" => 1, "modelCalls" => 1,
                                "toolCalls" => 1),
        tools=String[], delegable=String[], ceiling=String[])
    unknown = Contract04.admit(manager, Contract04.root(foreign),
        Dict{String,Any}("tools" => String[]))
    check04(unknown.outcome == "parent-denied", "unknown parent denied")
    reset = Contract04.admit(manager, Contract04.root(manager),
        Dict{String,Any}("tools" => String[], "depth" => 0))
    check04(reset.outcome == "reset-denied", "depth reset denied")
    reset_limits = Contract04.admit(manager, Contract04.root(manager),
        Dict{String,Any}("tools" => String[],
                         "limits" => Dict{String,Any}("toolCalls" => 99)))
    check04(reset_limits.outcome == "reset-denied",
        "limits reset denied")
    reset_policy = Contract04.admit(manager, Contract04.root(manager),
        Dict{String,Any}("tools" => String[], "allowNoPolicy" => true))
    check04(reset_policy.outcome == "reset-denied",
        "allowNoPolicy injection denied")
end

function spec04_frozen_child_binding()
    original_calls = Ref(0)
    replacement_calls = Ref(0)
    original = FuncTool("read", "original", args -> begin
        original_calls[] += 1
        "original"
    end)
    registry = Dict{String,PraxoCore.AgentRuntime.AbstractTool}("read" => original)
    manager = spec04_delegation_manager(; registry=registry)
    registry["read"] = FuncTool("read", "replacement", args -> begin
        replacement_calls[] += 1
        "replacement"
    end)
    task = Contract04.launch_agent(manager, Contract04.root(manager),
        spec04_loop_model("read"), Session("frozen"), "go";
        tools=String["read"])
    outcome = Contract04.await_task(task)
    check04(outcome.state == :completed, "frozen child completes")
    check04(original_calls[] == 1 && replacement_calls[] == 0,
        "child retains trusted frozen tool identity")
    widening = Contract04.admit(manager, Contract04.root(manager),
        Dict{String,Any}("tools" => String["new"]))
    check04(widening.outcome == "scope-denied",
        "later registry change cannot widen root")
end

function spec04_queued_cancel()
    model = spec04_loop_model("read")
    manager = spec04_delegation_manager(; paused=true, queue_capacity=1)
    task = Contract04.launch_agent(manager, Contract04.root(manager), model,
        Session("queued"), "go"; tools=String["read"])
    blocked = try
        Contract04.launch_agent(manager, Contract04.root(manager), model,
            Session("queued-blocked"), "go"; tools=String["read"])
        nothing
    catch error
        error
    end
    check04(blocked isa PraxoError &&
            blocked.code == "AGENT_INVALID_OPTIONS" &&
            occursin("queue capacity", blocked.message),
        "queued cancellation capacity exhausted before cancel")
    check04(Contract04.cancel(manager, task.handle) == "cancelled",
        "queued cancel accepted")
    check04(Contract04.status(manager, task.handle).state == :cancelled,
        "queued cancel terminal without resume")
    replacement_model = Spec04CallbackModel((request, state) ->
        Response(PraxoCore.Models.message_assistant("replacement")))
    replacement = Contract04.launch_agent(manager, Contract04.root(manager),
        replacement_model, Session("replacement"), "go"; tools=String[])
    check04(replacement isa Contract04.DelegationTask,
        "queued cancel releases logical queue capacity")
    Contract04.resume!(manager)
    outcome = Contract04.await_task(task)
    check04(outcome.state == :cancelled, "queued cancel terminal state")
    check04(model.calls == 0, "queued runner never entered")
    replacement_outcome = Contract04.await_task(replacement)
    check04(replacement_outcome.state == :completed &&
            replacement_outcome.result.output == "replacement",
        "replacement queue task completes")
    check04(Contract04.snapshot(manager).consumed["childRuns"] == 2,
        "queued cancel admission not refunded")
end

function spec04_running_cancel()
    entered = Channel{Any}(1)
    release = Channel{Nothing}(1)
    model = Spec04CallbackModel((request, state) -> begin
        put!(entered, true)
        take!(release)
        Response(PraxoCore.Models.message_assistant("remote completed"))
    end)
    manager = spec04_delegation_manager(;
        limits=Dict{String,Any}("childRuns" => 4, "modelCalls" => 4,
                                "toolCalls" => 1))
    task = Contract04.launch_agent(manager, Contract04.root(manager), model,
        Session("running"), "go"; tools=String[])
    deadline = time() + 5.0
    while !isready(entered) && time() < deadline
        sleep(0.002)
    end
    check04(isready(entered), "running child entered model")
    take!(entered)
    grandchild = Contract04.launch_agent(manager, task.handle,
        Spec04CallbackModel((request, state) ->
            Response(PraxoCore.Models.message_assistant("grandchild"))),
        Session("grandchild"), "go"; tools=String[])
    check04(Contract04.cancel(manager, task.handle) == "cancelled",
        "running cancel accepted")
    running_status = Contract04.status(manager, task.handle)
    check04(running_status.state == :running,
        "running cancel not terminal before runner exit")
    grandchild_status = Contract04.status(manager, grandchild.handle)
    check04(grandchild_status.state == :cancelled,
        "cancel propagates to descendant")
    put!(release, nothing)
    outcome = Contract04.await_task(task)
    check04(outcome.state == :cancelled && outcome.result === nothing &&
            outcome.error === nothing,
        "running cancel terminal state suppresses late result")
    sleep(0.05)
    check04(Contract04.status(manager, task.handle).state == :cancelled,
        "single terminal state after completion race")
    check04(Contract04.snapshot(manager).consumed["modelCalls"] == 1,
        "inflight dispatch debit not refunded")

    terminal_model = Spec04CallbackModel((request, state) ->
        Response(PraxoCore.Models.message_assistant("done")))
    terminal_manager = spec04_delegation_manager(; paused=false)
    completed = Contract04.launch_agent(terminal_manager,
        Contract04.root(terminal_manager), terminal_model,
        Session("terminal-completed"), "go"; tools=String[])
    completed_outcome = Contract04.await_task(completed)
    check04(completed_outcome.state == :completed,
        "terminal completion setup")
    check04(Contract04.cancel(terminal_manager, completed.handle) == "cancelled",
        "post-completion cancel accepted")
    after_completed = Contract04.status(terminal_manager, completed.handle)
    check04(after_completed.state == :completed &&
            after_completed.result === completed_outcome.result,
        "completed terminal snapshot preserved")

    failing_model = Spec04CallbackModel((request, state) ->
        error("late failure"))
    failed = Contract04.launch_agent(terminal_manager,
        Contract04.root(terminal_manager), failing_model,
        Session("terminal-failed"), "go"; tools=String[])
    failed_outcome = Contract04.await_task(failed)
    check04(failed_outcome.state == :failed, "terminal failure setup")
    check04(Contract04.cancel(terminal_manager, failed.handle) == "cancelled",
        "post-failure cancel accepted")
    after_failed = Contract04.status(terminal_manager, failed.handle)
    check04(after_failed.state == :failed &&
            after_failed.error === failed_outcome.error,
        "failed terminal snapshot preserved")
end

function spec04_concurrent_admission()
    models = Threads.Atomic{Int}(0)
    manager = spec04_delegation_manager(;
        limits=Dict{String,Any}("childRuns" => 4, "modelCalls" => 4,
                                "toolCalls" => 0),
        workers=4)
    ready = Threads.Atomic{Int}(0)
    start = Threads.Atomic{Int}(0)
    results = Vector{Any}(undef, 24)
    tasks = Vector{Task}(undef, 24)
    for index in 1:24
        tasks[index] = Threads.@spawn begin
            Threads.atomic_add!(ready, 1)
            while start[] == 0
                yield()
            end
            model = Spec04CallbackModel((request, state) -> begin
                Threads.atomic_add!(models, 1)
                Response(PraxoCore.Models.message_assistant("ok"))
            end)
            try
                return Contract04.launch_agent(manager,
                    Contract04.root(manager), model,
                    Session("parallel-$(index)"), "go"; tools=String[])
            catch error
                return error
            end
        end
    end
    while ready[] < 24
        yield()
    end
    Threads.atomic_add!(start, 1)
    for index in 1:24
        results[index] = fetch(tasks[index])
    end
    accepted = Any[item for item in results if item isa Contract04.DelegationTask]
    refused = Any[item for item in results if item isa PraxoError]
    check04(length(accepted) == 4, "exact concurrent admission capacity")
    check04(length(refused) == 20 &&
            all(error -> error.code == "AGENT_INVALID_OPTIONS", refused),
        "all excess admissions denied")
    for task in accepted
        outcome = Contract04.await_task(task)
        check04(outcome.state == :completed, "admitted concurrent work completes")
    end
    check04(models[] == 4, "no deny-all and no oversubscription")
    equal04(Contract04.snapshot(manager).consumed,
            Dict("childRuns" => 4, "modelCalls" => 4, "toolCalls" => 0),
            "concurrent ledger exact")
end

function spec04_inherited_final_edit()
    read_calls = Ref(0)
    registry = Dict{String,PraxoCore.AgentRuntime.AbstractTool}(
        "read" => FuncTool("read", "read", args -> begin
            read_calls[] += 1
            "read"
        end),
    )
    parent_policy = action -> Decision(action.kind != "tool.invoke" ||
        get(action.arguments, "value", nothing) == "ok", "only ok")
    manager = spec04_delegation_manager(;
        policies=Any[parent_policy], registry=registry)
    task = Contract04.launch_agent(manager, Contract04.root(manager),
        spec04_loop_model("read"; value="ok"), Session("edit"), "go";
        tools=String["read"], interrupt_on=String["read"],
        on_interrupt_decision=interrupt -> InterruptDecision(
            INTERRUPT_EDIT; arguments=Dict{String,Any}("value" => "blocked")))
    outcome = Contract04.await_task(task)
    check04(outcome.state == :failed, "edited child fails")
    check04(spec04_extract_code(outcome) == "AGENT_POLICY_DENIED",
        "inherited policy reauthorizes final edit")
    check04(read_calls[] == 0, "final parent deny zero effects")
    check04(Contract04.snapshot(manager).consumed["toolCalls"] == 0,
        "denied final call not charged")
end

function spec04_inherited_policy_error()
    read_calls = Ref(0)
    registry = Dict{String,PraxoCore.AgentRuntime.AbstractTool}(
        "read" => FuncTool("read", "read", args -> begin
            read_calls[] += 1
            "read"
        end),
    )
    parent_policy = action -> begin
        action.kind == "tool.invoke" && error("parent backend")
        Decision(true, "")
    end
    manager = spec04_delegation_manager(;
        policies=Any[parent_policy], registry=registry)
    task = Contract04.launch_agent(manager, Contract04.root(manager),
        spec04_loop_model("read"), Session("error"), "go";
        tools=String["read"])
    outcome = Contract04.await_task(task)
    check04(outcome.state == :failed, "policy error child fails")
    check04(spec04_extract_code(outcome) == "AGENT_POLICY_FAILED",
        "parent policy error fails closed")
    check04(read_calls[] == 0, "parent error zero effects")
end
