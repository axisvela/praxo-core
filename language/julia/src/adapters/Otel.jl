module Otel

using Dates
using ..Json
using ..Errors
using ..Models
using ..Runtime
using ..PraxoHttp
using ..Candidate: metric_labels
import ..Runtime: emit
import ..Correlation
import ..Lifecycle
import ..Lifecycle: LifecycleEvent, LIFECYCLE_MODE, LIFECYCLE_SPAN_NAMES

export OtelSink, otel_sink, OtelMetrics, otel_metrics, record_failure,
       LifecycleOtel, lifecycle_otel, lifecycle_otel_observe,
       lifecycle_otel_headers, lifecycle_otel_inject, lifecycle_otel_extract

const MAX_BODY = 512

struct OtelSink <: AbstractSink
    endpoint::String
    service_name::String
    allowed_data_keys::Vector{String}
    include_correlation_ids::Bool
    transport::Union{Nothing,Function}
    clock::Function
end

function otel_sink(endpoint::AbstractString;
                   service_name::AbstractString="praxo-core",
                   allowed_data_keys=String[],
                   include_correlation_ids::Bool=false,
                   transport=nothing,
                   clock=nothing)
    name = isempty(strip(String(service_name))) ? "praxo-core" : String(service_name)
    keys = String[String(key) for key in allowed_data_keys]
    return OtelSink(
        String(endpoint),
        name,
        keys,
        include_correlation_ids,
        transport,
        clock === nothing ? default_clock : clock,
    )
end

function default_clock()
    now = time()
    seconds = floor(Int, now)
    nanos = round(Int, (now - seconds) * 1_000_000_000)
    return normalize_time(seconds, nanos)
end

function normalize_time(seconds::Integer, nanos::Integer)
    value = Int(seconds)
    fraction = Int(nanos)
    value += div(fraction, 1_000_000_000)
    fraction = mod(fraction, 1_000_000_000)
    return (value, fraction)
end

function clock_parts(clock)
    clock === nothing && return default_clock()
    value = clock()
    if (value isa Tuple || value isa NamedTuple) && length(value) == 2
        return normalize_time(value[1], value[2])
    elseif value isa DateTime
        seconds = Dates.datetime2unix(value)
        nanos = Dates.millisecond(value) * 1_000_000
        return normalize_time(seconds, nanos)
    elseif value isa Real
        seconds = floor(Int, value)
        nanos = round(Int, (value - seconds) * 1_000_000_000)
        return normalize_time(seconds, nanos)
    end
    throw(PraxoError("OTEL_HTTP", "otel: invalid clock"))
end

function fnv1a(text::AbstractString, seed::UInt64)
    value = seed
    for byte in codeunits(text)
        value = xor(value, UInt64(byte))
        value *= UInt64(0x100000001b3)
    end
    return value
end

function stable_id(text::AbstractString)
    return lpad(string(fnv1a(text, UInt64(0xcbf29ce484222325)), base=16), 16, '0')
end

function attribute(key::AbstractString, value::AbstractString)
    return Dict{String,Any}(
        "key" => String(key),
        "value" => Dict{String,Any}("stringValue" => String(value)),
    )
end

function text_value(value)
    return value isa AbstractString ? String(value) : Json.stringify(value)
end

