function spec04_lifecycle_document(server_ids::Vector{String};
                                   tools=String["echo"],
                                   scope_mode::String="all-registered",
                                   extensions=Any[])
    document = Dict{String,Any}(
        "apiVersion" => "praxo.config/v1",
        "contractVersion" => "0.4.0",
        "agent" => Dict{String,Any}(
            "model" => Dict{String,Any}("adapter" => "fixture",
                                        "model" => "fixture"),
            "governance" => Dict{String,Any}(
                "policy" => Dict{String,Any}("mode" => "required",
                    "binding" => "policy.read.v1"),
                "toolScope" => Dict{String,Any}("mode" => scope_mode),
            ),
        ),
        "mcpServers" => Any[Dict{String,Any}(
            "id" => "$(id).v1",
            "binding" => "mcp.$(id).v1",
            "transport" => "host-bound",
            "capabilities" => Any["tools.list", "tools.call"],
        ) for id in server_ids],
    )
    if scope_mode == "named"
        document["agent"]["governance"]["toolScope"]["names"] = copy(tools)
    end
    if scope_mode != "none"
        document["agent"]["tools"] = Any[Dict{String,Any}(
            "name" => name, "binding" => "tool.$(name).v1") for name in tools]
    end
    isempty(extensions) || (document["extensions"] = extensions)
    document
end

function spec04_lifecycle_plan(id::String; record=nothing,
                               fail_open::Bool=false, close_fail::Bool=false,
                               owned::Bool=true)
    binding = Contract04.McpServerBinding("$(id).v1", "mcp.$(id).v1";
        capabilities=["tools.list", "tools.call"])
    if !owned
        return Contract04.McpPlan(binding; open=nothing, close=nothing)
    end
    Contract04.McpPlan(binding;
        open=() -> begin
            record === nothing || record("open:$(id)")
            fail_open && error("open failed for $(id)")
            id
        end,
        close=resource -> begin
            record === nothing || record("close:$(resource)")
            close_fail && error("close failed")
            nothing
        end)
end

