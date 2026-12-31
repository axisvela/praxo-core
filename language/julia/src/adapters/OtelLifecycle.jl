mutable struct LifecycleOtel
    mode::String
    endpoint::String
    metrics_endpoint::String
    service_name::String
    include_correlation_ids::Bool
    links::Union{Nothing,Function}
    transport::Function
    metrics_transport::Union{Nothing,Function}
    clock::Function
    parent_traceparent::Union{Nothing,String}
    parent_tracestate::Union{Nothing,String}
    active::Dict{Any,Any}
    sequence::Int
    last_trace_id::String
    last_span_id::String
    last_tracestate::Union{Nothing,String}
    export_failures::Int
end

function lifecycle_otel(; transport=nothing,
                        mode::AbstractString=LIFECYCLE_MODE,
                        endpoint::AbstractString="http://127.0.0.1:4318/v1/traces",
                        metrics_endpoint::AbstractString="http://127.0.0.1:4318/v1/metrics",
                        service_name::AbstractString="praxo-core",
                        include_correlation_ids::Bool=false,
                        links=nothing,
                        metrics_transport=nothing,
                        clock=nothing,
                        parent_traceparent=nothing,
                        parent_tracestate=nothing)
    transport === nothing &&
        throw(PraxoError("OTEL_LIFECYCLE_TRACER_REQUIRED",
                         "otel: lifecycle tracer provider is required"))
    mode_text = isempty(mode) ? LIFECYCLE_MODE : String(mode)
    mode_text == LIFECYCLE_MODE ||
        throw(PraxoError("OTEL_LIFECYCLE_MODE",
                         "otel: lifecycle mode must be lifecycle-v1"))
    return LifecycleOtel(
        mode_text, String(endpoint), String(metrics_endpoint),
        isempty(strip(String(service_name))) ? "praxo-core" : String(service_name),
        include_correlation_ids, links, transport, metrics_transport,
        clock === nothing ? default_clock : clock,
        parent_traceparent === nothing ? nothing : String(parent_traceparent),
        parent_tracestate === nothing ? nothing : String(parent_tracestate),
        Dict{Any,Any}(), 0, "", "", nothing, 0,
    )
end

function _lifecycle_span_name(kind::AbstractString)
    return get(LIFECYCLE_SPAN_NAMES, String(kind), "execution.unknown")
end

function _lifecycle_key(event::LifecycleEvent)
    kind = event.kind
    action_id = kind == "run" ? "" : event.action_id
    attempt_id = kind in ("run", "modelAction", "toolAction") ? "" : event.attempt_id
    return (kind, event.run_id, action_id, attempt_id)
end

function _lifecycle_nanos(adapter::LifecycleOtel, at::Float64)
    at > 0 && return max(0, round(Int64, at * 1_000_000_000))
    seconds, nanos = clock_parts(adapter.clock)
    return max(Int64(0), Int64(seconds) * 1_000_000_000 + Int64(nanos))
end

function _lifecycle_new_trace_id(adapter::LifecycleOtel, seed::AbstractString)
    adapter.sequence += 1
    key = string(seed, "|", adapter.sequence, "|", time_ns())
    trace_id = stable_id("trace-a:" * key) * stable_id("trace-b:" * key)
    trace_id == "0" ^ 32 && (trace_id = "1" * 32)
    return trace_id
end

function _lifecycle_new_span_id(adapter::LifecycleOtel, seed::AbstractString)
    adapter.sequence += 1
    key = string(seed, "|span|", adapter.sequence, "|", time_ns())
    span_id = stable_id(key)
    span_id == "0" ^ 16 && (span_id = "1" * 16)
    return span_id
end

function _lifecycle_parent(adapter::LifecycleOtel, key, event::LifecycleEvent)
    kind, run_id, action_id, _ = key
    candidates = Tuple{String,String,String,String}[]
    if kind == "modelAttempt"
        push!(candidates, ("modelAction", run_id, action_id, ""))
    elseif kind == "toolAttempt"
        push!(candidates, ("toolAction", run_id, action_id, ""))
    elseif kind == "policy"
        push!(candidates, ("modelAction", run_id, action_id, ""))
        push!(candidates, ("toolAction", run_id, action_id, ""))
        push!(candidates, ("run", run_id, "", ""))
    elseif kind in ("modelAction", "toolAction")
        push!(candidates, ("run", run_id, "", ""))
    end
    for candidate in candidates
        haskey(adapter.active, candidate) || continue
        active = adapter.active[candidate]
        return (String(active["trace_id"]), String(active["span_id"]))
    end
    return nothing
