@testset "Julia candidate errors" begin
    native = ErrorException("credential=do-not-export")

    options = cand_options(cand_static("ok"); policy=CandPolicy(true; failure=native),
                           scope=String[])
    error = candidate_failure("AGENT_POLICY_FAILED", "policy.authorize",
        () -> cand_run(options))
    @test error.cause === native
    @test Set(keys(Candidate.projection(error))) ==
          Set(["code", "category", "operation"])
    @test !occursin("credential", Json.stringify(Candidate.projection(error)))

    options = cand_options(CandModel((request, call) -> throw(native));
                           policy=CandPolicy(true), scope=String[])
    error = candidate_failure("AGENT_MODEL_FAILED", "model.generate",
        () -> cand_run(options))
    @test error.cause === native

    options = cand_options(cand_static("ok"); policy=CandPolicy(true), scope=String[])
    push!(options.base.middleware,
          CandMiddleware(before = state -> throw(native)))
    error = candidate_failure("MIDDLEWARE_FAILED", "middleware.invoke",
        () -> cand_run(options))
    @test error.cause === native

    options = cand_options(cand_static("ok"); policy=CandPolicy(true), scope=String[])
    push!(options.base.middleware,
          CandMiddleware(after = (result, error) -> throw(native)))
    error = candidate_failure("MIDDLEWARE_FAILED", "middleware.invoke",
        () -> cand_run(options))
    @test error.cause === native

    options = cand_options(CandModel((request, call) -> throw(native));
                           policy=CandPolicy(true), scope=String[])
    push!(options.base.middleware,
          CandMiddleware(after = (result, error) ->
              throw(ErrorException("secondary cleanup"))))
    error = candidate_failure("AGENT_MODEL_FAILED", "model.generate",
        () -> cand_run(options))
    @test error.cause === native

    sink = CandSink(on_event = event -> throw(native))
    options = cand_options(cand_static("ok"); policy=CandPolicy(true),
                           scope=String[], events=sink)
    error = candidate_failure("SINK_DELIVERY_FAILED", "sink.emit",
        () -> cand_run(options))
    @test error.cause === native

    registry = ToolRegistry()
    PraxoCore.AgentRuntime.register!(registry,
        FuncTool("echo", "", arguments -> throw(native)))
    options = cand_options(cand_tool_model("echo"); policy=CandPolicy(true),
                           scope=["echo"], tools=registry)
    error = candidate_failure("TOOL_INVOCATION_FAILED", "tool.invoke",
        () -> cand_run(options))
    @test error.cause === native

    registry = ToolRegistry()
    PraxoCore.AgentRuntime.register!(registry,
        FuncTool("echo", "", arguments -> sin))
    options = cand_options(cand_tool_model("echo"); policy=CandPolicy(true),
                           scope=["echo"], tools=registry)
    candidate_failure("TOOL_RESULT", "tool.result", () -> cand_run(options))

    trusted = Candidate.ExecutionFailure("MODEL_HTTP", "transport", "model.stream",
                                         native)
    options = cand_options(CandModel((request, call) -> throw(trusted));
                           policy=CandPolicy(true), scope=String[])
    error = candidate_failure("MODEL_HTTP", "model.stream",
        () -> cand_run(options))
    @test error === trusted

    options = cand_options(CandModel((request, call) ->
        throw(CandSpoofError("AGENT_CANCELLED"))); policy=CandPolicy(true),
        scope=String[])
    candidate_failure("AGENT_MODEL_FAILED", "model.generate",
        () -> cand_run(options))

    options = cand_options(CandModel((request, call) -> 42);
                           policy=CandPolicy(true), scope=String[])
    candidate_failure("MODEL_RESPONSE", "model.generate",
        () -> cand_run(options))

    options = cand_options(cand_static("ok"); policy=CandPolicy(true), scope=String[])
    options.base.on_delta = delta -> nothing
    candidate_failure("MODEL_OPERATION_UNSUPPORTED", "model.stream",
        () -> cand_run(options))

    streaming = CandStreamModel(
        (request, call) -> Response(CandModels.message_assistant("ignored")),
        on_delta -> (on_delta("delta");
                     Response(CandModels.message_assistant("done"))))
    options = cand_options(streaming; policy=CandPolicy(true), scope=String[])
    options.base.on_delta = delta -> throw(native)
    error = candidate_failure("STREAM_DELIVERY_FAILED", "stream.deliver",
        () -> cand_run(options))
    @test error.cause === native

    streaming = CandStreamModel(
        (request, call) -> Response(CandModels.message_assistant("ignored")),
        on_delta -> throw(native))
    options = cand_options(streaming; policy=CandPolicy(true), scope=String[])
    options.base.on_delta = delta -> nothing
    error = candidate_failure("AGENT_MODEL_FAILED", "model.stream",
        () -> cand_run(options))
    @test error.cause === native

    sink = CandSink()
    options = cand_options(CandModel((request, call) -> throw(native));
                           policy=CandPolicy(true), scope=String[], events=sink)
    error = candidate_failure("AGENT_MODEL_FAILED", "model.generate",
        () -> cand_run(options))
    @test sink.events[end].type == "run.failed"
    @test sink.events[end].data == Candidate.projection(error)
    @test Set(keys(sink.events[end].data)) == Set(["code", "category", "operation"])
    @test !occursin("credential", Json.stringify(sink.events[end].data))

    sink = CandSink(on_event = event ->
        event.type == "run.failed" && throw(native))
    options = cand_options(CandModel((request, call) -> throw(native));
                           policy=CandPolicy(true), scope=String[], events=sink)
    error = candidate_failure("AGENT_MODEL_FAILED", "model.generate",
        () -> cand_run(options))
    @test error.cause === native

    sink = CandSink(on_event = event ->
        event.type == "run.completed" && throw(native))
    options = cand_options(cand_static("ok"); policy=CandPolicy(true),
                           scope=String[], events=sink)
    candidate_failure("SINK_DELIVERY_FAILED", "sink.emit",
        () -> cand_run(options))
    @test [event.type for event in sink.events] == ["run.started", "run.completed"]

    @test PraxoCore.run_agent(Agent(AgentOptions(StaticModel("legacy"))),
                              Session("legacy"), "go").output == "legacy"
    @test Candidate.TARGET_SPEC_VERSION == "0.3.0"