function spec04_lifecycle_unit_tests()
    checks = 0
    events = String[]
    record = item -> push!(events, item)
    document = spec04_lifecycle_document(["catalog", "second"])
    resolver = (id, binding) -> begin
        key = String(binding)
        id == "catalog.v1" && key == "mcp.catalog.v1" ?
            spec04_lifecycle_plan("catalog"; record=record,
                                  close_fail=true) :
        id == "second.v1" && key == "mcp.second.v1" ?
            spec04_lifecycle_plan("second"; record=record,
                                  fail_open=true) :
            nothing
    end
    host = spec04_bindings(; mcp_server=resolver,
        tool=(name, binding) -> FuncTool(name, name, args -> args))
    failed = spec04_config_error(() ->
        Contract04.load(Json.stringify(document), host))
    check04(Contract04.primary_code(failed) == "CONFIG_BINDING_UNRESOLVED",
        "partial open primary preserved")
    check04(any(item -> item.code == "CONFIG_CLEANUP_FAILED",
                failed.cleanup_diagnostics),
        "rollback close failure diagnostic")
    equal04(events, String["open:catalog", "open:second", "close:catalog"],
        "reverse exactly-once partial rollback")
    checks += 1
    empty!(events)
    extension_document = spec04_lifecycle_document(["catalog", "second"];
        extensions=Any[Dict{String,Any}("id" => "middleware.test.v1")])
    resolver_ok = (id, binding) ->
        id == "catalog.v1" && binding == "mcp.catalog.v1" ?
            spec04_lifecycle_plan("catalog"; record=record) :
        id == "second.v1" && binding == "mcp.second.v1" ?
            spec04_lifecycle_plan("second"; record=record) : nothing
    ext_host = spec04_bindings(; mcp_server=resolver_ok,
        extension_installer=spec04_installer(observe=record,
                                             fail_activate=true),
        tool=(name, binding) -> FuncTool(name, name, args -> args))
    activation_failed = spec04_config_error(() ->
        Contract04.load(Json.stringify(extension_document), ext_host))
    check04(Contract04.primary_code(activation_failed) ==
            "CONFIG_EXTENSION_UNRESOLVED",
        "activation failure primary preserved")
    equal04(events, String[
        "plan:middleware.test.v1", "verify:middleware.test.v1",
        "open:catalog", "open:second", "install:middleware.test.v1",
        "activate:middleware.test.v1", "cleanup:middleware.test.v1",
        "close:second", "close:catalog",
    ], "preflight then activation then reverse cleanup")
    checks += 1
    empty!(events)
    missing_host = spec04_bindings(; mcp_server=resolver_ok,
        supports_extension=id -> false,
        tool=(name, binding) -> FuncTool(name, name, args -> args))
    missing = spec04_config_error(() ->
        Contract04.load(Json.stringify(extension_document), missing_host))
    check04(Contract04.primary_code(missing) ==
            "CONFIG_EXTENSION_UNSUPPORTED",
        "preflight missing extension")
    check04(isempty(events), "no transports opened before complete preflight")
    checks += 1
    events = String[]
    borrowed = (id, binding) -> Contract04.McpPlan(Contract04.McpServerBinding("catalog.v1",
        "mcp.catalog.v1"; capabilities=["tools.list", "tools.call"]);
        open=nothing, close=nothing)
    borrowed_doc = spec04_lifecycle_document(["catalog"];
        tools=String[], scope_mode="none")
    borrowed_host = spec04_bindings(; model=StaticModel("done"),
        mcp_server=borrowed)
    handle = Contract04.load(Json.stringify(borrowed_doc), borrowed_host)
    check04(length(handle.revision) == 64 &&
            length(handle.definition_digest) == 64,
        "revision and definition digest")
    check04(Contract04.run(handle, Session("borrowed"), "go").output == "done",
        "borrowed assembly runs")
    cleanup = Contract04.release(handle)
    check04(isempty(cleanup), "borrowed release cleanup")
    second_cleanup = Contract04.release(handle)
    check04(isempty(second_cleanup), "idempotent release")
    check04(isempty(events), "borrowed resources never close")
    rejected = try
        Contract04.run(handle, Session("closed"), "go")
        nothing
    catch error
        error
    end
    check04(rejected isa PraxoError &&
            rejected.code == "AGENT_INVALID_OPTIONS",
        "released handle rejects runs")
    checks += 1
    entered = Channel{Any}(1)
    release_channel = Channel{Nothing}(1)
    pin_events = String[]
    pin_record = item -> push!(pin_events, item)
    pin_model = Spec04CallbackModel((request, state) -> begin
        put!(entered, true)
        take!(release_channel)
        Response(PraxoCore.Models.message_assistant("done"))
    end)
    pin_doc = spec04_lifecycle_document(["catalog"];
        tools=String[], scope_mode="none")
    pin_host = spec04_bindings(; model=pin_model,
        mcp_server=(id, binding) -> spec04_lifecycle_plan("catalog";
            record=pin_record),
        tool=(name, binding) -> FuncTool(name, name, args -> args))
    pin_handle = Contract04.load(Json.stringify(pin_doc), pin_host)
    run_task = Threads.@spawn Contract04.run(pin_handle,
        Session("pin"), "go")
    deadline = time() + 5.0
    while !isready(entered) && time() < deadline
        sleep(0.002)
    end
    check04(isready(entered), "pinned run entered")
    take!(entered)
    release_task = Threads.@spawn Contract04.release(pin_handle)
    sleep(0.03)
    check04(pin_events == String["open:catalog"], "lease held while run pinned")
    put!(release_channel, nothing)
    run_result = fetch(run_task)
    cleanup_pin = fetch(release_task)
    check04(run_result.output == "done", "pinned run completed")
    check04(isempty(cleanup_pin), "pinned release cleanup")
    equal04(pin_events, String["open:catalog", "close:catalog"],
        "owned lease closed once after last pinned run")
    Contract04.release(pin_handle)
    equal04(pin_events, String["open:catalog", "close:catalog"],
        "double release does not double close")
    checks += 1
    empty!(events)
    late_events = String[]
    late_record = item -> push!(late_events, item)
    late_doc = spec04_lifecycle_document(["catalog"];
        tools=String[], scope_mode="none")
    late_host = spec04_bindings(; model=StaticModel("done"),
        mcp_server=(id, binding) -> Contract04.McpPlan(
            Contract04.McpServerBinding("catalog.v1", "mcp.catalog.v1";
                capabilities=["tools.list", "tools.call"]),
            open=() -> (sleep(0.05); late_record("late-open"); "late-resource"),
            close=resource -> late_record("close:$(resource)")))
    timeout_error = spec04_config_error(() ->
        Contract04.load(Json.stringify(late_doc), late_host;
            open_timeout=0.01, cleanup_timeout=0.2))
    check04(Contract04.primary_code(timeout_error) ==
            "CONFIG_BINDING_UNRESOLVED",
        "bounded open timeout primary")
    sleep(0.08)
    check04(late_events == String["late-open", "close:late-resource"],
        "late owned resource closed once after timeout")
    checks += 1
    println("spec04 config lifecycle/strictness checks=$(checks) passed")
    checks
end