end

function _lifecycle_start_correlation(adapter::LifecycleOtel)
    tp = adapter.parent_traceparent
    ts = adapter.parent_tracestate
    tp === nothing && return (nothing, nothing, nothing)
    parsed = Correlation.validate_traceparent(tp)
    state = nothing
    if ts !== nothing
        parsed_state = Correlation.validate_tracestate(ts)
        if !isempty(parsed_state)
            state = join(["$(item["key"])=$(item["value"])" for item in parsed_state], ",")
        end
    end
    return (String(parsed["traceId"]), String(parsed["spanId"]), state)
end

function _lifecycle_link_values(adapter::LifecycleOtel, event::LifecycleEvent)
    adapter.links === nothing && return Any[]
    links = try
        adapter.links(event)
    catch
        Any[]
    end
    links === nothing && return Any[]
    result = Any[]
    for link in links
        trace_id = ""
        span_id = ""
        state = ""
        if link isa AbstractDict
            trace_id = String(get(link, "traceId", get(link, "trace_id", "")))
            span_id = String(get(link, "spanId", get(link, "span_id", "")))
            state = String(get(link, "traceState", get(link, "tracestate", "")))
        elseif link isa NamedTuple
            trace_id = String(get(link, :traceId, get(link, :trace_id, "")))
            span_id = String(get(link, :spanId, get(link, :span_id, "")))
            state = String(get(link, :traceState, get(link, :tracestate, "")))
        end
        length(trace_id) == 32 && length(span_id) == 16 || continue
        item = Dict{String,Any}("traceId" => trace_id, "spanId" => span_id)
        isempty(state) || (item["traceState"] = state)
        push!(result, item)
    end
    return result
end

function _lifecycle_attributes(adapter::LifecycleOtel, event::LifecycleEvent)
    attributes = Any[
        attribute("praxo.lifecycle.kind", event.kind),
        attribute("praxo.lifecycle.mode", LIFECYCLE_MODE),
    ]
    if adapter.include_correlation_ids
        event.session_id == "" ||
            push!(attributes, attribute("praxo.session.id", event.session_id))
        event.run_id == "" ||
            push!(attributes, attribute("praxo.run.id", event.run_id))
        event.root_run_id == "" ||
            push!(attributes, attribute("praxo.root_run.id", event.root_run_id))
        event.parent_run_id == "" ||
            push!(attributes, attribute("praxo.parent_run.id", event.parent_run_id))
        event.action_id == "" ||
            push!(attributes, attribute("praxo.action.id", event.action_id))
        event.attempt_id == "" ||
            push!(attributes, attribute("praxo.attempt.id", event.attempt_id))
    end
    return attributes
end

function _lifecycle_export(adapter::LifecycleOtel, transport, endpoint::String,
                           payload::Any)
    body = Json.stringify(payload)
    headers = Dict{String,String}("content-type" => "application/json")
    try
        response = transport(endpoint, body, headers)
        status, _ = response_parts(response)
        200 <= status < 300 || (adapter.export_failures += 1)
    catch
        adapter.export_failures += 1
    end
    return nothing
end

function _lifecycle_trace_payload(adapter::LifecycleOtel, span::Any)
    return Dict{String,Any}(
        "resourceSpans" => Any[
            Dict{String,Any}(
                "resource" => Dict{String,Any}(
                    "attributes" => Any[attribute("service.name", adapter.service_name)],
                ),
                "scopeSpans" => Any[
                    Dict{String,Any}(
                        "scope" => Dict{String,Any}("name" => "praxo-core"),
                        "spans" => Any[span],
                    ),
                ],
            ),
        ],
    )
end