function payload(sink::OtelSink, event::Event, stamp::String)
    data_text = event.data === nothing ? "" : Json.stringify(event.data)
    key = string(
        event.session_id, "|",
        something(event.run_id, ""), "|",
        event.type, "|",
        stamp, "|",
        data_text,
    )
    trace_id = stable_id("trace-a:" * key) * stable_id("trace-b:" * key)
    span_id = stable_id("span:" * key)
    attributes = Any[attribute("praxo.event.type", event.type)]
    if sink.include_correlation_ids
        if !isempty(event.session_id)
            push!(attributes, attribute("praxo.session.id", event.session_id))
        end
        if event.run_id !== nothing && !isempty(event.run_id)
            push!(attributes, attribute("praxo.run.id", event.run_id))
        end
    end
    push!(attributes, attribute("praxo.event.at", stamp))
    if event.data isa AbstractDict
        for name in sink.allowed_data_keys
            haskey(event.data, name) || continue
            push!(attributes, attribute("praxo.event.data." * name,
                                        text_value(event.data[name])))
        end
    end
    span = Dict{String,Any}(
        "traceId" => trace_id,
        "spanId" => span_id,
        "name" => "praxo." * event.type,
        "kind" => 1,
        "startTimeUnixNano" => stamp,
        "endTimeUnixNano" => stamp,
        "attributes" => attributes,
    )
    return Dict{String,Any}(
        "resourceSpans" => Any[
            Dict{String,Any}(
                "resource" => Dict{String,Any}(
                    "attributes" => Any[attribute("service.name", sink.service_name)],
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

function bounded(body::AbstractString)
    text = String(body)
    length(text) > MAX_BODY && (text = first(text, MAX_BODY))
    return strip(text)
end

function response_parts(response)
    if response isa NamedTuple
        return (Int(response.status), String(response.body))
    elseif response isa Tuple
        return (Int(response[1]), String(response[2]))
    elseif response isa AbstractDict
        return (Int(response["status"]), String(get(response, "body", "")))
    end
    throw(PraxoError("OTEL_HTTP", "otel: transport returned an invalid response"))
end

function post(endpoint::String, body::String, headers::Dict{String,String})
    response = PraxoHttp.post(endpoint, body, headers)
    response === nothing &&
        throw(PraxoError("OTEL_HTTP", "otel request failed"))
    return response
end

function emit(sink::OtelSink, event::Event)
    endpoint = strip(sink.endpoint)
    isempty(endpoint) &&
        throw(PraxoError("OTEL_URL", "otel: endpoint is required"))
    seconds, nanos = clock_parts(sink.clock)
    stamp = string(Int(seconds) * 1_000_000_000 + Int(nanos))
    body = Json.stringify(payload(sink, event, stamp))
    headers = Dict{String,String}("content-type" => "application/json")
    response = sink.transport === nothing ?
        post(String(endpoint), body, headers) :
        sink.transport(String(endpoint), body, headers)
    status, response_body = response_parts(response)
    if 200 <= status < 300
        return nothing
    end
    throw(PraxoError("OTEL_HTTP",
        "otel: HTTP $(status): $(bounded(response_body))"))
end

struct OtelMetrics
    endpoint::String
    service_name::String
    transport::Union{Nothing,Function}
    clock::Function
end

function otel_metrics(endpoint::AbstractString="http://127.0.0.1:4318/v1/metrics";
                      service_name::AbstractString="praxo-core",
                      transport=nothing,
                      clock=nothing)
    name = isempty(strip(String(service_name))) ? "praxo-core" : String(service_name)
    effective = isempty(strip(String(endpoint))) ?
        "http://127.0.0.1:4318/v1/metrics" : String(endpoint)
    return OtelMetrics(
        effective,
        name,
        transport,
        clock === nothing ? default_clock : clock,
    )
end

function bounded_metric_labels(labels::AbstractDict)
    for key in keys(labels)
        name = String(key)
        name in ("code", "category", "operation") ||
            throw(ArgumentError("execution: unbounded metric label: $(name)"))
    end
    normalized = Dict{String,Any}()
    for field in ("code", "category", "operation")
        symbol = Symbol(field)
        haskey(labels, field) || haskey(labels, symbol) ||
            throw(ArgumentError("execution: missing metric label: $(field)"))
        value = haskey(labels, field) ? labels[field] : labels[symbol]
        value isa AbstractString && !isempty(String(value)) ||
            throw(ArgumentError("execution: missing metric label: $(field)"))
        normalized[field] = String(value)
    end
    return metric_labels(normalized)
end

function record_failure(metrics::OtelMetrics, labels::AbstractDict)
    safe = bounded_metric_labels(labels)
    endpoint = strip(metrics.endpoint)
    isempty(endpoint) &&
        throw(PraxoError("OTEL_URL", "otel: endpoint is required"))
    seconds, nanos = clock_parts(metrics.clock)
    stamp = string(Int(seconds) * 1_000_000_000 + Int(nanos))
    attributes = Any[
        attribute("code", safe.code),
        attribute("category", safe.category),
        attribute("operation", safe.operation),
    ]
    point = Dict{String,Any}(
        "attributes" => attributes,
        "startTimeUnixNano" => stamp,
        "timeUnixNano" => stamp,
        "asInt" => "1",
    )
    metric = Dict{String,Any}(
        "name" => "praxo.execution.failures",
        "description" => "Execution failures with bounded classification labels",
        "unit" => "{failure}",
        "sum" => Dict{String,Any}(
            "dataPoints" => Any[point],
            "aggregationTemporality" => 2,
            "isMonotonic" => true,
        ),
    )
    payload = Dict{String,Any}(
        "resourceMetrics" => Any[
            Dict{String,Any}(
                "resource" => Dict{String,Any}(
                    "attributes" => Any[
                        attribute("service.name", metrics.service_name),
                    ],
                ),
                "scopeMetrics" => Any[
                    Dict{String,Any}(
                        "scope" => Dict{String,Any}("name" => "praxo-core"),
                        "metrics" => Any[metric],
                    ),
                ],
            ),
        ],
    )
    body = Json.stringify(payload)
    headers = Dict{String,String}("content-type" => "application/json")
    response = metrics.transport === nothing ?
        post(String(endpoint), body, headers) :
        metrics.transport(String(endpoint), body, headers)
    status, response_body = response_parts(response)
    if 200 <= status < 300
        return nothing
    end
    throw(PraxoError("OTEL_HTTP",
        "otel: HTTP $(status): $(bounded(response_body))"))
end


include("OtelLifecycle.jl")

end
