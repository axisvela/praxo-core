import std/[json, strutils, times]

import ../errors
import ./http_budget
import ../jsonutil
import ../models
import ../runtime

type
  OtelResponse* = object
    status*: int
    body*: string

  OtelTransport* = proc(endpoint: string, body: string,
                        headers: seq[(string, string)]): OtelResponse {.closure.}

  OtelClock* = proc(): Time {.closure.}

  OtelConfig = ref object
    endpoint: string
    serviceName: string
    allowedDataKeys: seq[string]
    includeCorrelationIds: bool
    transport: OtelTransport
    clock: OtelClock
    timeoutMs: int

const
  maxBody = 512

proc bounded(body: string): string =
  if body.len > maxBody:
    return body[0 ..< maxBody]
  return body

proc unixNanos(at: Time): int64 =
  return at.toUnix * 1_000_000_000 + at.nanosecond.int64

proc stableId(text: string): string =
  var hash = 0xcbf29ce484222325'u64
  for byte in text:
    hash = hash xor uint64(ord(byte))
    hash = hash * 0x100000001b3'u64
  return toHex(hash, 16).toLowerAscii()

proc attribute(key: string, value: string): JsonNode =
  result = newJObject()
  result["key"] = %key
  var wrapped = newJObject()
  wrapped["stringValue"] = %value
  result["value"] = wrapped

proc textValue(value: JsonNode): string =
  if value.isNil:
    return ""
  if value.kind == JString:
    return value.getStr()
  return encodeJson(value)

proc payload(config: OtelConfig, event: Event, nanos: int64): JsonNode =
  let stamp = $nanos
  let dataText = if event.data.isNil: "" else: encodeJson(event.data)
  let key = event.sessionId & "|" & event.runId & "|" & event.kind & "|" &
            stamp & "|" & dataText
  let traceId = stableId("trace-a:" & key) & stableId("trace-b:" & key)
  let spanId = stableId("span:" & key)
  var attributes = newJArray()
  attributes.add(attribute("praxo.event.type", event.kind))
  if config.includeCorrelationIds:
    if event.sessionId.len > 0:
      attributes.add(attribute("praxo.session.id", event.sessionId))
    if event.runId.len > 0:
      attributes.add(attribute("praxo.run.id", event.runId))
  attributes.add(attribute("praxo.event.at", stamp))
  if not event.data.isNil and event.data.kind == JObject:
    for name in config.allowedDataKeys:
      if event.data.hasKey(name):
        attributes.add(attribute("praxo.event.data." & name,
                                 textValue(event.data[name])))
  var span = newJObject()
  span["traceId"] = %traceId
  span["spanId"] = %spanId
  span["name"] = %("praxo." & event.kind)
  span["kind"] = %1
  span["startTimeUnixNano"] = %stamp
  span["endTimeUnixNano"] = %stamp
  span["attributes"] = attributes
  var spans = newJArray()
  spans.add(span)
  var scope = newJObject()
  scope["name"] = %"praxo-core"
  scope["spans"] = spans
  var scopeSpans = newJArray()
  scopeSpans.add(scope)
  var resourceAttributes = newJArray()
  resourceAttributes.add(attribute("service.name", config.serviceName))
  var resource = newJObject()
  resource["attributes"] = resourceAttributes
  var resourceSpan = newJObject()
  resourceSpan["resource"] = resource
  resourceSpan["scopeSpans"] = scopeSpans
  var resourceSpans = newJArray()
  resourceSpans.add(resourceSpan)
  result = newJObject()
  result["resourceSpans"] = resourceSpans

proc post(config: OtelConfig, body: string,
          headers: seq[(string, string)]): OtelResponse =
  let response = boundedRequest(config.endpoint, "POST", headers, body,
    httpResponseLimit, config.timeoutMs, "OTEL_HTTP", "otel")
  result = OtelResponse(status: response.status, body: response.body)

proc send(config: OtelConfig, event: Event) =
  if config.endpoint.len == 0:
    raisePraxo("OTEL_URL", "otel: endpoint is required")
  let at = if config.clock != nil: config.clock() else: getTime()
  let body = encodeJson(payload(config, event, unixNanos(at)))
  let headers = @[("content-type", "application/json")]
  let response = if config.transport != nil:
      config.transport(config.endpoint, body, headers)
    else:
      config.post(body, headers)
  if response.status >= 200 and response.status < 300:
    return
  raisePraxo("OTEL_HTTP",
    "otel: HTTP " & $response.status & ": " & bounded(response.body))