function _lifecycle_metric_payload(adapter::LifecycleOtel, name::String,
                                   attributes::Vector{Any}, value::Real;
                                   kind::String="counter")
    stamp = string(_lifecycle_nanos(adapter, 0.0))
    point = if kind == "histogram"
        Dict{String,Any}(
            "attributes" => attributes,
            "startTimeUnixNano" => stamp,
            "timeUnixNano" => stamp,
            "count" => "1",
            "sum" => Float64(value),
            "bucketCounts" => Any["1"],
            "explicitBounds" => Any[],
        )
    else
        Dict{String,Any}(
            "attributes" => attributes,
            "startTimeUnixNano" => stamp,
            "timeUnixNano" => stamp,
            "asInt" => string(Int(value)),
        )
    end
    body = if kind == "histogram"
        Dict{String,Any}(
            "name" => name,
            "description" => "Lifecycle observation metric",
            "unit" => "s",
            "histogram" => Dict{String,Any}(
                "dataPoints" => Any[point],
                "aggregationTemporality" => 2,
            ),
        )
    else
        Dict{String,Any}(
            "name" => name,
            "description" => "Lifecycle observation metric",
            "unit" => "{count}",
            "sum" => Dict{String,Any}(
                "dataPoints" => Any[point],
                "aggregationTemporality" => 2,
                "isMonotonic" => true,
            ),
        )
    end
    return Dict{String,Any}(
        "resourceMetrics" => Any[
            Dict{String,Any}(
                "resource" => Dict{String,Any}(
                    "attributes" => Any[attribute("service.name", adapter.service_name)],
                ),
                "scopeMetrics" => Any[
                    Dict{String,Any}(
                        "scope" => Dict{String,Any}("name" => "praxo-core"),
                        "metrics" => Any[body],
                    ),
                ],
            ),
        ],
    )
end

function _lifecycle_record_metrics(adapter::LifecycleOtel, active, event::LifecycleEvent)
    transport = adapter.metrics_transport === nothing ?
        adapter.transport : adapter.metrics_transport
    attributes = Any[]
    if event.kind == "run"
        push!(attributes, attribute("outcome", event.outcome))
        if event.error !== nothing
            push!(attributes, attribute("code", event.error.code))
            push!(attributes, attribute("category", event.error.category))
            push!(attributes, attribute("operation", event.error.operation))
        end
        _lifecycle_export(adapter, transport, adapter.metrics_endpoint,
            _lifecycle_metric_payload(adapter, "praxo.execution.runs",
                                      attributes, 1))
        elapsed = max(0.0, Float64(event.at) - Float64(active["started_at"]))
        _lifecycle_export(adapter, transport, adapter.metrics_endpoint,
            _lifecycle_metric_payload(adapter, "praxo.execution.run.duration",
                                      attributes, elapsed; kind="histogram"))
    elseif event.kind in ("modelAttempt", "toolAttempt")
        push!(attributes, attribute("kind", event.kind))
        push!(attributes, attribute("outcome", event.outcome))
        _lifecycle_export(adapter, transport, adapter.metrics_endpoint,
            _lifecycle_metric_payload(adapter, "praxo.execution.attempts",
                                      attributes, 1))
    end
    return nothing
end

function lifecycle_otel_observe(adapter::LifecycleOtel, event::LifecycleEvent)
    event.phase == "start" && return _lifecycle_observe_start(adapter, event)
    event.phase == "end" && return _lifecycle_observe_end(adapter, event)
    return nothing
end

