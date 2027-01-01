using Test
using JSON
using PraxoCore

const LC = PraxoCore.Lifecycle
const OTelLC = PraxoCore.Otel

mutable struct LifecycleTestModel <: AbstractModel
    responder::Function
    calls::Int
end

LifecycleTestModel(responder) = LifecycleTestModel(responder, 0)

function PraxoCore.AgentRuntime.generate(model::LifecycleTestModel, request::Request)
    model.calls += 1
    model.responder(request, model.calls)
end

struct LifecycleTestPolicy <: AbstractPolicy
    allow::Bool
end

function PraxoCore.AgentRuntime.authorize(policy::LifecycleTestPolicy, action::Action)
    Decision(policy.allow, policy.allow ? "" : "blocked")
end

function lifecycle_test_agent(observer; allow=true, transport_model=nothing)
    registry = ToolRegistry()
    PraxoCore.AgentRuntime.register!(registry, FuncTool("echo", "Echo", arguments -> begin
        sleep(0.001)
        "ok"
    end))
    responder = transport_model === nothing ? (request, call) -> begin
        sleep(0.001)
        if call == 1
            Response(PraxoCore.Models.message_assistant("", [
                ToolCall("call-1", "echo", Dict{String,Any}("value" => "x")),
            ]))
        else
            Response(PraxoCore.Models.message_assistant("done"))
        end
    end : transport_model
    options = AgentOptions(LifecycleTestModel(responder); lifecycle=observer)
    options.tools = registry
    options.policy = LifecycleTestPolicy(allow)
    return options
end

function lifecycle_spans(bodies)
    spans = Any[]
    for body in bodies
        payload = JSON.parse(body)
        haskey(payload, "resourceSpans") || continue
        for resource in payload["resourceSpans"]
            for scope in resource["scopeSpans"]
                for span in scope["spans"]
                    push!(spans, span)
                end
            end
        end
    end
    return spans
end

function lifecycle_metric_names(bodies)
    names = String[]
    for body in bodies
        payload = JSON.parse(body)
        haskey(payload, "resourceMetrics") || continue
        for resource in payload["resourceMetrics"]
            for scope in resource["scopeMetrics"]
                for metric in scope["metrics"]
                    push!(names, String(metric["name"]))
                end
            end
        end
    end
    return names
end

function span_attributes(span)
    values = Dict{String,String}()
    for item in span["attributes"]
        values[String(item["key"])] = String(item["value"]["stringValue"])
    end
    return values
end