proc newOtelSink*(endpoint: string, serviceName: string = "praxo-core",
                  allowedDataKeys: seq[string] = @[],
                  transport: OtelTransport = nil,
                  clock: OtelClock = nil,
                  timeoutMs: int = 10000,
                  includeCorrelationIds: bool = false): Sink =
  let config = OtelConfig(
    endpoint: endpoint.strip(),
    serviceName: if serviceName.len > 0: serviceName else: "praxo-core",
    allowedDataKeys: allowedDataKeys,
    includeCorrelationIds: includeCorrelationIds,
    transport: transport,
    clock: clock,
    timeoutMs: timeoutMs,
  )
  result = Sink()
  result.handler = proc(event: Event) =
    config.send(event)

type
  OtelMetrics* = ref object
    endpoint*: string
    serviceName*: string
    transport*: OtelTransport
    clock*: OtelClock
    timeoutMs*: int

const defaultOtelMetricsEndpoint = "http://127.0.0.1:4318/v1/metrics"
const metricLabelFields = ["code", "category", "operation"]

proc projectMetricLabels(labels: openArray[(string, string)]): seq[(string, string)] =
  for entry in labels:
    if entry[0] notin metricLabelFields:
      raise newException(ValueError,
        "execution: unbounded metric label: " & entry[0])
  var bounded: seq[(string, string)] = @[]
  for field in metricLabelFields:
    var value = ""
    var found = false
    for entry in labels:
      if entry[0] == field:
        value = entry[1]
        found = true
        break
    if not found or value.len == 0:
      raise newException(ValueError,
        "execution: missing metric label: " & field)
    bounded.add((field, value))
  return bounded

proc newOtelMetrics*(endpoint: string = defaultOtelMetricsEndpoint,
                     serviceName: string = "praxo-core",
                     transport: OtelTransport = nil,
                     clock: OtelClock = nil,
                     timeoutMs: int = 10000): OtelMetrics =
  return OtelMetrics(
    endpoint: endpoint.strip(),
    serviceName: if serviceName.len > 0: serviceName else: "praxo-core",
    transport: transport,
    clock: clock,
    timeoutMs: timeoutMs,
  )

proc metricsPayload(labels: seq[(string, string)], serviceName: string,
                    nanos: int64): JsonNode =
  let stamp = $nanos
  var attributes = newJArray()
  for entry in labels:
    attributes.add(attribute(entry[0], entry[1]))
  var point = newJObject()
  point["attributes"] = attributes
  point["startTimeUnixNano"] = %stamp
  point["timeUnixNano"] = %stamp
  point["asInt"] = %"1"
  var dataPoints = newJArray()
  dataPoints.add(point)
  var sum = newJObject()
  sum["dataPoints"] = dataPoints
  sum["aggregationTemporality"] = %2
  sum["isMonotonic"] = %true
  var metric = newJObject()
  metric["name"] = %"praxo.execution.failures"
  metric["description"] = %"Execution failures with bounded classification labels"
  metric["unit"] = %"{failure}"
  metric["sum"] = sum
  var metricsList = newJArray()
  metricsList.add(metric)
  var scope = newJObject()
  scope["name"] = %"praxo-core"
  var scopeMetric = newJObject()
  scopeMetric["scope"] = scope
  scopeMetric["metrics"] = metricsList
  var scopeMetrics = newJArray()
  scopeMetrics.add(scopeMetric)
  var resourceAttributes = newJArray()
  resourceAttributes.add(attribute("service.name", serviceName))
  var resource = newJObject()
  resource["attributes"] = resourceAttributes
  var resourceMetric = newJObject()
  resourceMetric["resource"] = resource
  resourceMetric["scopeMetrics"] = scopeMetrics
  var resourceMetrics = newJArray()
  resourceMetrics.add(resourceMetric)
  result = newJObject()
  result["resourceMetrics"] = resourceMetrics

proc postMetrics(metrics: OtelMetrics, body: string,
                 headers: seq[(string, string)]): OtelResponse =
  let response = boundedRequest(metrics.endpoint, "POST", headers, body,
    httpResponseLimit, metrics.timeoutMs, "OTEL_HTTP", "otel")
  result = OtelResponse(status: response.status, body: response.body)

proc recordFailure*(metrics: OtelMetrics, labels: openArray[(string, string)]) =
  let bounded = projectMetricLabels(labels)
  if metrics.endpoint.len == 0:
    raisePraxo("OTEL_URL", "otel: endpoint is required")
  let at = if metrics.clock != nil: metrics.clock() else: getTime()
  let body = encodeJson(metricsPayload(bounded, metrics.serviceName,
    unixNanos(at)))
  let headers = @[("content-type", "application/json")]
  let response = if metrics.transport != nil:
      metrics.transport(metrics.endpoint, body, headers)
    else:
      metrics.postMetrics(body, headers)
  if response.status >= 200 and response.status < 300:
    return
  raisePraxo("OTEL_HTTP",
    "otel: HTTP " & $response.status & ": " & bounded(response.body))