function spec04_mcp_live_tests()
    base = isdir("D:/Users/hanhw1/AppData/Local/Temp/opencode") ?
        "D:/Users/hanhw1/AppData/Local/Temp/opencode" : tempdir()
    temporary = mktempdir(base; prefix="julia-spec04-mcp-")
    scenarios = 0
    try
        for kind in (:stdio, :http)
            for scenario in ("allow", "deny", "approval", "scope", "rollback")
                log_path = joinpath(temporary,
                    "$(kind)-$(scenario)-$(time_ns()).jsonl")
                transport = spec04_start_mcp_transport(kind, log_path)
                client_ref = Ref{Any}(nothing)
                pending_calls = Ref(0)
                reply = Ref{Any}(nothing)
                handle = nothing
                try
                    open_fn = () -> begin
                        client = mcp_client((method, params) ->
                            spec04_transport_request(transport, method, params);
                            client_version="0.23.0",
                            protocol_version="2025-03-26")
                        try
                            tools = mcp_list_tools(client)
                            check04(any(item -> item["name"] == "echo", tools),
                                "real MCP tool discovery")
                            client_ref[] = client
                            return client
                        catch error
                            throw(PartialResourceException(client))
                        end
                    end
                    close_fn = client -> begin
                        mcp_close!(client)
                        spec04_mcp_close!(transport)
                    end
                    tool_fn = (name, binding) -> FuncTool(name, "MCP echo",
                        args -> begin
                            pending_calls[] += 1
                            value = mcp_call_tool(client_ref[], "echo", args)
                            reply[] = value
                            value
                        end)
                    scope_mode = scenario == "scope" ? "none" :
                        "all-registered"
                    doc_tools = scenario == "scope" ? String[] :
                        String["echo"]
                    extensions = scenario == "rollback" ?
                        Any[Dict{String,Any}("id" => "middleware.test.v1")] :
                        Any[]
                    document = spec04_lifecycle_document(["catalog"];
                        tools=doc_tools, scope_mode=scope_mode,
                        extensions=extensions)
                    host = spec04_bindings(;
                        model=spec04_one_tool_model("echo"),
                        tool=tool_fn,
                        policy=(scenario == "deny" ?
                            Spec04DenyToolsPolicy() : Spec04AllowPolicy()),
                        mcp_server=(id, binding) -> Contract04.McpPlan(
                            Contract04.McpServerBinding("catalog.v1", "mcp.catalog.v1";
                                capabilities=["tools.list", "tools.call"]),
                            open=open_fn, close=close_fn),
                        extension_installer=spec04_installer(
                            fail_activate=(scenario == "rollback")))
                    if scenario == "rollback"
                        error_value = spec04_config_error(() ->
                            Contract04.load(Json.stringify(document), host))
                        check04(Contract04.primary_code(error_value) ==
                                "CONFIG_EXTENSION_UNRESOLVED",
                            "live rollback primary $(kind)")
                    else
                        handle = Contract04.load(Json.stringify(document), host)
                        if scenario == "approval"
                            handle.runner.options.base.interrupt_on =
                                Set(String["echo"])
                            handle.runner.options.base.on_interrupt_decision =
                                interrupt -> InterruptDecision(
                                    INTERRUPT_REJECT; reason="fixture rejected")
                        end
                        failure = try
                            Contract04.run(handle, Session("mcp-$(scenario)"),
                                           "go")
                            nothing
                        catch error
                            error
                        end
                        if scenario == "allow"
                            check04(failure === nothing,
                                "live allow succeeds $(kind)")
                            check04(pending_calls[] == 1,
                                "live allow initiated once $(kind)")
                            check04(reply[] == "hello",
                                "live actual MCP echo reply $(kind)")
                        else
                            expected_code = scenario == "deny" ?
                                "AGENT_POLICY_DENIED" :
                                scenario == "approval" ?
                                "AGENT_APPROVAL_DENIED" :
                                "AGENT_TOOL_NOT_ALLOWED"
                            check04(pending_calls[] == 0 &&
                                    spec04_error_code(failure) == expected_code,
                                "live $(scenario) zero MCP calls $(kind)")
                        end
                        cleanup = Contract04.release(handle)
                        check04(isempty(cleanup),
                            "live cleanup $(kind) $(scenario)")
                        Contract04.release(handle)
                        handle = nothing
                    end
                    check04(transport.closed && transport.close_calls == 1,
                        "real transport closed exactly once $(kind) $(scenario)")
                    check04(spec04_wait_exit(transport.proc, 5.0),
                        "live child reaped $(kind) $(scenario)")
                    entries = spec04_mcp_log_entries(log_path)
                    calls = count(item -> get(item, "method", "") == "tools/call",
                                 entries)
                    check04(calls == (scenario == "allow" ? 1 : 0),
                        "actual remote allow/deny effects $(kind) $(scenario)")
                    if kind == :http
                        deletes = count(item ->
                            get(item, "method", "") == "DELETE", entries)
                        check04(deletes == 1,
                            "HTTP session DELETE once $(kind) $(scenario)")
                    else
                        check04(transport.proc.exitcode == 0,
                            "stdio process exits cleanly $(kind) $(scenario)")
                    end
                    scenarios += 1
                finally
                    handle === nothing || Contract04.release(handle)
                    spec04_mcp_close!(transport)
                end
            end
        end
    finally
        rm(temporary; recursive=true, force=true)
    end
    check04(scenarios == 10, "live MCP scenario count")
    println("SPEC04 real MCP stdio/loopback HTTP scenarios=$(scenarios) " *
            "passed; reaping/DELETE/rollback passed")
    scenarios
end

function spec04_lifecycle_tests()
    spec04_lifecycle_unit_tests()
    spec04_mcp_live_tests()
    nothing
end
