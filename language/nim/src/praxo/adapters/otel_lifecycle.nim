import std/[json, strutils]
import ../lifecycle
import ../correlation/propagation
import ../correlation/support
import ./otel_sink

type
  LifecycleExport = object
    endpoint: string
    body: string
  OtelLifecycle* = ref object
    endpoint, metricsEndpoint, serviceName: string
    transport: OtelTransport
    includeIds: bool
    capacity: int
    queue: seq[LifecycleExport]
    remote: JsonNode
    links: JsonNode
    dropped*: int
    exportFailures*: int
    flushing: bool

proc attr(key, value: string): JsonNode =
  %*{"key": key, "value": {"stringValue": value}}

proc newOtelLifecycle*(endpoint: string, transport: OtelTransport,
                       metricsEndpoint: string = "",
                       serviceName: string = "praxo-core",
                       capacity: int = 256, includeCorrelationIds: bool = false,
                       traceparent: string = "", tracestate: string = "",
                       links: seq[string] = @[]): OtelLifecycle =
  if capacity < 1 or capacity > 65536:
    raise newException(ValueError, "invalid lifecycle export capacity")
  if transport.isNil or endpoint.len == 0:
    raise newException(ValueError, "lifecycle transport and endpoint required")
  result = OtelLifecycle(endpoint: endpoint, metricsEndpoint: metricsEndpoint,
    serviceName: serviceName, capacity: capacity, transport: transport,
    includeIds: includeCorrelationIds, links: newJArray())
  if traceparent.len > 0:
    result.remote = decodeObservation(%*{"traceparent": traceparent})
  if tracestate.len > 0:
    if traceparent.len == 0: failInvalid("tracestate requires traceparent")
    result.remote = decodeObservation(%*{
      "traceparent": traceparent, "tracestate": tracestate})
  if links.len > MAX_PROPAGATION_LINKS:
    failInvalid("too many observation links")
  for link in links:
    let parsed = validateTraceParent(%link)
    result.links.add(%*{"traceId": parsed["traceId"],
      "spanId": parsed["spanId"], "flags": parseHexInt(parsed["flags"].getStr())})

proc boundedCode(code: string): string =
  if code in ["OK", "AGENT_POLICY_DENIED", "AGENT_TOOL_NOT_ALLOWED",
    "AGENT_APPROVAL_DENIED", "AGENT_CANCELLED", "AGENT_ABORTED",
    "AGENT_DEADLINE_EXCEEDED", "AGENT_MAX_STEPS", "AGENT_MAX_TOKENS",
    "MODEL_ERROR", "TOOL_NOT_FOUND", "POLICY_ERROR", "PROVIDER_HTTP",
    "PROVIDER_TIMEOUT", "EXECUTION_INTERNAL"]: return code
  return "EXECUTION_INTERNAL"

proc enqueue(exporter: OtelLifecycle, endpoint: string, payload: JsonNode) =
  if endpoint.len == 0: return
  if exporter.queue.len >= exporter.capacity:
    inc exporter.dropped
    return
  exporter.queue.add(LifecycleExport(endpoint: endpoint, body: $payload))

proc metrics(exporter: OtelLifecycle, record: LifecycleRecord) =
  var attributes = newJArray()
  attributes.add(attr("code", boundedCode(record.code)))
  attributes.add(attr("category", if record.code == "OK": "none" else: "execution"))
  attributes.add(attr("operation", record.name))
  let stamp = $(record.atUnixNano + record.durationNano)
  let point = %*{"attributes": attributes, "timeUnixNano": stamp, "asInt": "1"}
  var values = newJArray()
  if record.name == "agent.run":
    values.add(%*{"name": "praxo.execution.runs", "sum": {
      "aggregationTemporality": 1, "isMonotonic": true, "dataPoints": [point]}})
    values.add(%*{"name": "praxo.execution.run.duration", "unit": "s",
      "histogram": {"aggregationTemporality": 1, "dataPoints": [{
        "attributes": attributes, "timeUnixNano": stamp, "count": "1",
        "sum": record.durationNano.float / 1_000_000_000.0}]}})
  elif record.name in ["model.attempt", "tool.attempt"]:
    values.add(%*{"name": "praxo.execution.attempts", "sum": {
      "aggregationTemporality": 1, "isMonotonic": true, "dataPoints": [point]}})
  if values.len > 0:
    exporter.enqueue(exporter.metricsEndpoint, %*{"resourceMetrics": [{
      "resource": {"attributes": [attr("service.name", exporter.serviceName)]},
      "scopeMetrics": [{"scope": {"name": "praxo-core"}, "metrics": values}]}]})

proc observe(exporter: OtelLifecycle, record: LifecycleRecord) =
  if record.phase != "end": return
  if record.name notin ["agent.run", "policy.evaluate", "model.generate",
      "model.attempt", "tool.invoke", "tool.attempt"]: return
  let localTrace = record.runId.replace("-", "")
  let spanId = record.id.replace("-", "")[0 ..< 16]
  let traceId = if exporter.remote.isNil: localTrace else: exporter.remote["traceId"].getStr()
  discard formatTraceParent(%traceId, %spanId, %"01")
  var attributes = newJArray()
  attributes.add(attr("praxo.execution.outcome", record.outcome))
  attributes.add(attr("praxo.execution.code", boundedCode(record.code)))
  if exporter.includeIds:
    for entry in [("praxo.run.id", record.runId), ("praxo.action.id", record.actionId),
                  ("praxo.attempt.id", record.attemptId)]:
      if entry[1].len > 0: attributes.add(attr(entry[0], entry[1]))
  let status = if record.outcome == "completed": 1
    elif record.outcome in ["failed", "timeout", "cancelled"]: 2 else: 0
  var span = %*{"traceId": traceId, "spanId": spanId, "name": record.name,
    "kind": 1, "startTimeUnixNano": $record.atUnixNano,
    "endTimeUnixNano": $(record.atUnixNano + record.durationNano),
    "attributes": attributes, "status": {"code": status}, "links": exporter.links}
  if record.parentId.len > 0:
    span["parentSpanId"] = %record.parentId.replace("-", "")[0 ..< 16]
  elif not exporter.remote.isNil:
    span["parentSpanId"] = exporter.remote["spanId"]
  if not exporter.remote.isNil and exporter.remote["tracestate"].kind == JString:
    span["traceState"] = exporter.remote["tracestate"]
  exporter.enqueue(exporter.endpoint, %*{"resourceSpans": [{
    "resource": {"attributes": [attr("service.name", exporter.serviceName)]},
    "scopeSpans": [{"scope": {"name": "praxo-core"}, "spans": [span]}]}]})
  exporter.metrics(record)

proc lifecycleObserver*(exporter: OtelLifecycle): LifecycleObserver =
  return proc(record: LifecycleRecord) = exporter.observe(record)

proc pending*(exporter: OtelLifecycle): int = exporter.queue.len

proc flush*(exporter: OtelLifecycle): bool =
  if exporter.flushing: return false
  exporter.flushing = true
  defer: exporter.flushing = false
  let batch = exporter.queue
  exporter.queue = @[]
  result = true
  for item in batch:
    try:
      let response = exporter.transport(item.endpoint, item.body,
        @[("content-type", "application/json")])
      if response.status < 200 or response.status >= 300:
        inc exporter.exportFailures
        result = false
    except CatchableError:
      inc exporter.exportFailures
      result = false
