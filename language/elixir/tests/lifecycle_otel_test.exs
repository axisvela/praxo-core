defmodule Praxo.LifecycleOtelTests do
  alias Praxo.{Agent, Json, Lifecycle, LifecycleEvent, Models}
  alias Praxo.OtelLifecycle

  def run do
    test_core_hooks()
    test_policy_denial()
    test_otel_topology_metrics_privacy()
    test_correlation_opt_in()
    test_w3c_propagation_links_and_parent()
    test_non_blocking_and_legacy_dedup()
    test_mode_validation()
    IO.puts("elixir lifecycle otel tests passed")
  end

  defp check(true, _message), do: :ok
  defp check(false, message), do: raise(message)

  defp model_two_steps do
    Agent.scripted_model([
      Models.response(Models.message_assistant("", [
        Models.tool_call("call-1", "echo", %{"value" => "x"})
      ])),
      Models.response(Models.message_assistant("done"))
    ])
  end

  defp options(lifecycle \\ nil) do
    %{Agent.new_agent_options(model_two_steps()) |
      tools: [Agent.new_tool("echo", "Echo", fn arguments -> "ok" end)],
      allowed_tools: ["echo"],
      policy: fn _action -> Models.decision(true) end,
      lifecycle: lifecycle}
  end

  defp collect_events do
    Process.put(:lifecycle_events, [])
    fn event -> Process.put(:lifecycle_events, [event | Process.get(:lifecycle_events)]) end
  end

  defp test_core_hooks do
    observer = collect_events()
    {:ok, result, _options} = Agent.run_agent(options(observer), Models.session("session-1"), "go")
    check(result.output == "done", "lifecycle core result")

    events = Enum.reverse(Process.get(:lifecycle_events))
    counts = Enum.frequencies_by(events, fn event -> {event.kind, event.phase, event.outcome} end)

    for key <- [
          {"run", "start", ""},
          {"run", "end", "completed"},
          {"modelAction", "start", ""},
          {"modelAction", "end", "completed"},
          {"modelAttempt", "start", ""},
          {"modelAttempt", "end", "completed"},
          {"policy", "start", ""},
          {"policy", "end", "completed"},
          {"toolAction", "start", ""},
          {"toolAction", "end", "completed"},
          {"toolAttempt", "start", ""},
          {"toolAttempt", "end", "completed"}
        ] do
      check(Map.get(counts, key, 0) > 0, "missing lifecycle event #{inspect(key)}")
    end

    for event <- events do
      check(event.run_id != "" and event.root_run_id != "" and event.session_id == "session-1", "lifecycle correlation fields")
    end

    run_start = Enum.find(events, &(&1.kind == "run" and &1.phase == "start"))
    run_end = Enum.find(events, &(&1.kind == "run" and &1.phase == "end"))
    check(run_start.run_id == run_end.run_id, "run lifecycle ids")
    check(run_end.attempt_id == "", "run end has no attempt id")

    policy_action = events |> Enum.find(&(&1.kind == "policy" and &1.action_id != ""))
    model_action = events |> Enum.find(&(&1.kind == "modelAction" and &1.action_id != ""))
    tool_action = events |> Enum.find(&(&1.kind == "toolAction" and &1.action_id != ""))
    check(policy_action != nil and model_action != nil and tool_action != nil, "lifecycle action ids")
    check(policy_action.action_id == model_action.action_id or policy_action.action_id == tool_action.action_id, "policy action matches model or tool")
  end

  defp test_policy_denial do
    observer = collect_events()
    options =
      %{options(observer) |
        policy: fn _action -> Models.decision(false, "blocked") end}
    {:error, "AGENT_POLICY_DENIED", _options} = Agent.run_agent(options, Models.session("session-1"), "go")
    events = Enum.reverse(Process.get(:lifecycle_events))
    check(Enum.any?(events, &(&1.kind == "run" and &1.phase == "end" and &1.outcome == "policy-denied")), "policy denial run outcome")
    policy = Enum.find(events, &(&1.kind == "policy" and &1.phase == "end"))
    check(policy != nil and policy.outcome == "policy-denied" and policy.error.code == "AGENT_POLICY_DENIED" and policy.error.category == "governance", "policy denial error")
  end

  defp parse_requests do
    Process.get(:otel_lifecycle_requests, []) |> Enum.reverse()
  end

  defp spans_from_requests do
    for req <- parse_requests(), String.ends_with?(req.url, "/v1/traces") do
      body = Json.parse!(req.body)
      payload = hd(body["resourceSpans"])
      scope = hd(payload["scopeSpans"])
      hd(scope["spans"])
    end
  end

  defp metric_requests do
    for req <- parse_requests(), String.ends_with?(req.url, "/v1/metrics") do
      Json.parse!(req.body)
    end
  end

  defp attrs_map(span) do
    Map.new(span["attributes"], fn item -> {item["key"], item["value"]["stringValue"]} end)
  end

  defp capture_transport do
    Process.put(:otel_lifecycle_requests, [])
    fn request ->
      Process.put(:otel_lifecycle_requests, [request | Process.get(:otel_lifecycle_requests, [])])
      {:ok, 200, ""}
    end
  end

  defp test_otel_topology_metrics_privacy do
    adapter = OtelLifecycle.new(transport: capture_transport(), service_name: "praxo-test")
    {:ok, result, _} = Agent.run_agent(options(adapter), Models.session("session-1"), "go")
    check(result.output == "done", "otel lifecycle result")
    spans = spans_from_requests()
    by_name = Enum.group_by(spans, & &1["name"])
    for name <- ["agent.run", "policy.evaluate", "model.generate", "model.attempt", "tool.invoke", "tool.attempt"] do
      check(length(Map.get(by_name, name, [])) > 0, "missing lifecycle span #{name}")
    end

    run = hd(by_name["agent.run"])
    model_action = hd(by_name["model.generate"])
    model_attempt = hd(by_name["model.attempt"])
    tool_action = hd(by_name["tool.invoke"])
    tool_attempt = hd(by_name["tool.attempt"])
    check(model_action["parentSpanId"] == run["spanId"], "model action parent")
    check(model_attempt["parentSpanId"] == model_action["spanId"], "model attempt parent")
    check(tool_action["parentSpanId"] == run["spanId"], "tool action parent")
    check(tool_attempt["parentSpanId"] == tool_action["spanId"], "tool attempt parent")

    for span <- spans do
      check(String.length(span["traceId"]) == 32, "span trace id shape")
      check(String.length(span["spanId"]) == 16, "span span id shape")
      check(String.to_integer(span["endTimeUnixNano"]) >= String.to_integer(span["startTimeUnixNano"]), "span duration")
      attrs = attrs_map(span)
      for key <- ["praxo.session.id", "praxo.run.id", "praxo.root_run.id", "praxo.parent_run.id", "praxo.action.id", "praxo.attempt.id", "tenantId"] do
        check(!Map.has_key?(attrs, key), "privacy leaked #{key}")
      end
    end

    run_attrs = attrs_map(run)
    check(run_attrs["praxo.outcome"] == "completed", "run outcome attr")
    check(run["status"]["code"] == 1, "run status ok")

    metrics = metric_requests() |> Enum.flat_map(fn body ->
      for rm <- body["resourceMetrics"], sm <- rm["scopeMetrics"], metric <- sm["metrics"], do: metric
    end)
    names = MapSet.new(Enum.map(metrics, & &1["name"]))
    for name <- Lifecycle.metrics(), do: check(MapSet.member?(names, name), "missing lifecycle metric #{name}")
    check(!MapSet.member?(names, "praxo.execution.failures"), "lifecycle recorded legacy failure metric")

    for metric <- metrics do
      points =
        cond do
          is_map(metric["sum"]) -> metric["sum"]["dataPoints"]
          is_map(metric["histogram"]) -> metric["histogram"]["dataPoints"]
          true -> []
        end
      for point <- points do
        attrs = Map.new(point["attributes"], fn item -> {item["key"], item["value"]["stringValue"]} end)
        check(Map.keys(attrs) -- ["outcome", "code", "category", "operation", "kind"] == [], "bounded metric labels")
        check(!Map.has_key?(attrs, "praxo.run.id"), "metric correlation label leaked")
      end
    end
  end

  defp test_correlation_opt_in do
    adapter = OtelLifecycle.new(transport: capture_transport(), include_correlation_ids: true)
    options = %{options(adapter) | policy: fn _ -> Models.decision(false, "no") end}
    {:error, "AGENT_POLICY_DENIED", _} = Agent.run_agent(options, Models.session("session-1"), "go")
    spans = spans_from_requests()
    run = Enum.find(spans, &(&1["name"] == "agent.run"))
    attrs = attrs_map(run)
    check(attrs["praxo.outcome"] == "policy-denied", "policy denial span outcome")
    check(attrs["praxo.session.id"] == "session-1", "correlation opt-in session")
    check(attrs["praxo.run.id"] != nil and attrs["praxo.run.id"] != "", "correlation opt-in run")
    check(run["status"]["code"] == 0, "policy denial status unset")
    policy = Enum.find(spans, &(&1["name"] == "policy.evaluate" and &1["status"]["code"] == 0))
    check(policy != nil, "policy denied policy span")
    policy_attrs = attrs_map(policy)
    check(policy_attrs["praxo.error.code"] == "AGENT_POLICY_DENIED" and policy_attrs["praxo.error.category"] == "governance", "policy denied error attrs")
  end

  defp test_w3c_propagation_links_and_parent do
    remote_trace = "0123456789abcdef0123456789abcdef"
    remote_span = "0123456789abcdef"
    headers = OtelLifecycle.w3c_inject(%{trace_id: remote_trace, span_id: remote_span, flags: "01", tracestate: "vendor=value"})
    check(headers["traceparent"] == "00-#{remote_trace}-#{remote_span}-01", "w3c inject traceparent")
    check(headers["tracestate"] == "vendor=value", "w3c inject tracestate")
    check(!Map.has_key?(headers, "baggage"), "w3c no baggage")
    context = OtelLifecycle.w3c_extract(Map.merge(headers, %{"baggage" => "tenant=secret"}))
    check(context.trace_id == remote_trace and context.span_id == remote_span and context.sampled == true, "w3c extract")

    invalid_raised =
      try do
        OtelLifecycle.w3c_extract(%{"traceparent" => "00-0123456789ABCDEF0123456789ABCDEF-0123456789abcdef-01"})
        false
      rescue
        error in Praxo.Error -> error.code == "OTEL_TRACEPARENT"
      end
    check(invalid_raised, "w3c uppercase rejected")

    link_span = "1111111111111111"
    parent_context = OtelLifecycle.w3c_extract(headers)

    adapter =
      OtelLifecycle.new(
        transport: capture_transport(),
        parent: parent_context,
        links: fn event ->
          if event.kind == "run", do: [%{trace_id: remote_trace, span_id: link_span}], else: []
        end
      )

    {:ok, _, _} = Agent.run_agent(options(adapter), Models.session("session-1"), "go")
    run = spans_from_requests() |> Enum.find(&(&1["name"] == "agent.run"))
    check(run["traceId"] == remote_trace, "run inherited trace id")
    check(run["parentSpanId"] == remote_span, "run inherited parent span")
    check(run["traceState"] == "vendor=value", "run inherited tracestate")
    check(hd(run["links"])["spanId"] == link_span, "run span link")
  end

  defp test_non_blocking_and_legacy_dedup do
    failing = OtelLifecycle.new(transport: fn _ -> raise "collector down" end)
    {:ok, result, _} = Agent.run_agent(options(failing), Models.session("session-1"), "go")
    check(result.output == "done", "non-blocking export")

    adapter = OtelLifecycle.new(transport: capture_transport())
    event = Models.event("tool.call", "s1", "run-1", %{"name" => "echo"})
    adapter = OtelLifecycle.emit(adapter, event)
    adapter = OtelLifecycle.emit(adapter, event)
    spans = spans_from_requests()
    check(length(spans) == 1 and hd(spans)["name"] == "praxo.tool.call", "legacy event projection dedup")

    adapter = OtelLifecycle.observe_lifecycle(adapter, Lifecycle.new_event("run", "start", %{run_id: "run-1"}))
    _ = OtelLifecycle.emit(adapter, event)
    check(length(spans_from_requests()) == 1, "legacy projection suppressed with lifecycle")
  end

  defp test_mode_validation do
    raised =
      try do
        OtelLifecycle.new(mode: "legacy")
        false
      rescue
        error in Praxo.Error -> error.code == "OTEL_LIFECYCLE_MODE"
      end
    check(raised, "lifecycle mode validation")
  end
end