function _lifecycle_observe_start(adapter::LifecycleOtel, event::LifecycleEvent)
    key = _lifecycle_key(event)
    start_ns = _lifecycle_nanos(adapter, event.at)
    trace_id = ""
    parent_span_id = ""
    tracestate_value = nothing
    if event.kind == "run"
        incoming_tp = event.traceparent === nothing ?
            adapter.parent_traceparent : event.traceparent
        incoming_ts = event.tracestate === nothing ?
            adapter.parent_tracestate : event.tracestate
        if incoming_tp !== nothing
            parsed = Correlation.validate_traceparent(incoming_tp)
            trace_id = String(parsed["traceId"])
            parent_span_id = String(parsed["spanId"])
            if incoming_ts !== nothing
                parsed_state = Correlation.validate_tracestate(incoming_ts)
                if !isempty(parsed_state)
                    tracestate_value = join(["$(item["key"])=$(item["value"])"
                                             for item in parsed_state], ",")
                end
            end
        else
            trace_id = _lifecycle_new_trace_id(adapter, "run:" * event.run_id)
        end
    else
        parent = _lifecycle_parent(adapter, key, event)
        if parent !== nothing
            trace_id, parent_span_id = parent
        else
            run_key = ("run", event.run_id, "", "")
            if haskey(adapter.active, run_key)
                trace_id = String(adapter.active[run_key]["trace_id"])
            else
                trace_id = _lifecycle_new_trace_id(adapter, event.kind * ":" * event.run_id)
            end
        end
    end
    span_id = _lifecycle_new_span_id(adapter, join(string.(key), "|"))
    links = _lifecycle_link_values(adapter, event)
    span = Dict{String,Any}()
    span["traceId"] = trace_id
    span["spanId"] = span_id
    isempty(parent_span_id) || (span["parentSpanId"] = parent_span_id)
    span["name"] = _lifecycle_span_name(event.kind)
    span["kind"] = 1
    span["startTimeUnixNano"] = string(start_ns)
    span["attributes"] = _lifecycle_attributes(adapter, event)
    isempty(links) || (span["links"] = links)
    adapter.active[key] = Dict{String,Any}(
        "trace_id" => trace_id,
        "span_id" => span_id,
        "parent_span_id" => parent_span_id,
        "started_at" => Float64(event.at > 0 ? event.at :
            (clock_parts(adapter.clock)[1] + clock_parts(adapter.clock)[2] / 1e9)),
        "start_ns" => start_ns,
        "span" => span,
        "event" => event,
        "tracestate" => tracestate_value === nothing ? "" : tracestate_value,
    )
    if event.kind == "run"
        adapter.last_trace_id = trace_id
        adapter.last_span_id = span_id
        adapter.last_tracestate = tracestate_value
    end
    return nothing
end

function _lifecycle_observe_end(adapter::LifecycleOtel, event::LifecycleEvent)
    key = _lifecycle_key(event)
    haskey(adapter.active, key) || return nothing
    active = pop!(adapter.active, key)
    start_ns = Int64(active["start_ns"])
    end_ns = max(start_ns, _lifecycle_nanos(adapter, event.at))
    span = active["span"]
    span["endTimeUnixNano"] = string(end_ns)
    attributes = span["attributes"]
    push!(attributes, attribute("praxo.outcome", event.outcome))
    if event.error !== nothing
        push!(attributes, attribute("praxo.error.code", event.error.code))
        push!(attributes, attribute("praxo.error.category", event.error.category))
        push!(attributes, attribute("praxo.error.operation", event.error.operation))
    end
    status_code = if event.outcome == "completed"
        1
    elseif event.outcome in ("failed", "timeout", "cancelled")
        2
    else
        0
    end
    status_message = ""
    if status_code == 2
        if event.error !== nothing && !isempty(event.error.code)
            status_message = event.error.code
        elseif event.outcome == "cancelled"
            status_message = "AGENT_CANCELLED"
        elseif event.outcome == "timeout"
            status_message = "AGENT_DEADLINE_EXCEEDED"
        else
            status_message = "EXECUTION_FAILED"
        end
    end
    span["status"] = isempty(status_message) ?
        Dict{String,Any}("code" => status_code) :
        Dict{String,Any}("code" => status_code, "message" => status_message)
    _lifecycle_export(adapter, adapter.transport, adapter.endpoint,
                      _lifecycle_trace_payload(adapter, span))
    _lifecycle_record_metrics(adapter, active, event)
    return nothing
end

(adapter::LifecycleOtel)(event::LifecycleEvent) =
    lifecycle_otel_observe(adapter, event)

function lifecycle_otel_headers(adapter::LifecycleOtel)
    isempty(adapter.last_trace_id) && return Dict{String,String}()
    traceparent = Correlation.format_traceparent(adapter.last_trace_id,
                                                 adapter.last_span_id, "01")
    headers = Dict{String,String}("traceparent" => traceparent)
    if adapter.last_tracestate !== nothing && !isempty(adapter.last_tracestate)
        parsed = Correlation.validate_tracestate(adapter.last_tracestate)
        if !isempty(parsed)
            headers["tracestate"] = join(["$(item["key"])=$(item["value"])"
                                          for item in parsed], ",")
        end
    end
    return headers
end

function lifecycle_otel_inject(trace_id::AbstractString, span_id::AbstractString;
                               flags::AbstractString="01", tracestate=nothing)
    return Correlation.encode_observation(String(trace_id), String(span_id),
                                          String(flags),
                                          tracestate === nothing ? nothing : String(tracestate))
end

function lifecycle_otel_extract(headers)
    return Correlation.decode_observation(headers)
end