end

@testset "Julia candidate metadata" begin
    root = normpath(joinpath(@__DIR__, "..", "..", ".."))
    versions_doc = Json.parse_json(read(joinpath(root, "spec", "contract-versions.json"), String))
    version_entry = versions_doc["versions"][Candidate.TARGET_SPEC_VERSION]
    @test version_entry["status"] in ("active", "supported")
    exec_dir = get(version_entry, "execution", "execution")
    catalog = Json.parse_json(read(joinpath(root, "spec", exec_dir, "errors.json"),
                                   String))
    entries = Dict{String,Any}(entry["code"] => entry for entry in catalog["codes"])
    @test Set(keys(entries)) == Set(keys(Candidate.Boundary.KNOWN))
    for (code, (category, owner)) in Candidate.Boundary.KNOWN
        entry = entries[code]
        @test entry["category"] == category
        if owner !== nothing
            @test owner in entry["operations"]
        else
            @test sort(Candidate.Boundary.MULTI[code]) == sort(entry["operations"])
        end
    end
    for (operation, (code, category)) in Candidate.Boundary.FALLBACK
        entry = entries[code]
        @test entry["category"] == category
        @test operation in entry["operations"]
    end
    parity = read(joinpath(root, "spec", "parity", "julia.md"), String)
    for name in ["PraxoCore.Candidate", "Options", "Runner", "ExecutionFailure",
                 "VERSION", "TARGET_SPEC_VERSION", "all_registered_tools!",
                 "allow_no_policy", "allow_all_tools"]
        @test occursin(name, parity)
    end
end
