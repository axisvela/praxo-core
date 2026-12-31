defmodule Praxo.OtelLifecycle do
  @moduledoc "OpenTelemetry lifecycle-v1 observer and W3C trace propagator."

  alias Praxo.Correlation.Propagation
  alias Praxo.Lifecycle
  alias Praxo.LifecycleEvent

  defstruct mode: "lifecycle-v1",
            endpoint: "http://127.0.0.1:4318/v1/traces",
            metrics_endpoint: "http://127.0.0.1:4318/v1/metrics",
            service_name: "praxo-core",
            transport: nil,
            metrics_transport: nil,
            include_correlation_ids: false,
            allowed_data_keys: [],
            links: nil,
            parent: nil,
            table: nil,
            timeout: 10_000,
            __otel_lifecycle__: true

  def new(opts \\ []) do
    mode = opt(opts, :mode, "lifecycle-v1")
    if mode != "lifecycle-v1" do
      raise %Praxo.Error{code: "OTEL_LIFECYCLE_MODE", message: "otel: lifecycle mode must be lifecycle-v1"}
    end

    parent = build_parent(opts)
    table = :ets.new(:praxo_otel_lifecycle, [:set, :public])

    %__MODULE__{
      mode: "lifecycle-v1",
      endpoint: opt(opts, :endpoint, "http://127.0.0.1:4318/v1/traces"),
      metrics_endpoint: opt(opts, :metrics_endpoint, "http://127.0.0.1:4318/v1/metrics"),
      service_name: opt(opts, :service_name, "praxo-core"),
      transport: opt(opts, :transport, nil),
      metrics_transport: opt(opts, :metrics_transport, nil) || opt(opts, :transport, nil),
      include_correlation_ids: opt(opts, :include_correlation_ids, false) == true,
      allowed_data_keys: opt(opts, :allowed_data_keys, []),
      links: opt(opts, :links, nil),
      parent: parent,
      table: table,
      timeout: opt(opts, :timeout, 10_000)
    }
  end

  def observe_lifecycle(%__MODULE__{} = adapter, event) do
    try do
      event = normalize_event(event)

      case event.phase do
        "start" -> start_span(adapter, event)
        "end" -> end_span(adapter, event)
        _ -> :ok
      end

      :ets.insert(adapter.table, {{:meta, :lifecycle_seen}, true})
    rescue
      _ -> :ok
    catch
      _, _ -> :ok
    end

    adapter
  end

  def observe(adapter, event), do: observe_lifecycle(adapter, event)

  def emit(%__MODULE__{} = adapter, %Praxo.Event{} = event) do
    try do
      if lifecycle_seen?(adapter) do
        :ok
      else
        fingerprint = {event.kind, event.session_id, event.run_id, event.data}

        unless legacy_seen?(adapter, fingerprint) do
          :ets.insert(adapter.table, {{:legacy_seen, fingerprint}, true})
          export_legacy_event(adapter, event)
        end
      end
    rescue
      _ -> :ok
    catch
      _, _ -> :ok
    end

    adapter
  end

  def flush(%__MODULE__{} = adapter), do: adapter

  def with_headers(%__MODULE__{} = adapter, headers) do
    %{adapter | parent: w3c_extract(headers)}
  end

  def with_parent_context(%__MODULE__{} = adapter, context) when is_map(context) do
    %{adapter | parent: normalize_context(context)}
  end

  def with_parent_context(%__MODULE__{} = adapter, _context), do: adapter

  def new_w3c_propagator do
    %{inject: &w3c_inject/1, extract: &w3c_extract/1}
  end

  def propagator_inject(context), do: w3c_inject(context)
  def propagator_extract(headers), do: w3c_extract(headers)

  def w3c_inject(context) when is_map(context) do
    context = normalize_context(context)

    if context == nil do
      raise %Praxo.Error{code: "OTEL_TRACEPARENT", message: "otel: invalid traceparent"}
    end

    traceparent =
      Propagation.format_traceparent(context.trace_id, context.span_id, context.flags || "01")

    headers = %{"traceparent" => traceparent}

    case context.tracestate do
      nil -> headers
      "" -> headers
      value ->
        case Propagation.validate_tracestate(value) do
          [] -> headers
          state ->
            normalized = Enum.map_join(state, ",", fn item -> item["key"] <> "=" <> item["value"] end)
            Map.put(headers, "tracestate", normalized)
        end
    end
  rescue
    error in Praxo.Error ->
      raise %Praxo.Error{code: "OTEL_TRACEPARENT", message: "otel: invalid traceparent"}
  end

  def w3c_extract(headers) when is_map(headers) do
    lowered =
      Enum.reduce(headers, %{}, fn {key, value}, acc ->
        if not is_binary(key) or not is_binary(value) or Lifecycle.has_control?(value) do
          raise %Praxo.Error{code: "OTEL_TRACEPARENT", message: "otel: invalid traceparent"}
        end

        Map.put(acc, String.downcase(key), value)
      end)

    if Map.get(lowered, "traceparent") in [nil, ""] do
      nil
    else
      parsed = Propagation.decode_observation(lowered)

      %{
        trace_id: parsed["traceId"],
        span_id: parsed["spanId"],
        flags: parsed["flags"],
        sampled: parsed["sampled"],
        tracestate: if(parsed["tracestate"] == :null, do: nil, else: parsed["tracestate"])
      }
    end
  rescue
    _ ->
      raise %Praxo.Error{code: "OTEL_TRACEPARENT", message: "otel: invalid traceparent"}
  end

  def w3c_extract(_), do: raise(%Praxo.Error{code: "OTEL_TRACEPARENT", message: "otel: invalid traceparent"})

  defp normalize_event(%LifecycleEvent{} = event), do: event

  defp normalize_event(event) when is_map(event) do
    get = fn key ->
      Map.get(event, key, Map.get(event, Atom.to_string(key)))
    end

    error =
      case get.(:error) do
        %{} = map -> map
        _ -> nil
      end

    %LifecycleEvent{
      kind: get.(:kind) || "",
      phase: get.(:phase) || "",
      run_id: get.(:run_id) || get.(:runId) || "",
      root_run_id: get.(:root_run_id) || get.(:rootRunId) || "",
      parent_run_id: get.(:parent_run_id) || get.(:parentRunId) || "",
      action_id: get.(:action_id) || get.(:actionId) || "",
      attempt_id: get.(:attempt_id) || get.(:attemptId) || "",
      session_id: get.(:session_id) || get.(:sessionId) || "",
      at: get.(:at) || 0,
      outcome: get.(:outcome) || "",
      error: error
    }
  end

  defp span_key(event) do
    case event.kind do
      "run" -> {"run", event.run_id, "", ""}
      kind when kind in ["modelAction", "toolAction"] -> {kind, event.run_id, event.action_id, ""}
      kind -> {kind, event.run_id, event.action_id, event.attempt_id}
    end
  end

  defp start_span(adapter, event) do
    start_at = if is_integer(event.at) and event.at > 0, do: event.at, else: Lifecycle.now_ns()
    key = span_key(event)
    parent = parent_span(adapter, event)
    trace_id = if parent, do: parent.trace_id, else: new_trace_id()
    parent_span_id = if parent, do: parent.span_id, else: ""
    trace_state = if parent, do: Map.get(parent, :trace_state) || Map.get(parent, :tracestate), else: parent_trace_state(adapter)
    span_id = new_span_id()
    links = links_for(adapter, event)

    span = %{
      kind: event.kind,
      started_at: start_at,
      trace_id: trace_id,
      span_id: span_id,
      parent_span_id: parent_span_id,
      trace_state: trace_state,
      links: links,
      attributes: start_attributes(event, adapter.include_correlation_ids)
    }

    :ets.insert(adapter.table, {{:active, key}, span})
  end

  defp end_span(adapter, event) do
    key = span_key(event)

    case :ets.take(adapter.table, {:active, key}) do
      [{_, span}] ->
        end_at = max(event.at && if(is_integer(event.at), do: event.at, else: 0) || 0, span.started_at)
        end_at = if end_at <= 0, do: Lifecycle.now_ns(), else: end_at
        outcome = if event.outcome in Lifecycle.outcomes(), do: event.outcome, else: "unknown"
        attributes = end_attributes(span.attributes, outcome, event.error)
        status = status_for(outcome, event.error)
        span_payload = span_payload(event.kind, span, end_at, attributes, status)
        export_span(adapter, span_payload)
        record_metrics(adapter, event, span, end_at, outcome)

      _ ->
        :ok
    end
  end

  defp parent_span(adapter, %LifecycleEvent{kind: "run"}), do: adapter.parent

  defp parent_span(adapter, event) do
    candidates =
      case event.kind do
        "modelAttempt" -> [{"modelAction", event.run_id, event.action_id, ""}]
        "toolAttempt" -> [{"toolAction", event.run_id, event.action_id, ""}]
        "policy" -> [
          {"modelAction", event.run_id, event.action_id, ""},
          {"toolAction", event.run_id, event.action_id, ""},
          {"run", event.run_id, "", ""}
        ]
        kind when kind in ["modelAction", "toolAction"] -> [{"run", event.run_id, "", ""}]
        _ -> []
      end

    Enum.find_value(candidates, fn key ->
      case :ets.lookup(adapter.table, {:active, key}) do
        [{_, span}] -> span
        _ -> nil
      end
    end)
  end

  defp parent_trace_state(%__MODULE__{parent: nil}), do: nil
  defp parent_trace_state(%__MODULE__{parent: parent}), do: parent.tracestate

  defp links_for(adapter, event) do
    raw =
      case adapter.links do
        nil -> []
        fun when is_function(fun, 1) -> fun.(event)
        fun when is_function(fun, 2) -> fun.(adapter, event)
        list when is_list(list) -> list
        _ -> []
      end

    raw
    |> Enum.flat_map(fn item -> normalize_link(item) end)
  rescue
    _ -> []
  catch
    _, _ -> []
  end

  defp normalize_link(item) when is_map(item) do
    context = normalize_context(item)

    case context do
      nil -> []
      _ ->
        link = %{"traceId" => context.trace_id, "spanId" => context.span_id}
        link = if context.tracestate not in [nil, ""], do: Map.put(link, "traceState", context.tracestate), else: link
        [link]
    end
  end

  defp normalize_link(_), do: []

  defp normalize_context(context) when is_map(context) do
    get = fn key ->
      Map.get(context, key, Map.get(context, Atom.to_string(key)))
    end

    traceparent = get.(:traceparent)

    if is_binary(traceparent) and traceparent != "" do
      parsed = Propagation.validate_traceparent(traceparent)
      tracestate = get.(:tracestate)

      %{
        trace_id: parsed["traceId"],
        span_id: parsed["spanId"],
        flags: parsed["flags"],
        tracestate: normalize_trace_state(tracestate)
      }
    else
      trace_id = get.(:trace_id) || get.(:traceId)
      span_id = get.(:span_id) || get.(:spanId)
      flags = get.(:flags) || "01"

      if is_binary(trace_id) and is_binary(span_id) and
           Regex.match?(~r/\A[0-9a-f]{32}\z/, trace_id) and trace_id != String.duplicate("0", 32) and
           Regex.match?(~r/\A[0-9a-f]{16}\z/, span_id) and span_id != String.duplicate("0", 16) and
           is_binary(flags) and Regex.match?(~r/\A[0-9a-f]{2}\z/, flags) do
        %{
          trace_id: trace_id,
          span_id: span_id,
          flags: flags,
          tracestate: normalize_trace_state(get.(:tracestate))
        }
      else
        nil
      end
    end
  rescue
    _ -> nil
  end

  defp normalize_context(_), do: nil

  defp normalize_trace_state(nil), do: nil
  defp normalize_trace_state(""), do: nil

  defp normalize_trace_state(value) when is_binary(value) do
    parsed = Propagation.validate_tracestate(value)
    if parsed == [], do: nil, else: Enum.map_join(parsed, ",", fn item -> item["key"] <> "=" <> item["value"] end)
  rescue
    _ -> nil
  end

  defp normalize_trace_state(_), do: nil

  defp build_parent(opts) do
    headers = opt(opts, :headers, nil)
    trace_context = opt(opts, :trace_context, nil)
    parent = opt(opts, :parent, nil)

    cond do
      is_map(parent) -> normalize_context(parent)
      is_map(headers) -> w3c_extract(headers)
      is_map(trace_context) -> normalize_context(trace_context)
      true ->
        traceparent = opt(opts, :traceparent, nil)
        tracestate = opt(opts, :tracestate, nil)

        if is_binary(traceparent) and traceparent != "" do
          normalize_context(%{traceparent: traceparent, tracestate: tracestate})
        else
          nil
        end
    end
  end

  defp start_attributes(event, include_correlation) do
    base = [attribute("praxo.lifecycle.kind", event.kind), attribute("praxo.lifecycle.mode", "lifecycle-v1")]

    if include_correlation do
      base ++
        optional_attrs([
          {"praxo.session.id", event.session_id},
          {"praxo.run.id", event.run_id},
          {"praxo.root_run.id", event.root_run_id},
          {"praxo.parent_run.id", event.parent_run_id},
          {"praxo.action.id", event.action_id},
          {"praxo.attempt.id", event.attempt_id}
        ])
    else
      base
    end
  end

  defp end_attributes(attrs, outcome, error) do
    attrs = attrs ++ [attribute("praxo.outcome", outcome)]

    case error do
      %{} = map ->
        attrs ++
          optional_attrs([
            {"praxo.error.code", map_value(map, "code")},
            {"praxo.error.category", map_value(map, "category")},
            {"praxo.error.operation", map_value(map, "operation")}
          ])

      _ ->
        attrs
    end
  end

  defp map_value(map, key) do
    Map.get(map, key) || Map.get(map, String.to_atom(key))
  end

  defp optional_attrs(items) do
    Enum.flat_map(items, fn {key, value} ->
      if is_binary(value) and value != "", do: [attribute(key, value)], else: []
    end)
  end

  defp attribute(key, value), do: %{"key" => key, "value" => %{"stringValue" => to_string(value)}}

  defp status_for(outcome, error) do
    case outcome do
      "completed" -> %{"code" => 1}
      "cancelled" -> %{"code" => 2, "message" => "AGENT_CANCELLED"}
      value when value in ["failed", "timeout"] ->
        %{"code" => 2, "message" => bounded_error_code(error, value)}
      _ -> %{"code" => 0}
    end
  end

  defp bounded_error_code(error, outcome) do
    code = if is_map(error), do: map_value(error, "code"), else: nil

    cond do
      is_binary(code) and code != "" -> code
      outcome == "timeout" -> "AGENT_DEADLINE_EXCEEDED"
      true -> "EXECUTION_FAILED"
    end
  end

  defp span_payload(kind, span, end_at, attributes, status) do
    base = %{
      "traceId" => span.trace_id,
      "spanId" => span.span_id,
      "name" => Lifecycle.span_name(kind),
      "kind" => 1,
      "startTimeUnixNano" => Integer.to_string(span.started_at),
      "endTimeUnixNano" => Integer.to_string(end_at),
      "attributes" => attributes,
      "status" => status
    }

    base = if span.parent_span_id != "", do: Map.put(base, "parentSpanId", span.parent_span_id), else: base
    base = if span.trace_state not in [nil, ""], do: Map.put(base, "traceState", span.trace_state), else: base
    base = if span.links != [], do: Map.put(base, "links", span.links), else: base
    resource_span(base)
  end

  defp resource_span(span) do
    %{
      "resourceSpans" => [
        %{
          "resource" => %{"attributes" => [attribute("service.name", "praxo-core")]},
          "scopeSpans" => [
            %{"scope" => %{"name" => "praxo-core"}, "spans" => [span]}
          ]
        }
      ]
    }
  end

  defp export_span(adapter, payload) do
    send_body(adapter, adapter.endpoint, Praxo.Json.encode(payload), adapter.transport)
  end

  defp record_metrics(adapter, event, span, end_at, outcome) do
    stamp = Integer.to_string(end_at)

    case event.kind do
      "run" ->
        attrs = metric_attrs(event, outcome)
        seconds = max(0, end_at - span.started_at) / 1_000_000_000

        runs = %{
          "name" => "praxo.execution.runs",
          "description" => "Execution runs by bounded outcome",
          "unit" => "{run}",
          "sum" => %{
            "dataPoints" => [%{"attributes" => attrs, "startTimeUnixNano" => stamp, "timeUnixNano" => stamp, "asInt" => "1"}],
            "aggregationTemporality" => 2,
            "isMonotonic" => true
          }
        }

        duration = %{
          "name" => "praxo.execution.run.duration",
          "description" => "Execution run duration",
          "unit" => "s",
          "histogram" => %{
            "dataPoints" => [
              %{
                "attributes" => attrs,
                "startTimeUnixNano" => stamp,
                "timeUnixNano" => stamp,
                "count" => "1",
                "sum" => seconds,
                "bucketCounts" => ["1"],
                "explicitBounds" => []
              }
            ],
            "aggregationTemporality" => 2
          }
        }

        payload = %{
          "resourceMetrics" => [
            %{
              "resource" => %{"attributes" => [attribute("service.name", adapter.service_name)]},
              "scopeMetrics" => [%{"scope" => %{"name" => "praxo-core"}, "metrics" => [runs, duration]}]
            }
          ]
        }

        send_body(adapter, adapter.metrics_endpoint, Praxo.Json.encode(payload), adapter.metrics_transport)

      kind when kind in ["modelAttempt", "toolAttempt"] ->
        attrs = [attribute("kind", kind), attribute("outcome", outcome)]

        attempts = %{
          "name" => "praxo.execution.attempts",
          "description" => "Execution attempts by bounded kind and outcome",
          "unit" => "{attempt}",
          "sum" => %{
            "dataPoints" => [%{"attributes" => attrs, "startTimeUnixNano" => stamp, "timeUnixNano" => stamp, "asInt" => "1"}],
            "aggregationTemporality" => 2,
            "isMonotonic" => true
          }
        }

        payload = %{
          "resourceMetrics" => [
            %{
              "resource" => %{"attributes" => [attribute("service.name", adapter.service_name)]},
              "scopeMetrics" => [%{"scope" => %{"name" => "praxo-core"}, "metrics" => [attempts]}]
            }
          ]
        }

        send_body(adapter, adapter.metrics_endpoint, Praxo.Json.encode(payload), adapter.metrics_transport)

      _ ->
        :ok
    end
  end

  defp metric_attrs(event, outcome) do
    base = [attribute("outcome", outcome)]

    case event.error do
      %{} = map ->
        base ++
          optional_attrs([
            {"code", map_value(map, "code")},
            {"category", map_value(map, "category")},
            {"operation", map_value(map, "operation")}
          ])

      _ ->
        base
    end
  end

  defp export_legacy_event(adapter, event) do
    now = Lifecycle.now_ns()
    attrs = [attribute("praxo.event.type", event.kind)]

    attrs =
      if adapter.include_correlation_ids do
        attrs ++
          optional_attrs([
            {"praxo.session.id", event.session_id},
            {"praxo.run.id", event.run_id}
          ])
      else
        attrs
      end

    attrs =
      attrs ++
        [attribute("praxo.event.at", DateTime.utc_now() |> DateTime.to_iso8601())] ++
        Enum.flat_map(adapter.allowed_data_keys, fn key ->
          case event.data do
            %{} = data ->
              case Map.fetch(data, key) do
                {:ok, value} -> [attribute("praxo.event.data." <> to_string(key), legacy_text(value))]
                :error -> []
              end

            _ ->
              []
          end
        end)

    span = %{
      "traceId" => new_trace_id(),
      "spanId" => new_span_id(),
      "name" => "praxo." <> event.kind,
      "kind" => 1,
      "startTimeUnixNano" => Integer.to_string(now),
      "endTimeUnixNano" => Integer.to_string(now),
      "attributes" => attrs
    }

    send_body(adapter, adapter.endpoint, Praxo.Json.encode(resource_span(span)), adapter.transport)
  end

  defp legacy_text(value) when is_binary(value), do: value
  defp legacy_text(value), do: Praxo.Json.encode(value)

  defp send_body(adapter, url, body, transport) do
    try do
      case transport do
        fun when is_function(fun, 1) ->
          _ = fun.(%{method: "POST", url: url, headers: %{"content-type" => "application/json"}, body: body})

        nil ->
          http_post(adapter, url, body)
      end
    rescue
      _ -> :ok
    catch
      _, _ -> :ok
    end

    :ok
  end

  defp http_post(adapter, url, body) do
    :inets.start()
    :ssl.start()

    case :httpc.request(
           :post,
           {String.to_charlist(url), [{~c"content-type", ~c"application/json"}], ~c"application/json", body},
           [timeout: adapter.timeout, connect_timeout: adapter.timeout, autoredirect: false],
           [body_format: :binary, max_body_size: 16 * 1024 * 1024]
         ) do
      {:ok, _} -> :ok
      _ -> :ok
    end
  end

  defp lifecycle_seen?(adapter) do
    :ets.lookup(adapter.table, {:meta, :lifecycle_seen}) != []
  end

  defp legacy_seen?(adapter, fingerprint) do
    :ets.lookup(adapter.table, {:legacy_seen, fingerprint}) != []
  end

  defp new_trace_id, do: random_hex(16)
  defp new_span_id, do: random_hex(8)

  defp random_hex(bytes) do
    value = :crypto.strong_rand_bytes(bytes)

    if value == :binary.copy(<<0>>, bytes) do
      random_hex(bytes)
    else
      Base.encode16(value, case: :lower)
    end
  end

  defp opt(opts, key, default) when is_list(opts), do: Keyword.get(opts, key, default)

  defp opt(opts, key, default) when is_map(opts) do
    cond do
      Map.has_key?(opts, key) -> Map.get(opts, key)
      Map.has_key?(opts, Atom.to_string(key)) -> Map.get(opts, Atom.to_string(key))
      true -> default
    end
  end

  defp opt(_, _, default), do: default
end

defmodule Praxo.Adapters.OtelLifecycle do
  @moduledoc "Alias for Praxo.OtelLifecycle."

  def new(opts \\ []), do: Praxo.OtelLifecycle.new(opts)
  def observe_lifecycle(observer, event), do: Praxo.OtelLifecycle.observe_lifecycle(observer, event)
  def observe(observer, event), do: Praxo.OtelLifecycle.observe(observer, event)
  def emit(observer, event), do: Praxo.OtelLifecycle.emit(observer, event)
  def flush(observer), do: Praxo.OtelLifecycle.flush(observer)
  def with_headers(observer, headers), do: Praxo.OtelLifecycle.with_headers(observer, headers)
  def with_parent_context(observer, context), do: Praxo.OtelLifecycle.with_parent_context(observer, context)
  def new_w3c_propagator, do: Praxo.OtelLifecycle.new_w3c_propagator()
  def propagator_inject(context), do: Praxo.OtelLifecycle.w3c_inject(context)
  def propagator_extract(headers), do: Praxo.OtelLifecycle.w3c_extract(headers)
  def w3c_inject(context), do: Praxo.OtelLifecycle.w3c_inject(context)
  def w3c_extract(headers), do: Praxo.OtelLifecycle.w3c_extract(headers)
end