@testset "SPEC 0.5.0 lifecycle-v1 OTel" begin
    events = Any[]
    options = lifecycle_test_agent(event -> push!(events, event))
    result = run_agent(Agent(options), Session("session-1"), "go")
    @test result.output == "done"
    counts = Dict{String,Int}()
    for event in events
        key = "$(event.kind):$(event.phase):$(event.outcome)"
        counts[key] = get(counts, key, 0) + 1
        @test event.run_id == result.run_id
        @test event.root_run_id == result.run_id
        @test event.session_id == "session-1"
    end
    for key in ("run:start:", "run:end:completed",
                "modelAction:start:", "modelAction:end:completed",
                "modelAttempt:start:", "modelAttempt:end:completed",
                "toolAction:start:", "toolAction:end:completed",
                "toolAttempt:start:", "toolAttempt:end:completed",
                "policy:start:", "policy:end:completed")
        @test get(counts, key, 0) > 0
    end
    policy_actions = [event.action_id for event in events
                      if event.kind == "policy" && !isempty(event.action_id) && event.phase == "start"]
    action_ids = Set([event.action_id for event in events
                      if event.kind in ("modelAction", "toolAction") && event.phase == "start"])
    @test !isempty(policy_actions)
    @test all(action -> action in action_ids, policy_actions)
    @test all(event -> event.attempt_id == "", [event for event in events if event.kind == "run"])
    model_attempts = [event for event in events if event.kind == "modelAttempt" && event.phase == "start"]
    tool_attempts = [event for event in events if event.kind == "toolAttempt" && event.phase == "start"]
    @test !isempty(model_attempts) && all(event -> !isempty(event.attempt_id), model_attempts)
    @test !isempty(tool_attempts) && all(event -> !isempty(event.attempt_id), tool_attempts)

    @test_throws PraxoError OTelLC.lifecycle_otel(mode="lifecycle-v1")
    @test_throws PraxoError OTelLC.lifecycle_otel(transport=(endpoint, body, headers) -> (200, ""); mode="legacy")

    trace_bodies = String[]
    metric_bodies = String[]
    trace_transport = (endpoint, body, headers) -> (push!(trace_bodies, String(body)); (200, ""))
    metric_transport = (endpoint, body, headers) -> (push!(metric_bodies, String(body)); (200, ""))
    adapter = OTelLC.lifecycle_otel(; transport=trace_transport,
                                    metrics_transport=metric_transport,
                                    service_name="praxo-test")
    options = lifecycle_test_agent(adapter)
    result = run_agent(Agent(options), Session("session-1"), "go")
    @test result.output == "done"
    spans = lifecycle_spans(trace_bodies)
    by_name = Dict{String,Vector{Any}}()
    for span in spans
        push!(get!(by_name, String(span["name"]), Any[]), span)
    end
    for name in values(LC.LIFECYCLE_SPAN_NAMES)
        @test haskey(by_name, name)
    end
    run_span = by_name["agent.run"][1]
    model_action = by_name["model.generate"][1]
    model_attempt = by_name["model.attempt"][1]
    tool_action = by_name["tool.invoke"][1]
    tool_attempt = by_name["tool.attempt"][1]
    @test model_action["parentSpanId"] == run_span["spanId"]
    @test model_attempt["parentSpanId"] == model_action["spanId"]
    @test tool_action["parentSpanId"] == run_span["spanId"]
    @test tool_attempt["parentSpanId"] == tool_action["spanId"]
    @test ncodeunits(run_span["traceId"]) == 32
    @test ncodeunits(run_span["spanId"]) == 16
    for span in spans
        start_ns = parse(Int64, span["startTimeUnixNano"])
        end_ns = parse(Int64, span["endTimeUnixNano"])
        @test end_ns >= start_ns
        attrs = span_attributes(span)
        for key in ("praxo.session.id", "praxo.run.id", "praxo.root_run.id",
                    "praxo.action.id", "praxo.attempt.id")
            @test !haskey(attrs, key)
        end
    end
    @test span_attributes(run_span)["praxo.outcome"] == "completed"
    @test run_span["status"]["code"] == 1
    @test parse(Int64, tool_action["endTimeUnixNano"]) > parse(Int64, tool_action["startTimeUnixNano"])
    metric_names = lifecycle_metric_names(metric_bodies)
    for name in LC.LIFECYCLE_METRICS
        @test name in metric_names
    end
    @test !(LC.LEGACY_FAILURE_METRIC in metric_names)

    denied_events = Any[]
    denied_options = lifecycle_test_agent(event -> push!(denied_events, event); allow=false)
    denied = try
        run_agent(Agent(denied_options), Session("session-1"), "go")
        nothing
    catch error
        error
    end
    @test denied isa PraxoError && denied.code == "AGENT_POLICY_DENIED"
    run_denied = [event for event in denied_events if event.kind == "run" && event.phase == "end"]
    @test length(run_denied) == 1 && run_denied[1].outcome == "policy-denied"
    @test run_denied[1].error !== nothing && run_denied[1].error.code == "AGENT_POLICY_DENIED"
    @test run_denied[1].error.category == "governance"

    opt_bodies = String[]
    opt_adapter = OTelLC.lifecycle_otel(;
        transport=(endpoint, body, headers) -> (push!(opt_bodies, String(body)); (200, "")),
        include_correlation_ids=true)
    opt_options = lifecycle_test_agent(opt_adapter; allow=false)
    @test_throws PraxoError run_agent(Agent(opt_options), Session("session-1"), "go")
    opt_spans = lifecycle_spans(opt_bodies)
    opt_run = [span for span in opt_spans if span["name"] == "agent.run"][1]
    opt_attrs = span_attributes(opt_run)
    @test opt_attrs["praxo.outcome"] == "policy-denied"
    @test opt_attrs["praxo.run.id"] != ""
    @test opt_attrs["praxo.session.id"] == "session-1"
    @test opt_run["status"]["code"] == 0
    policy_span = [span for span in opt_spans if span["name"] == "policy.evaluate"][1]
    policy_attrs = span_attributes(policy_span)
    @test policy_attrs["praxo.outcome"] == "policy-denied"
    @test policy_attrs["praxo.error.code"] == "AGENT_POLICY_DENIED"

    remote_trace = "0102030405060708090a0b0c0d0e0f10"
    remote_span = "0102030405060708"
    remote_traceparent = "00-$(remote_trace)-$(remote_span)-01"
    link_bodies = String[]
    link_adapter = OTelLC.lifecycle_otel(;
        transport=(endpoint, body, headers) -> (push!(link_bodies, String(body)); (200, "")),
        parent_traceparent=remote_traceparent,
        parent_tracestate="vendor=value",
        links=event -> event.kind == "run" ?
            [Dict("traceId" => remote_trace, "spanId" => "1112131415161718")] : Any[])
    run_start = LC.lifecycle_event("run", "start"; run_id="run-link",
        root_run_id="run-link", session_id="s-1", at=100.0,
        traceparent=remote_traceparent, tracestate="vendor=value")
    run_end = LC.lifecycle_event("run", "end"; run_id="run-link",
        root_run_id="run-link", session_id="s-1", at=100.5, outcome="completed")
    OTelLC.lifecycle_otel_observe(link_adapter, run_start)
    OTelLC.lifecycle_otel_observe(link_adapter, run_end)
    link_span = lifecycle_spans(link_bodies)[1]
    @test link_span["traceId"] == remote_trace
    @test link_span["parentSpanId"] == remote_span
    @test length(link_span["links"]) == 1
    @test link_span["links"][1]["spanId"] == "1112131415161718"
    headers = OTelLC.lifecycle_otel_headers(link_adapter)
    @test startswith(headers["traceparent"], "00-$(remote_trace)-")
    @test headers["tracestate"] == "vendor=value"
    extracted = OTelLC.lifecycle_otel_extract(headers)
    @test extracted["traceId"] == remote_trace
    injected = OTelLC.lifecycle_otel_inject(remote_trace, remote_span;
        flags="00", tracestate="vendor=value")
    @test injected["traceparent"] == "00-$(remote_trace)-$(remote_span)-00"
    @test injected["tracestate"] == "vendor=value"
    @test_throws PraxoError OTelLC.lifecycle_otel_extract(Dict(
        "traceparent" => "00-0123456789ABCDEF0123456789ABCDEF-0123456789abcdef-01"))

    blocking_bodies = String[]
    nonblocking = OTelLC.lifecycle_otel(;
        transport=(endpoint, body, headers) -> (push!(blocking_bodies, String(body)); (500, "down")))
    blocking_options = lifecycle_test_agent(nonblocking; transport_model=(request, call) -> begin
        call == 1 && return Response(PraxoCore.Models.message_assistant("", [
            ToolCall("c1", "echo", Dict{String,Any}()),
        ]))
        Response(PraxoCore.Models.message_assistant("done"))
    end)
    nonblocking_result = run_agent(Agent(blocking_options), Session("session-1"), "go")
    @test nonblocking_result.output == "done"
    @test nonblocking.export_failures > 0

    legacy_bodies = String[]
    legacy_sink = PraxoCore.Otel.otel_sink("http://otel.test/v1/traces";
        transport=(endpoint, body, headers) -> (push!(legacy_bodies, String(body)); (200, "")))
    dedup_events = Any[]
    dedup_trace = String[]
    dedup_adapter = OTelLC.lifecycle_otel(;
        transport=(endpoint, body, headers) -> (push!(dedup_trace, String(body)); (200, "")))
    dedup_options = lifecycle_test_agent(event -> begin
        push!(dedup_events, event)
        OTelLC.lifecycle_otel_observe(dedup_adapter, event)
    end)
    dedup_options.events = legacy_sink
    dedup_result = run_agent(Agent(dedup_options), Session("session-1"), "go")
    @test dedup_result.output == "done"
    legacy_names = Set([String(span["name"]) for span in lifecycle_spans(legacy_bodies)])
    lifecycle_names = Set([String(span["name"]) for span in lifecycle_spans(dedup_trace)])
    @test "praxo.run.started" in legacy_names
    @test "agent.run" in lifecycle_names
    @test isempty(intersect(legacy_names, lifecycle_names))
    @test !(any(name -> occursin("run.started", name), lifecycle_names))
end
