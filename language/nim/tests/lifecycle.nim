import std/[json, options, sequtils, strutils]
import praxo
import praxo/adapters/otel_sink
import praxo/adapters/otel_lifecycle
import praxo/candidate

proc runLifecycleTests*() =
  var records: seq[LifecycleRecord]
  let tool = newTool("echo", "Echo", proc(arguments: JsonNode): JsonNode = arguments)
  let model = scriptedModel(@[
    newResponse(newMessageAssistant("", @[newToolCall("c1", "echo", %*{"text": "argument-private"})])),
    newResponse(newMessageAssistant("private-output"))])
  var options = newAgentOptions(model)
  options.tools = @[tool]
  options.allowedTools = @["echo"]
  options.policy = proc(action: Action): Decision = newDecision(true)
  options.lifecycleObserver = proc(record: LifecycleRecord) = records.add(record)
  let result = runAgent(options, newSession("session-private"), "private-prompt")
  assert result.output == "private-output" and tool.calls == 1
  var starts, ends: seq[LifecycleRecord]
  for record in records:
    if record.phase == "start": starts.add(record) else: ends.add(record)
  assert starts.len == ends.len and starts.len > 0
  for name in ["agent.run", "policy.evaluate", "model.generate", "model.attempt",
               "tool.invoke", "tool.attempt"]:
    assert records.anyIt(it.name == name and it.phase == "end" and it.outcome == "completed"),
      "missing lifecycle end " & name
  proc parentKind(kind, parent: string): bool =
    for start in starts:
      if start.name != kind or start.parentId.len == 0: continue
      for candidate in starts:
        if candidate.name == parent and candidate.id == start.parentId: return true
    return false
  assert parentKind("model.generate", "agent.run")
  assert parentKind("model.attempt", "model.generate")
  assert parentKind("tool.invoke", "agent.run")
  assert parentKind("tool.attempt", "tool.invoke")
  assert records.anyIt(it.name == "policy.evaluate" and it.parentId.len > 0)
  var capturedParent = ""
  for start in starts:
    if start.name == "model.generate": capturedParent = start.id
  assert capturedParent.len > 0

  var broken = newAgentOptions(staticModel("ok"))
  broken.lifecycleObserver = proc(record: LifecycleRecord) = raise newException(ValueError, "observer")
  assert runAgent(broken, newSession("s"), "p").output == "ok"

  records.setLen(0)
  var denied = newAgentOptions(staticModel("unused"))
  denied.policy = proc(action: Action): Decision = newDecision(false, "denied")
  denied.lifecycleObserver = proc(record: LifecycleRecord) = records.add(record)
  var deniedError = ""
  try:
    discard runAgent(denied, newSession("s"), "p")
  except PraxoError as error:
    deniedError = errorCode(error)
  assert deniedError == "AGENT_POLICY_DENIED"
  assert records.anyIt(it.name == "policy.evaluate" and it.phase == "end" and
    it.outcome == "policy-denied")
  assert not records.anyIt(it.name == "model.attempt" and it.phase == "end")

  records.setLen(0)
  var attempts = 0
  var retryOptions = newCandidateOptions(callbackModel(proc(request: Request): Response =
    inc attempts
    if attempts == 1: raisePraxo("PROVIDER_HTTP", "provider-private")
    return newResponse(newMessageAssistant("retried"))))
  retryOptions.allowNoPolicy = true
  retryOptions.options.allowedTools = @[]
  retryOptions.toolScope = some(newSeq[string]())
  retryOptions.options.lifecycleObserver = proc(record: LifecycleRecord) = records.add(record)
  let retryMiddleware: ModelMiddleware = proc(next: ModelHandler): ModelHandler {.closure.} =
    return proc(request: Request): Response {.closure.} =
      try: next(request)
      except CatchableError: next(request)
  retryOptions.modelMiddleware = @[retryMiddleware]
  assert runCandidate(retryOptions, newSession("s"), "p").output == "retried"
  let modelEnds = records.filterIt(it.name == "model.generate" and it.phase == "end")
  let attemptEnds = records.filterIt(it.name == "model.attempt" and it.phase == "end")
  assert modelEnds.len == 1 and attemptEnds.len == 2
  assert attemptEnds[0].actionId == attemptEnds[1].actionId and
    attemptEnds[0].actionId == modelEnds[0].actionId
  assert attemptEnds[0].attemptId != attemptEnds[1].attemptId

  var transportRequests = 0
  var lastBodies: seq[string]
  var transportStatus = 200
  let transport = proc(endpoint, body: string,
      headers: seq[(string, string)]): OtelResponse =
    inc transportRequests
    assert headers.anyIt(it[0] == "content-type" and it[1] == "application/json")
    assert endpoint.len > 0
    lastBodies.add(body)
    return OtelResponse(status: transportStatus, body: "x".repeat(2048))
  let traceparent = "00-12345678901234567890123456789012-1234567890123456-00"
  let link = "00-abcdefabcdefabcdefabcdefabcdefab-abcdefabcdefabcd-01"
  let adapter = newOtelLifecycle("http://127.0.0.1:4318/v1/traces", transport,
    metricsEndpoint = "http://127.0.0.1:4318/v1/metrics", includeCorrelationIds = true,
    traceparent = traceparent, tracestate = "vendor=value", links = @[link])
  records.setLen(0)
  var observed = newAgentOptions(scriptedModel(@[
    newResponse(newMessageAssistant("", @[newToolCall("c1", "echo", %*{"text": "argument-private"})])),
    newResponse(newMessageAssistant("private-output"))]))
  observed.tools = @[tool]
  observed.allowedTools = @["echo"]
  observed.policy = proc(action: Action): Decision = newDecision(true)
  observed.lifecycleObserver = adapter.lifecycleObserver()
  discard runAgent(observed, newSession("session-private"), "private-prompt")
  assert adapter.pending > 0 and transportRequests == 0
  assert adapter.flush()
  assert transportRequests >= 2
  let exported = lastBodies.join("")
  assert exported.contains("agent.run") and exported.contains("praxo.run.id")
  assert exported.contains("12345678901234567890123456789012")
  assert exported.contains("abcdefabcdefabcd")
  assert exported.contains("praxo.execution.runs")
  assert not exported.contains("private-prompt") and not exported.contains("private-output")
  assert not exported.contains("argument-private")

  let bounded = newOtelLifecycle("http://127.0.0.1:4318/v1/traces", transport,
    metricsEndpoint = "http://127.0.0.1:4318/v1/metrics", capacity = 1)
  for _ in 1 .. 8:
    lifecycleObserver(bounded)(LifecycleRecord(
      phase: "end", name: "agent.run", id: "10000000-0000-4000-8000-000000000001",
      runId: "12345678-1234-4123-8123-123456789012", outcome: "completed",
      code: "OK", category: "none", operation: "agent.run"))
  assert bounded.pending <= 1 and bounded.dropped >= 1

  transportStatus = 503
  let failing = newOtelLifecycle("http://127.0.0.1:4318/v1/traces", transport,
    metricsEndpoint = "http://127.0.0.1:4318/v1/metrics")
  lifecycleObserver(failing)(LifecycleRecord(
    phase: "end", name: "agent.run", id: "10000000-0000-4000-8000-000000000001",
    runId: "12345678-1234-4123-8123-123456789012", outcome: "completed",
    code: "OK", category: "none", operation: "agent.run"))
  assert not failing.flush() and failing.exportFailures >= 1
  var rejected = false
  try:
    discard newOtelLifecycle("http://127.0.0.1:4318/v1/traces", transport,
      traceparent = "00-00000000000000000000000000000000-1234567890123456-01")
  except CatchableError:
    rejected = true
  assert rejected
  echo "nim lifecycle OTLP tests passed"
