import std/json
import std/options
import std/strutils
import std/times

import praxo
import praxo/adapters/anthropic
import praxo/adapters/gemini
import praxo/adapters/http_budget
import praxo/adapters/otel_sink
import praxo/candidate
import praxo/retriever
import praxo/delegation
import praxo/experimental/portable_config
import ./portable_shared_config_tests
import ./http_budget_fixture_tests
import ./spec04_run
import ./spec05_run
import ./lifecycle

if handleHttpFixtureCommandLine():
  quit(0)

proc testJson() =
  let value = parseJsonText("""{"name":"echo","input":{"text":"hi"}}""")
  assert getString(value, "name") == "echo"
  let other = parseJsonText("""{"input":{"text":"hi"},"name":"echo"}""")
  assert jsonEquals(value, other)
  let roundtrip = parseJsonText(encodeJson(value))
  assert jsonEquals(value, roundtrip)

proc testToolcall() =
  let call = parseToolCall("""{"name":"echo","input":{"text":"hi"}}""")
  assert call.isSome
  assert call.get().name == "echo"
  assert parseToolCall("plain text").isNone
  let xml = parseToolCall("""<tool_call name="echo">{"text":"hi"}</tool_call>""")
  assert xml.isSome and xml.get().name == "echo"
  let tag = parseToolCall("""<echo.echo>{"text":"hi"}</echo.echo>""")
  assert tag.isSome and tag.get().name == "echo.echo"
  let plain = parseToolCall("""echo.run {"text":"hi"}""")
  assert plain.isSome and plain.get().name == "echo.run"
  assert stripToolCallMarkup("""hello<tool_call name="echo">{"text":"hi"}</tool_call>world""") == "helloworld"

proc testJsonschema() =
  let schema = parseJsonText("""{"type":"object","properties":{"name":{"type":"string"}},"required":["name"]}""")
  assert validateSchema(schema, parseJsonText("""{"name":"ok"}""")).len == 0
  let errors = validateSchema(schema, parseJsonText("{}"))
  assert errors.len == 1
  assert errors[0].path == "$.name"
  let pattern = parseJsonText("""{"type":"string","pattern":"^a+$"}""")
  assert validateSchema(pattern, %"aaa").len == 0
  assert validateSchema(pattern, %"b").len == 1
  let untypedEnum = parseJsonText("""{"enum":["a",null,{"x":1},[1]]}""")
  assert validateSchema(untypedEnum, %"a").len == 0
  assert validateSchema(untypedEnum, newJNull()).len == 0
  assert validateSchema(untypedEnum, parseJsonText("""{"x":1.0}""")).len == 0
  assert validateSchema(untypedEnum, parseJsonText("""[1.0]""")).len == 0
  assert validateSchema(untypedEnum, %"b").len == 1
  assert validateSchema(parseJsonText("""{"enum":[]}"""), %"b").len == 0
  let numberEnum = parseJsonText("""{"type":"number","enum":[1]}""")
  assert validateSchema(numberEnum, %1.0).len == 0
  assert validateSchema(numberEnum, %true).len == 1
  assert validateSchema(parseJsonText("""{"type":"object","enum":[{"x":1}]}"""),
    parseJsonText("""{"x":1.0}""")).len == 0
  assert validateSchema(parseJsonText("""{"type":"number","minimum":1.5}"""), %1).len == 1
  let digit = parseJsonText("""{"type":"string","pattern":"^\\d{4}-\\d{2}-\\d{2}$"}""")
  assert validateSchema(digit, %"2026-12-19").len == 0
  assert validateSchema(digit, %"2026-12").len == 1
  let invalid = parseJsonText("""{"type":"string","pattern":"("}""")
  assert validateSchema(invalid, %"a")[0].message.contains("invalid pattern")

proc testPlugin() =
  let raw = """{"schemaVersion":1,"id":"com.example.echo","version":"1.0.0","kind":"tool.provider.v1","entrypoint":{"type":"process","command":"echo"},"protocol":"jsonrpc-2","capabilities":["echo"],"permissions":{},"limits":{},"health":{},"isolation":"process"}"""
  let manifest = parseManifest(raw)
  assert manifest.id == "com.example.echo"
  var valid = true
  try:
    discard parseManifest(raw & "{}")
  except PraxoError:
    valid = false
  assert not valid

proc testMemory() =
  let store = newMemoryStore()
  discard store.memoryPut("s1", newMemoryRecord("m1", "event", "Alpha", "2026-01-01T00:00:00Z"))
  discard store.memoryPut("s1", newMemoryRecord("m2", "event", "beta", "2026-01-02T00:00:00Z"))
  discard store.memoryPut("s1", newMemoryRecord("m3", "decision", "ALPHABET", "2026-01-03T00:00:00Z"))
  let records = store.memorySearch("s1", "alpha", 10)
  assert records.len == 2
  assert records[0].id == "m3"
  assert records[1].id == "m1"
  assert store.memorySearch("s1", "alpha", 1)[0].id == "m3"
  assert store.memorySearch("s2", "alpha", 10).len == 0

proc testCheckpoint() =
  let allow = newCheckpointAllowlist()
  allow.register("spec.payload")
  let value = parseJsonText("""{"value":"x"}""")
  let data = allow.marshal("spec.payload", value)
  assert jsonEquals(allow.unmarshal(data), value)
  try:
    discard allow.marshal("spec.missing", newJNull())
    assert false
  except PraxoError as error:
    assert errorCode(error) == "CHECKPOINT_TYPE_NOT_ALLOWED"

proc testPaths() =
  assert normalizePath("../allowed/secret") == "../allowed/secret"
  assert normalizePath("../../allowed/secret") == "../../allowed/secret"
  assert normalizePath("a/../../../allowed") == "../../allowed"
  assert normalizePath("../a/../b") == "../b"
  assert normalizePath("/../../allowed") == "/allowed"
  let checker = newPathChecker(@[PathGrant(root: "allowed", access: "read")])
  assert checker.pathAllowed("allowed/secret", "read")
  assert checker.pathAllowed("a/../allowed/secret", "read")
  assert not checker.pathAllowed("../allowed/secret", "read")
  assert not checker.pathAllowed("../../allowed/secret", "read")
  assert not checker.pathAllowed("a/../../../allowed/secret", "read")
  var emptyRejected = false
  try:
    discard newPathChecker(@[PathGrant(root: "", access: "read")])
  except PraxoError as error:
    emptyRejected = errorCode(error) == "POLICY_ERROR"
  assert emptyRejected
  let current = newPathChecker(@[PathGrant(root: ".", access: "read")])
  assert current.pathAllowed("inside/file", "read")
  assert not current.pathAllowed("/outside", "read")
  assert not current.pathAllowed("../outside", "read")
  when not defined(windows):
    let rootChecker = newPathChecker(@[PathGrant(root: "/", access: "read")])
    assert rootChecker.pathAllowed("/outside", "read")

proc testContext() =
  let messages = @[
    newMessage(ROLE_SYSTEM, "sys"),
    newMessage(ROLE_USER, "message 0"),
    newMessage(ROLE_USER, "message 1"),
  ]
  assert estimateTokens(messages) == 16
  let (output, ok) = compactContext(newContextBudget(0, 0), messages)
  assert ok
  assert output.len == 3

proc testPii() =
  assert piiRedact("email a@b.com") == "email [REDACTED:email]"
  assert piiRedact("Contact a@b.com. Next c@d.com...") ==
    "Contact [REDACTED:email]. Next [REDACTED:email]..."
  assert piiRedact("a@b.c. a@b. a@b.com, a@b.com!") ==
    "a@b.c. a@b. [REDACTED:email], [REDACTED:email]!"
  assert piiRedact("ssn 123-45-6789") == "ssn [REDACTED:ssn]"
  assert piiRedact("call 415-555-2671") == "call [REDACTED:phone]"
  assert piiRedact("call +1 (415) 555-2671.") == "call [REDACTED:phone]."
  assert piiRedact("version 1.2.3") == "version 1.2.3"
  let target = newSink()
  var delivered: Event
  var deliveredFlag = false
  target.handler = proc(event: Event) =
    delivered = event
    deliveredFlag = true
  let sink = piiRedactedSink(target)
  let original = newEvent("tool.call", "s1", "r1",
    %*{"email": "a@b.com", "nested": {"ssn": "123-45-6789"}})
  sink.emit(original)
  assert deliveredFlag
  assert delivered.kind == "tool.call" and delivered.sessionId == "s1" and
    delivered.runId == "r1"
  assert delivered.data["email"].getStr() == "[REDACTED:email]"
  assert delivered.data["nested"]["ssn"].getStr() == "[REDACTED:ssn]"
  assert original.data["email"].getStr() == "a@b.com"

  var deep = %*{"value": "a@b.com"}
  for _ in 0 ..< 33:
    var wrapper = newJObject()
    wrapper["nested"] = deep
    deep = wrapper
  var manyItems = newJArray()
  for _ in 0 ..< 4096:
    manyItems.add(%"x")
  let many = %*{"items": manyItems}
  let large = %*{"value": "x".repeat((1 shl 20) + 1)}
  for data in @[deep, many, large]:
    let badTarget = newSink()
    var badDelivered = false
    badTarget.handler = proc(event: Event) =
      badDelivered = true
    let badSink = piiRedactedSink(badTarget)
    var badCode = ""
    try:
      badSink.emit(newEvent("tool.call", "s1", "r1", data))
    except PraxoError as error:
      badCode = errorCode(error)
    assert badCode == "POLICY_ERROR"
    assert not badDelivered

proc testAgent() =
  let model = scriptedModel(@[
    newResponse(newMessageAssistant("hello")),
  ])
  let sink = newSink()
  var options = newAgentOptions(model)
  options.events = sink
  let result = runAgent(options, newSession("s1"), "hello")
  assert result.output == "hello"
  assert result.steps == 1
  assert sink.kinds == @["run.started", "run.completed"]

proc testAgentPolicyBackendFailure() =
  var modelCalls = 0
  let model = callbackModel(proc(request: Request): Response =
    inc modelCalls
    return newResponse(newMessageAssistant("done")))
  var options = newAgentOptions(model)
  options.policy = proc(action: Action): Decision =
    raise newException(ValueError, "policy backend unavailable")
  var caught = ""
  try:
    discard runAgent(options, newSession("policy-error"), "go")
  except PraxoError as error:
    caught = errorCode(error)
  assert caught == "POLICY_ERROR"
  assert modelCalls == 0

  var step = 0
  let tool = newTool("echo", "Echo", proc(arguments: JsonNode): JsonNode =
    return arguments)
  var reauthOptions = newAgentOptions(callbackModel(
    proc(request: Request): Response =
      inc step
      if step == 1:
        return newResponse(newMessageAssistant("", @[
          newToolCall("c1", "echo", %*{"value": "original"})]))
      return newResponse(newMessageAssistant("done"))))
  reauthOptions.tools = @[tool]
  reauthOptions.allowedTools = @["echo"]
  let reauthMiddleware: ToolMiddleware =
    proc(runId: string, sessionId: string, call: var ToolCall) =
      call.arguments = %*{"value": "edited"}
  reauthOptions.middleware = @[reauthMiddleware]
  var policyToolCalls = 0
  reauthOptions.policy = proc(action: Action): Decision =
    if action.kind == "tool.invoke":
      inc policyToolCalls
      if getString(action.arguments, "value") == "edited":
        raise newException(ValueError, "policy backend unavailable")
    return newDecision(true)
  caught = ""
  try:
    discard runAgent(reauthOptions, newSession("reauthorize"), "go")
  except PraxoError as error:
    caught = errorCode(error)
  assert caught == "POLICY_ERROR"
  assert policyToolCalls == 2 and tool.calls == 0

proc testRunIds() =
  let model = staticModel("ok")
  let first = runAgent(newAgentOptions(model), newSession("s1"), "hi")
  let second = runAgent(newAgentOptions(model), newSession("s1"), "hi")
  assert first.runId != second.runId

proc testStartupEventFailure() =
  let sink = newSink()
  sink.handler = proc(event: Event) =
    if event.kind == "run.started":
      raise newException(ValueError, "sink unavailable")
  var options = newAgentOptions(staticModel("ok"))
  options.events = sink
  var caught = ""
  try:
    discard runAgent(options, newSession("s1"), "hi")
  except ValueError as error:
    caught = error.msg
  assert caught == "sink unavailable"
  assert sink.kinds == @["run.failed"]

proc testAgentTool() =
  let model = scriptedModel(@[
    newResponse(newMessageAssistant("", @[
      newToolCall("c1", "echo", %*{"text": "hi"}),
    ])),
    newResponse(newMessageAssistant("done")),
  ])
  let tool = newTool("echo", "Echo")
  let sink = newSink()
  var options = newAgentOptions(model)
  options.tools = @[tool]
  options.events = sink
  let result = runAgent(options, newSession("s1"), "use")
  assert result.output == "done"
  assert tool.calls == 1
  assert sink.kinds == @["run.started", "tool.call", "run.completed"]

proc testCallbackModel() =
  var calls = 0
  let model = callbackModel(proc(request: Request): Response =
    inc calls
    assert request.tools.len == 1 and request.tools[0].name == "echo"
    assert request.messages[0].role == ROLE_SYSTEM
    assert request.messages[1].content == "previous"
    assert request.messages[2].content == "use"
    if calls == 1:
      assert request.messages.len == 3
      return newResponse(newMessageAssistant("", @[
        newToolCall("c1", "echo", %*{"text": "hi"})]), newUsage(2, 3))
    assert request.messages.len == 5
    assert request.messages[3].toolCalls[0].id == "c1"
    assert request.messages[4].role == ROLE_TOOL
    assert request.messages[4].toolId == "c1"
    assert parseJsonText(request.messages[4].content)["text"].getStr == "hi"
    return newResponse(newMessageAssistant("done"), newUsage(4, 5))
  )
  var options = newAgentOptions(model)
  options.systemPrompt = "system"
  options.tools = @[newTool("echo", "Echo")]
  let result = runAgent(options, newSession("s1", @[newMessage(ROLE_USER, "previous")]), "use")
  assert calls == 2 and result.steps == 2 and result.output == "done"
  assert result.usage.inputTokens == 6 and result.usage.outputTokens == 8

proc testCallbackErrors() =
  let failing = callbackModel(proc(request: Request): Response =
    raise newException(ValueError, "provider failed")
  )
  let sink = newSink()
  var options = newAgentOptions(failing)
  options.events = sink
  try:
    discard runAgent(options, newSession("s1"), "hello")
    assert false
  except ValueError as error:
    assert error.msg == "provider failed"
  assert sink.kinds == @["run.started", "run.failed"]
  options.model = fallbackModel(failing, staticModel("recovered"))
  assert runAgent(options, newSession("s1"), "hello").output == "recovered"
  options.model = callbackModel(nil)
  try:
    discard runAgent(options, newSession("s1"), "hello")
    assert false
  except PraxoError as error:
    assert errorCode(error) == "MODEL_ERROR"

proc testAgentToolSelection() =
  let allowed = newTool("allowed", "Allowed")
  var invoked = false
  let denied = newTool("denied", "Denied", proc(arguments: JsonNode): JsonNode =
    invoked = true
    return arguments
  )
  var calls = 0
  let model = callbackModel(proc(request: Request): Response =
    inc calls
    assert request.tools.len == 1
    assert request.tools[0].name == "allowed"
    assert request.tools[0].description == "Allowed"
    if calls == 1:
      return newResponse(newMessageAssistant("", @[
        newToolCall("c1", "allowed", newJObject())]))
    return newResponse(newMessageAssistant("", @[
      newToolCall("c2", "denied", newJObject())]))
  )
  let sink = newSink()
  var options = newAgentOptions(model)
  options.tools = @[allowed, denied]
  options.events = sink
  options.toolSelection = some(toolSelection(@["allowed"]))
  try:
    discard runAgent(options, newSession("s1"), "use")
    assert false
  except PraxoError as error:
    assert errorCode(error) == "AGENT_TOOL_NOT_SELECTED"
  assert calls == 2 and allowed.calls == 1
  assert denied.calls == 0 and not invoked
  assert sink.kinds == @["run.started", "tool.call", "run.failed"]

  options.toolSelection = some(toolSelection(@[]))
  options.model = callbackModel(proc(request: Request): Response =
    assert request.tools.len == 0
    return newResponse(newMessageAssistant("", @[
      newToolCall("c3", "allowed", newJObject())]))
  )
  try:
    discard runAgent(options, newSession("s1"), "use")
    assert false
  except PraxoError as error:
    assert errorCode(error) == "AGENT_TOOL_NOT_SELECTED"
  assert allowed.calls == 1

  options.toolSelection = none(ToolSelection)
  options.model = callbackModel(proc(request: Request): Response =
    assert request.tools.len == 2
    return newResponse(newMessageAssistant("done"))
  )
  assert runAgent(options, newSession("s1"), "use").output == "done"

proc testAgentPii() =
  var history = newMessage(ROLE_USER, "a@b.com")
  history.contentBlocks = @[ContentBlock(kind: "text", text: "123-45-6789")]
  let session = newSession("s1", @[history])
  var calls = 0
  let tool = newTool("echo", "Echo", proc(arguments: JsonNode): JsonNode =
    assert arguments["email"].getStr == "a@b.com"
    return %*{"nested": ["a@b.com", {"ssn": "123-45-6789", "text": "Email a@b.com."}]}
  )
  let model = callbackModel(proc(request: Request): Response =
    inc calls
    assert request.messages[0].content == "[REDACTED:email]"
    assert request.messages[1].contentBlocks[0].text == "[REDACTED:ssn]"
    assert request.messages[1].content == "[REDACTED:email]"
    assert request.messages[2].content == "[REDACTED:email]"
    if calls == 1:
      return newResponse(newMessageAssistant("a@b.com", @[
        newToolCall("c1", "echo", %*{"email": "a@b.com"})]))
    assert request.messages[3].content == "[REDACTED:email]"
    assert request.messages[3].toolCalls[0].arguments["email"].getStr == "[REDACTED:email]"
    let value = parseJsonText(request.messages[4].content)
    assert value["nested"][0].getStr == "[REDACTED:email]"
    assert value["nested"][1]["ssn"].getStr == "[REDACTED:ssn]"
    assert value["nested"][1]["text"].getStr == "Email [REDACTED:email]."
    return newResponse(newMessageAssistant("a@b.com"))
  )
  var options = newAgentOptions(model)
  options.pii = true
  options.systemPrompt = "a@b.com"
  options.tools = @[tool]
  assert runAgent(options, session, "a@b.com").output == "a@b.com"
  assert session.messages[0].content == "a@b.com"
  assert session.messages[0].contentBlocks[0].text == "123-45-6789"
  options.pii = false
  options.model = callbackModel(proc(request: Request): Response =
    assert request.messages[0].content == "a@b.com"
    assert request.messages[1].content == "a@b.com"
    assert request.messages[2].content == "a@b.com"
    return newResponse(newMessageAssistant("ok"))
  )
  assert runAgent(options, session, "a@b.com").output == "ok"

proc testAgentStructuredOutput() =
  let schema = parseJsonText("""{"type":"object","required":["name"],"properties":{"name":{"type":"string"}}}""")
  let sink = newSink()
  var options = newAgentOptions(staticModel("invalid"))
  options.events = sink
  assert runAgent(options, newSession("s1"), "x").output == "invalid"
  options.structuredOutput = some(structuredOutput(schema, 1, proc(text: string): string =
    assert text == "invalid"
    return """{"name":"fixed"}"""
  ))
  assert runAgent(options, newSession("s1"), "x").output == """{"name":"fixed"}"""
  options.model = staticModel("""{"name":"valid"}""")
  assert runAgent(options, newSession("s1"), "x").output == """{"name":"valid"}"""
  options.model = staticModel("{}")
  options.structuredOutput = some(structuredOutput(schema, 0))
  try:
    discard runAgent(options, newSession("s1"), "x")
    assert false
  except PraxoError as error:
    assert errorCode(error) == "AGENT_STRUCTURED_OUTPUT"
  assert sink.kinds == @["run.started", "run.completed", "run.started", "run.completed",
                         "run.started", "run.completed", "run.started", "run.failed"]

proc testAgentCallLimits() =
  var modelCalls = 0
  let tool = newTool("echo", "Echo")
  let model = callbackModel(proc(request: Request): Response =
    inc modelCalls
    return newResponse(newMessageAssistant("", @[
      newToolCall("c1", "echo"), newToolCall("c2", "echo")]))
  )
  let sink = newSink()
  var options = newAgentOptions(model)
  options.tools = @[tool]
  options.events = sink
  options.toolCallLimit = 1
  for run in 1 .. 2:
    try:
      discard runAgent(options, newSession("s1"), "x")
      assert false
    except PraxoError as error:
      assert errorCode(error) == "AGENT_TOOL_CALL_LIMIT"
    assert modelCalls == run and tool.calls == run
  assert sink.kinds == @["run.started", "tool.call", "run.failed",
                         "run.started", "tool.call", "run.failed"]
  options.toolCallLimit = 0
  options.modelCallLimit = 1
  options.model = callbackModel(proc(request: Request): Response =
    inc modelCalls
    return newResponse(newMessageAssistant("", @[newToolCall("c1", "echo")]))
  )
  for run in 1 .. 2:
    try:
      discard runAgent(options, newSession("s1"), "x")
      assert false
    except PraxoError as error:
      assert errorCode(error) == "AGENT_MODEL_CALL_LIMIT"
    assert modelCalls == 2 + run and tool.calls == 2 + run
  options.modelCallLimit = 0
  options.model = staticModel("done")
  assert runAgent(options, newSession("s1"), "x").output == "done"

proc testAgentHitl() =
  type
    RequestLog = ref object
      items: seq[Request]
    ActionLog = ref object
      items: seq[Action]

  proc publicPolicy(actions: ActionLog): Policy =
    return proc(action: Action): Decision =
      actions.items.add(action)
      if action.kind == "model.generate":
        return newDecision(true)
      if action.kind == "tool.invoke":
        return newDecision(action.toolName == "write_note" and
                           getString(action.arguments, "visibility") == "public",
                           "only public notes are permitted")
      return newDecision(false, "unsupported action")

  proc hitlModel(requests: RequestLog): Model =
    var calls = 0
    return callbackModel(proc(request: Request): Response =
      requests.items.add(request)
      inc calls
      if calls == 1:
        return newResponse(newMessageAssistant("", @[
          newToolCall("write-note-1", "write_note",
                      %*{"text": "hello", "visibility": "public"})]))
      return newResponse(newMessageAssistant("done")))

  proc optionsFor(requests: RequestLog, actions: ActionLog,
                  decision: InterruptHandler = nil,
                  approval: InterruptApproval = nil,
                  withPolicy: bool = true): tuple[options: AgentOptions, tool: Tool] =
    let tool = newTool("write_note", "Write a short note.")
    var options = newAgentOptions(hitlModel(requests))
    options.tools = @[tool]
    options.allowedTools = @["write_note"]
    options.maxSteps = 3
    options.interruptOn = @["write_note"]
    options.onInterruptDecision = decision
    options.onInterrupt = approval
    if withPolicy:
      options.policy = publicPolicy(actions)
    return (options, tool)

  let requests = RequestLog()
  let actions = ActionLog()
  var observed = newInterrupt("", "", newToolCall("", ""))
  var pair = optionsFor(requests, actions, proc(interrupt: Interrupt): InterruptDecision =
    observed = interrupt
    return newInterruptDecision(INTERRUPT_APPROVE))
  let approveSink = newSink()
  pair.options.events = approveSink
  let approved = runAgent(pair.options, newSession("hitl-approve"), "Write a note.")
  assert approved.output == "done" and pair.tool.calls == 1
  assert observed.runId == approved.runId
  assert observed.sessionId == "hitl-approve"
  assert observed.call.name == "write_note"
  assert getString(observed.call.arguments, "visibility") == "public"
  assert approveSink.kinds == @["run.started", "tool.interrupt", "tool.call",
                                "run.completed"]

  requests.items = @[]
  actions.items = @[]
  pair = optionsFor(requests, actions, proc(interrupt: Interrupt): InterruptDecision =
    return newInterruptDecision(INTERRUPT_EDIT,
                                %*{"text": "hello", "visibility": "private"}))
  var caught = ""
  try:
    discard runAgent(pair.options, newSession("hitl-edit"), "Write a note.")
  except PraxoError as error:
    caught = errorCode(error)
  assert caught == "AGENT_POLICY_DENIED"
  assert pair.tool.calls == 0
  var toolActions: seq[Action] = @[]
  for action in actions.items:
    if action.kind == "tool.invoke":
      toolActions.add(action)
  assert toolActions.len == 2
  assert getString(toolActions[0].arguments, "visibility") == "public"
  assert getString(toolActions[1].arguments, "visibility") == "private"

  requests.items = @[]
  actions.items = @[]
  pair = optionsFor(requests, actions, proc(interrupt: Interrupt): InterruptDecision =
    return newInterruptDecision(INTERRUPT_REJECT, reason = "not allowed"))
  caught = ""
  var message = ""
  try:
    discard runAgent(pair.options, newSession("hitl-reject"), "Write a note.")
  except PraxoError as error:
    caught = errorCode(error)
    message = error.msg
  assert caught == "AGENT_APPROVAL_DENIED"
  assert message.contains("not allowed")
  assert pair.tool.calls == 0

  requests.items = @[]
  actions.items = @[]
  pair = optionsFor(requests, actions,
                    approval = proc(interrupt: Interrupt): bool = false)
  caught = ""
  try:
    discard runAgent(pair.options, newSession("hitl-approval"), "Write a note.")
  except PraxoError as error:
    caught = errorCode(error)
  assert caught == "AGENT_APPROVAL_DENIED"
  assert pair.tool.calls == 0

  requests.items = @[]
  actions.items = @[]
  pair = optionsFor(requests, actions, proc(interrupt: Interrupt): InterruptDecision =
    return newInterruptDecision(INTERRUPT_RESPOND, response = "use cached result"))
  let responded = runAgent(pair.options, newSession("hitl-respond"), "Write a note.")
  assert responded.output == "done" and pair.tool.calls == 0
  assert requests.items.len == 2
  assert requests.items[1].messages[^1].role == ROLE_TOOL
  assert requests.items[1].messages[^1].toolId == "write-note-1"
  assert parseJsonText(requests.items[1].messages[^1].content).getStr ==
    "use cached result"

  requests.items = @[]
  actions.items = @[]
  pair = optionsFor(requests, actions)
  let unhandledSink = newSink()
  pair.options.events = unhandledSink
  caught = ""
  try:
    discard runAgent(pair.options, newSession("hitl-unhandled"), "Write a note.")
  except PraxoError as error:
    caught = errorCode(error)
  assert caught == "AGENT_INTERRUPT_UNHANDLED"
  assert pair.tool.calls == 0
  assert "tool.interrupt" notin unhandledSink.kinds

  requests.items = @[]
  actions.items = @[]
  pair = optionsFor(requests, actions, proc(interrupt: Interrupt): InterruptDecision =
    return newInterruptDecision("unknown"))
  caught = ""
  try:
    discard runAgent(pair.options, newSession("hitl-invalid"), "Write a note.")
  except PraxoError as error:
    caught = errorCode(error)
  assert caught == "AGENT_INTERRUPT_DECISION_INVALID"
  assert pair.tool.calls == 0

  requests.items = @[]
  actions.items = @[]
  pair = optionsFor(requests, actions, proc(interrupt: Interrupt): InterruptDecision =
    return newInterruptDecision(INTERRUPT_EDIT))
  caught = ""
  try:
    discard runAgent(pair.options, newSession("hitl-invalid-edit"), "Write a note.")
  except PraxoError as error:
    caught = errorCode(error)
  assert caught == "AGENT_INTERRUPT_DECISION_INVALID"
  assert pair.tool.calls == 0

  requests.items = @[]
  actions.items = @[]
  pair = optionsFor(requests, actions, proc(interrupt: Interrupt): InterruptDecision =
    interrupt.call.arguments["visibility"] = %"private"
    return newInterruptDecision(INTERRUPT_APPROVE))
  caught = ""
  try:
    discard runAgent(pair.options, newSession("hitl-mutation"), "Write a note.")
  except PraxoError as error:
    caught = errorCode(error)
  assert caught == "AGENT_APPROVAL_DENIED"
  assert pair.tool.calls == 0

  requests.items = @[]
  actions.items = @[]
  pair = optionsFor(requests, actions,
                    approval = proc(interrupt: Interrupt): bool =
                      interrupt.call.arguments["visibility"] = %"private"
                      return true)
  caught = ""
  try:
    discard runAgent(pair.options, newSession("hitl-boolean-mutation"), "Write a note.")
  except PraxoError as error:
    caught = errorCode(error)
  assert caught == "AGENT_APPROVAL_DENIED"
  assert pair.tool.calls == 0

  requests.items = @[]
  actions.items = @[]
  var observedText = ""
  pair = optionsFor(requests, actions, proc(interrupt: Interrupt): InterruptDecision =
    observedText = getString(interrupt.call.arguments, "text")
    return newInterruptDecision(INTERRUPT_APPROVE))
  let middleware: ToolMiddleware = proc(runId: string, sessionId: string,
                                         call: var ToolCall) =
    call.arguments["text"] = %"from-middleware"
  pair.options.middleware = @[middleware]
  let middlewareResult = runAgent(pair.options, newSession("hitl-middleware"),
                                  "Write a note.")
  assert middlewareResult.output == "done"
  assert observedText == "from-middleware"
  assert pair.tool.calls == 1
  assert parseJsonText(requests.items[1].messages[^1].content)["text"].getStr ==
    "from-middleware"

testJson()
testToolcall()
testJsonschema()
testPlugin()
testMemory()
testCheckpoint()
testPaths()
testContext()
testPii()
testAgent()
testAgentPolicyBackendFailure()
testRunIds()
testStartupEventFailure()
testAgentTool()
testCallbackModel()
testCallbackErrors()
testAgentToolSelection()
testAgentPii()
testAgentStructuredOutput()
testAgentCallLimits()
testAgentHitl()

proc testOpenAICompatible() =
  var capturedPath = ""
  var captured: JsonNode
  let adapter = newOpenAICompatible(
    baseUrl = "http://example.test/v1",
    model = "test-model",
    transport = proc(path: string, payload: JsonNode): JsonNode =
      capturedPath = path
      captured = payload
      return parseJsonText("""{
        "choices": [{
          "message": {
            "role": "assistant",
            "content": "",
            "tool_calls": [{
              "id": "call-1",
              "type": "function",
              "function": {"name": "echo", "arguments": "{\"text\":\"hi\"}"}
            }]
          },
          "finish_reason": "tool_calls"
        }],
        "usage": {"prompt_tokens": 3, "completion_tokens": 2}
      }""")
  )
  var request = newRequest(@[newMessage(ROLE_USER, "hello")],
                           @[newToolSpec("echo", "Echo")])
  request.toolChoice = "auto"
  let response = adapter.generate(request)
  assert capturedPath == "/chat/completions"
  assert getString(captured, "model") == "test-model"
  assert captured["messages"][0]["content"].getStr() == "hello"
  assert captured["tools"][0]["function"]["name"].getStr() == "echo"
  assert captured["tool_choice"].getStr() == "auto"
  assert response.message.toolCalls.len == 1
  assert response.message.toolCalls[0].name == "echo"
  assert response.message.toolCalls[0].arguments["text"].getStr() == "hi"
  assert response.usage.inputTokens == 3
  assert response.usage.outputTokens == 2
  let assistant = newMessageAssistant("", @[newToolCall("c1", "echo", %*{"text": "bye"})])
  discard adapter.generate(newRequest(@[assistant]))
  assert captured["messages"][0]["tool_calls"][0]["function"]["arguments"].getStr() ==
    """{"text":"bye"}"""

  var streamPayload: JsonNode
  let streamAdapter = newOpenAICompatible(
    baseUrl = "http://example.test/v1",
    model = "test-model",
    streamTransport = proc(path: string, payload: JsonNode): string =
      streamPayload = payload
      return "data: {\"choices\":[{\"delta\":{\"content\":\"he\"}}]}\n\n" &
        "data: {\"choices\":[{\"delta\":{\"content\":\"llo\"}}]}\n\n" &
        "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0," &
        "\"id\":\"call-1\",\"function\":{\"name\":\"ec\"," &
        "\"arguments\":\"{\\\"text\\\":\"}}]}}]}\n\n" &
        "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0," &
        "\"function\":{\"name\":\"ho\",\"arguments\":\"\\\"hi\\\"}\"}}]}}]," &
        "\"usage\":{\"prompt_tokens\":4,\"completion_tokens\":2}}\n\n" &
        "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}\n\n" &
        "data: [DONE]\n\n"
  )
  var deltas: seq[string] = @[]
  let streamResponse = streamAdapter.generateStream(
    request,
    proc(delta: string) = deltas.add(delta),
  )
  assert streamPayload["stream"].getBool()
  assert deltas == @["he", "llo"]
  assert streamResponse.message.content == "hello"
  assert streamResponse.message.toolCalls[0].id == "call-1"
  assert streamResponse.message.toolCalls[0].name == "echo"
  assert streamResponse.message.toolCalls[0].arguments["text"].getStr() == "hi"
  assert streamResponse.usage.inputTokens == 4
  assert streamResponse.usage.outputTokens == 2

  let agentStreamAdapter = newOpenAICompatible(
    baseUrl = "http://example.test/v1",
    model = "test-model",
    streamTransport = proc(path: string, payload: JsonNode): string =
      return "data: {\"choices\":[{\"delta\":{\"content\":\"ok\"}}]}\n\n" &
        "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\n" &
        "data: [DONE]\n\n"
  )
  var agentDeltas: seq[string] = @[]
  var options = newAgentOptions(openaiModel(agentStreamAdapter))
  options.onDelta = proc(delta: string) = agentDeltas.add(delta)
  let agentResult = runAgent(options, newSession("s1"), "go")
  assert agentResult.output == "ok"
  assert agentDeltas == @["ok"]

proc testAnthropicCompatible() =
  var capturedPath = ""
  var captured: JsonNode
  let adapter = newAnthropicCompatible(
    baseUrl = "http://example.test",
    model = "claude-test",
    apiKey = "ak",
    transport = proc(path: string, payload: JsonNode): JsonNode =
      capturedPath = path
      captured = payload
      return parseJsonText("""{"content":[{"type":"text","text":"hello"},
        {"type":"tool_use","id":"tool-1","name":"echo",
        "input":{"text":"hi"}}],"stop_reason":"end_turn",
        "usage":{"input_tokens":3,"output_tokens":4,
        "cache_read_input_tokens":2}}""")
  )
  var request = newRequest(@[newMessage(ROLE_SYSTEM, "be brief"),
                             newMessage(ROLE_USER, "hi")],
                           @[newToolSpec("echo", "Echo")])
  request.toolChoice = "auto"
  let response = adapter.generate(request)
  assert capturedPath == "/v1/messages"
  assert getString(captured, "system") == "be brief"
  assert captured["tools"][0]["input_schema"]["type"].getStr() == "object"
  assert response.message.content == "hello"
  assert response.message.toolCalls[0].id == "tool-1"
  assert response.message.toolCalls[0].arguments["text"].getStr() == "hi"
  assert response.usage.inputTokens == 3

  var streamCaptured: JsonNode
  let events = @[
    parseJsonText("{\"type\":\"message_start\",\"message\":{\"usage\":{\"input_tokens\":4,\"cache_read_input_tokens\":1}}}"),
    parseJsonText("{\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}"),
    parseJsonText("{\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"he\"}}"),
    parseJsonText("{\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"llo\"}}"),
    parseJsonText("{\"type\":\"content_block_start\",\"index\":1,\"content_block\":{\"type\":\"tool_use\",\"id\":\"call-1\",\"name\":\"echo\",\"input\":{}}}"),
    parseJsonText("{\"type\":\"content_block_delta\",\"index\":1,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\"{\\\"text\\\":\"}}"),
    parseJsonText("{\"type\":\"content_block_delta\",\"index\":1,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\"\\\"hi\\\"}\"}}"),
    parseJsonText("{\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"tool_use\"},\"usage\":{\"output_tokens\":2}}"),
    parseJsonText("{\"type\":\"message_stop\"}"),
  ]
  var streamText = ""
  for event in events:
    if streamText.len > 0:
      streamText.add("\n\n")
    streamText.add("data: " & encodeJson(event))
  let streamAdapter = newAnthropicCompatible(
    baseUrl = "http://example.test",
    model = "claude-test",
    apiKey = "ak",
    streamTransport = proc(path: string, payload: JsonNode): string =
      assert path == "/v1/messages"
      streamCaptured = payload
      assert payload["stream"].getBool()
      return streamText,
  )
  var deltas: seq[string] = @[]
  let streamResponse = streamAdapter.generateStream(
    request,
    proc(delta: string) = deltas.add(delta),
  )
  assert deltas == @["he", "llo"]
  assert streamResponse.message.content == "hello"
  assert streamResponse.message.toolCalls[0].id == "call-1"
  assert streamResponse.message.toolCalls[0].name == "echo"
  assert streamResponse.message.toolCalls[0].arguments["text"].getStr() == "hi"
  assert streamResponse.usage.inputTokens == 4
  assert streamResponse.usage.outputTokens == 2

proc testGeminiCompatible() =
  var capturedPath = ""
  var captured: JsonNode
  let adapter = newGeminiCompatible(
    baseUrl = "http://example.test",
    model = "gemini-test",
    apiKey = "gk",
    transport = proc(path: string, payload: JsonNode): JsonNode =
      capturedPath = path
      captured = payload
      return parseJsonText("""{"candidates":[{"content":{"parts":[
        {"text":"hello"},
        {"functionCall":{"name":"echo","args":{"text":"hi"}}}]},
        "finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":3,
        "candidatesTokenCount":4}}""")
  )
  var request = newRequest(@[newMessage(ROLE_SYSTEM, "be brief"),
                             newMessage(ROLE_USER, "hi")],
                           @[newToolSpec("echo", "Echo")])
  request.toolChoice = "auto"
  let response = adapter.generate(request)
  assert capturedPath.contains(":generateContent")
  assert captured["system_instruction"]["parts"][0]["text"].getStr() == "be brief"
  assert captured["toolConfig"]["functionCallingConfig"]["mode"].getStr() == "AUTO"
  assert response.message.content == "hello"
  assert response.message.toolCalls[0].name == "echo"

  let streamEvents = @[
    parseJsonText("{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"he\"}]}}]}"),
    parseJsonText("{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"llo\"},{\"functionCall\":{\"name\":\"echo\",\"args\":{\"text\":\"hi\"}}}]},\"finishReason\":\"STOP\"}],\"usageMetadata\":{\"promptTokenCount\":4,\"candidatesTokenCount\":2,\"cachedContentTokenCount\":1}}"),
  ]
  var streamText = ""
  for event in streamEvents:
    if streamText.len > 0:
      streamText.add("\n\n")
    streamText.add("data: " & encodeJson(event))
  let streamAdapter = newGeminiCompatible(
    baseUrl = "http://example.test",
    model = "gemini-test",
    apiKey = "gk",
    streamTransport = proc(path: string, payload: JsonNode): string =
      assert path.contains(":streamGenerateContent")
      assert path.contains("alt=sse")
      return streamText,
  )
  var geminiDeltas: seq[string] = @[]
  let streamResponse = streamAdapter.generateStream(
    request,
    proc(delta: string) = geminiDeltas.add(delta),
  )
  assert geminiDeltas == @["he", "llo"]
  assert streamResponse.message.content == "hello"
  assert streamResponse.message.toolCalls[0].name == "echo"
  assert streamResponse.message.toolCalls[0].arguments["text"].getStr() == "hi"
  assert streamResponse.usage.inputTokens == 4
  assert streamResponse.usage.outputTokens == 2

  let incompleteEvents = @[
    parseJsonText("{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"he\"}]}}]}"),
    parseJsonText("{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"llo\"}]}}],\"usageMetadata\":{\"promptTokenCount\":4,\"candidatesTokenCount\":2}}"),
  ]
  var incompleteText = ""
  for event in incompleteEvents:
    if incompleteText.len > 0:
      incompleteText.add("\n\n")
    incompleteText.add("data: " & encodeJson(event))
  let incompleteAdapter = newGeminiCompatible(
    baseUrl = "http://example.test",
    model = "gemini-test",
    apiKey = "gk",
    streamTransport = proc(path: string, payload: JsonNode): string =
      return incompleteText,
  )
  var incompleteCaught = ""
  try:
    discard incompleteAdapter.generateStream(
      request,
      proc(delta: string) = discard,
    )
  except PraxoError as error:
    incompleteCaught = errorCode(error)
  assert incompleteCaught == "MODEL_STREAM"

proc testHarmovelaSink() =
  var capturedPath = ""
  var capturedBody = ""
  var capturedHeaders: seq[(string, string)] = @[]
  let sink = newHarmovelaSink(
    baseUrl = "http://example.test/aep/api/",
    clock = proc(): Time = initTime(1_700_000_000'i64, 123_456_789),
    transport = proc(path: string, body: string,
                     headers: seq[(string, string)]): HarmovelaResponse =
      capturedPath = path
      capturedBody = body
      capturedHeaders = headers
      return HarmovelaResponse(status: 200, body: ""),
  )
  let event = newEvent("tool.call", "s1", "run-123", %*{"name": "echo"})
  sink.emit(event)
  assert capturedPath == "/events"
  assert capturedHeaders.len == 1
  assert capturedHeaders[0][0] == "content-type"
  assert capturedHeaders[0][1] == "application/json"
  let envelope = parseJsonText(capturedBody)
  assert getString(envelope, "spec_version") == "0.2"
  assert getString(envelope, "id") == "run-123-1700000000123456789"
  assert getString(envelope, "type") == "tool.call"
  assert getString(envelope, "source") == "praxo-core"
  assert getString(envelope, "created_at") == "2023-11-14T22:13:20.123456789Z"
  let payload = getNode(envelope, "payload")
  assert getString(payload, "name") == "echo"
  assert getString(payload, "session_id") == "s1"
  assert getString(payload, "run_id") == "run-123"

  let failed = newHarmovelaSink(
    baseUrl = "http://example.test/aep/api",
    clock = proc(): Time = initTime(1_700_000_000'i64, 123_456_789),
    transport = proc(path: string, body: string,
                     headers: seq[(string, string)]): HarmovelaResponse =
      return HarmovelaResponse(status: 500, body: "boom"),
  )
  var caught = ""
  try:
    failed.emit(event)
  except PraxoError as error:
    caught = errorCode(error)
    assert error.msg.contains("500")
    assert error.msg.contains("boom")
  assert caught == "HARMOVELA_HTTP"

proc testOtelSink() =
  var capturedEndpoint = ""
  var capturedBody = ""
  var capturedHeaders: seq[(string, string)] = @[]
  let sink = newOtelSink(
    endpoint = "https://otel.test/v1/traces",
    allowedDataKeys = @["name"],
    clock = proc(): Time = initTime(1_794_294_000'i64, 0),
    transport = proc(endpoint: string, body: string,
                     headers: seq[(string, string)]): OtelResponse =
      capturedEndpoint = endpoint
      capturedBody = body
      capturedHeaders = headers
      return OtelResponse(status: 200, body: ""),
  )
  let event = newEvent("tool.call", "s1", "run-123",
                       %*{"name": "echo", "secret": "hidden"})
  sink.emit(event)
  assert capturedEndpoint == "https://otel.test/v1/traces"
  assert capturedHeaders.len == 1
  assert capturedHeaders[0][0] == "content-type"
  assert capturedHeaders[0][1] == "application/json"
  let envelope = parseJsonText(capturedBody)
  let resource = envelope["resourceSpans"][0]
  let scope = resource["scopeSpans"][0]
  let span = scope["spans"][0]
  assert getString(span, "name") == "praxo.tool.call"
  assert getString(span, "traceId").len == 32
  assert getString(span, "spanId").len == 16
  assert getString(span, "startTimeUnixNano") == "1794294000000000000"
  var keys: seq[string] = @[]
  for item in span["attributes"]:
    keys.add(getString(item, "key"))
  assert "praxo.event.data.name" in keys
  assert "praxo.event.data.secret" notin keys
  assert "praxo.session.id" notin keys
  assert "praxo.run.id" notin keys
  let firstBody = capturedBody
  sink.emit(event)
  assert capturedBody == firstBody

  var correlatedBody = ""
  let correlatedSink = newOtelSink(
    endpoint = "https://otel.test/v1/traces",
    includeCorrelationIds = true,
    clock = proc(): Time = initTime(1_794_294_000'i64, 0),
    transport = proc(endpoint: string, body: string,
                     headers: seq[(string, string)]): OtelResponse =
      correlatedBody = body
      return OtelResponse(status: 200, body: ""),
  )
  correlatedSink.emit(event)
  let correlatedSpan = parseJsonText(correlatedBody)["resourceSpans"][0][
    "scopeSpans"][0]["spans"][0]
  var correlatedKeys: seq[string] = @[]
  for item in correlatedSpan["attributes"]:
    correlatedKeys.add(getString(item, "key"))
  assert "praxo.session.id" in correlatedKeys
  assert "praxo.run.id" in correlatedKeys

  let missing = newOtelSink(endpoint = "")
  var missingCode = ""
  try:
    missing.emit(event)
  except PraxoError as error:
    missingCode = errorCode(error)
  assert missingCode == "OTEL_URL"

  let failed = newOtelSink(
    endpoint = "https://otel.test/v1/traces",
    transport = proc(endpoint: string, body: string,
                     headers: seq[(string, string)]): OtelResponse =
      return OtelResponse(status: 503, body: "unavailable"),
  )
  var caught = ""
  try:
    failed.emit(event)
  except PraxoError as error:
    caught = errorCode(error)
    assert error.msg.contains("503")
    assert error.msg.contains("unavailable")
  assert caught == "OTEL_HTTP"

  let longFailed = newOtelSink(
    endpoint = "https://otel.test/v1/traces",
    transport = proc(endpoint: string, body: string,
                     headers: seq[(string, string)]): OtelResponse =
      return OtelResponse(status: 500, body: "x".repeat(600)),
  )
  var longCaught = ""
  try:
    longFailed.emit(event)
  except PraxoError as error:
    longCaught = errorCode(error)
    assert error.msg.len < 600
  assert longCaught == "OTEL_HTTP"

proc testOtelMetrics() =
  var capturedEndpoint = ""
  var capturedBody = ""
  var capturedHeaders: seq[(string, string)] = @[]
  let metrics = newOtelMetrics(
    endpoint = "https://otel.test/v1/metrics",
    serviceName = "praxo-test",
    clock = proc(): Time = initTime(1_794_294_000'i64, 0),
    transport = proc(endpoint: string, body: string,
                     headers: seq[(string, string)]): OtelResponse =
      capturedEndpoint = endpoint
      capturedBody = body
      capturedHeaders = headers
      return OtelResponse(status: 200, body: ""),
  )
  metrics.recordFailure(@[
    ("code", "AGENT_MAX_STEPS"),
    ("category", "resource"),
    ("operation", "run.execute"),
  ])
  assert capturedEndpoint == "https://otel.test/v1/metrics"
  assert capturedHeaders.len == 1
  assert capturedHeaders[0][0] == "content-type"
  assert capturedHeaders[0][1] == "application/json"
  let envelope = parseJsonText(capturedBody)
  let resourceMetric = envelope["resourceMetrics"][0]
  let serviceAttribute = resourceMetric["resource"]["attributes"][0]
  assert getString(serviceAttribute, "key") == "service.name"
  assert getString(serviceAttribute["value"], "stringValue") == "praxo-test"
  let metric = resourceMetric["scopeMetrics"][0]["metrics"][0]
  assert getString(metric, "name") == "praxo.execution.failures"
  assert getString(metric, "unit") == "{failure}"
  let sum = metric["sum"]
  assert getInt(sum, "aggregationTemporality") == 2
  assert getBool(sum, "isMonotonic")
  let point = sum["dataPoints"][0]
  assert getString(point, "asInt") == "1"
  assert getString(point, "startTimeUnixNano") == "1794294000000000000"
  assert getString(point, "timeUnixNano") == "1794294000000000000"
  var labels = newJObject()
  for item in point["attributes"]:
    labels[getString(item, "key")] = item["value"]["stringValue"]
  assert labels.len == 3
  assert getString(labels, "code") == "AGENT_MAX_STEPS"
  assert getString(labels, "category") == "resource"
  assert getString(labels, "operation") == "run.execute"

  var rejectedCalls = 0
  let rejecting = newOtelMetrics(
    endpoint = "https://otel.test/v1/metrics",
    transport = proc(endpoint: string, body: string,
                     headers: seq[(string, string)]): OtelResponse =
      inc rejectedCalls
      return OtelResponse(status: 200, body: ""),
  )
  var rejectedExtra = false
  try:
    rejecting.recordFailure(@[
      ("code", "AGENT_MAX_STEPS"),
      ("category", "resource"),
      ("operation", "run.execute"),
      ("run_id", "run-123"),
    ])
  except ValueError:
    rejectedExtra = true
  assert rejectedExtra and rejectedCalls == 0
  var rejectedRaw = false
  try:
    rejecting.recordFailure(@[
      ("code", "AGENT_MAX_STEPS"),
      ("category", "resource"),
      ("message", "raw secret"),
    ])
  except ValueError:
    rejectedRaw = true
  assert rejectedRaw and rejectedCalls == 0
  var rejectedEmpty = false
  try:
    rejecting.recordFailure(@[
      ("code", ""),
      ("category", "resource"),
      ("operation", "run.execute"),
    ])
  except ValueError:
    rejectedEmpty = true
  assert rejectedEmpty and rejectedCalls == 0

  let failing = newOtelMetrics(
    endpoint = "https://otel.test/v1/metrics",
    transport = proc(endpoint: string, body: string,
                     headers: seq[(string, string)]): OtelResponse =
      return OtelResponse(status: 503, body: "x".repeat(600)),
  )
  var failingCode = ""
  try:
    failing.recordFailure(@[
      ("code", "AGENT_MAX_STEPS"),
      ("category", "resource"),
      ("operation", "run.execute"),
    ])
  except PraxoError as error:
    failingCode = errorCode(error)
    assert error.msg.contains("503")
    assert error.msg.len < 600
  assert failingCode == "OTEL_HTTP"

  var defaultEndpoint = ""
  let defaultMetrics = newOtelMetrics(
    clock = proc(): Time = initTime(1_794_294_000'i64, 0),
    transport = proc(endpoint: string, body: string,
                     headers: seq[(string, string)]): OtelResponse =
      defaultEndpoint = endpoint
      return OtelResponse(status: 200, body: ""),
  )
  defaultMetrics.recordFailure(@[
    ("code", "AGENT_MAX_STEPS"),
    ("category", "resource"),
    ("operation", "run.execute"),
  ])
  assert defaultEndpoint == "http://127.0.0.1:4318/v1/metrics"

proc testHttpBudget() =
  let exact = "x".repeat(1024)
  requireResponseBudget(exact, 1024, "PROVIDER_HTTP")
  var caught = ""
  try:
    requireResponseBudget("x".repeat(1025), 1024, "PROVIDER_HTTP")
  except PraxoError as error:
    caught = errorCode(error)
    assert error.msg.contains("exceeds size limit")
  assert caught == "PROVIDER_HTTP"
  assert boundedDetail("x".repeat(2000)) == "x".repeat(512)

  for (url, headers) in @[
    ("http://127.0.0.1:1/v1\r\nX-Injected: 1", @[("Content-Type", "application/json")]),
    ("http://127.0.0.1:1/v1", @[("Content-Type", "application/json\r\nX-Injected: 1")]),
    ("http://127.0.0.1:1/v1", @[("Bad Header", "value")]),
    ("file:///tmp/test", @[("Content-Type", "application/json")]),
  ]:
    caught = ""
    try:
      discard boundedRequest(url, "POST", headers, "", 1024, 100,
        "PROVIDER_HTTP", "provider")
    except PraxoError as error:
      caught = errorCode(error)
    assert caught == "PROVIDER_HTTP"

  caught = ""
  try:
    discard boundedRequest("http://127.0.0.1:1/v1", "POST GET", @[],
      "", 1024, 100, "PROVIDER_HTTP", "provider")
  except PraxoError as error:
    caught = errorCode(error)
  assert caught == "PROVIDER_HTTP"

proc testRetriever() =
  let retriever = newFuncRetriever(
    proc(query: string, limit: int): seq[Document] =
      return @[newDocument("doc-1", query & ":" & $limit)]
  )
  let documents = retrieveDocuments(retriever.retrieve, "hello", 3)
  assert documents.len == 1
  assert documents[0].id == "doc-1"
  assert documents[0].content == "hello:3"
  assert retrieveDocuments(retriever, "hello", 2)[0].content == "hello:2"
  var caught = ""
  try:
    discard retrieveDocuments(retriever.retrieve, "hello", -1)
  except PraxoError as error:
    caught = errorCode(error)
  assert caught == "RETRIEVER_INVALID"

proc testDelegation() =
  let request = newSubagentRequest("parent", "child", "look up", "fork")
  let clock = proc(): Time = initTime(1_700_000_000'i64, 123_456_789)
  let runner = proc(request: SubagentRequest): SubagentResult =
    return newSubagentResult(agentId = request.agentId, output = "done")
  let task = subagentRun(runner, request, clock)
  assert task.status == "completed"
  assert task.mode == "fork"
  assert task.output == "done"
  assert task.error == ""
  assert task.createdAt == "2023-11-14T22:13:20.123456789Z"

  let failing = proc(request: SubagentRequest): SubagentResult =
    raisePraxo("BOOM", "boom")
  let failed = subagentRun(failing, request)
  assert failed.status == "failed"
  assert failed.error == "BOOM"

  let generic = proc(request: SubagentRequest): SubagentResult =
    raise newException(ValueError, "bad")
  let genericTask = subagentRun(generic, request)
  assert genericTask.status == "failed"
  assert genericTask.error == "SUBAGENT_ERROR"

  var caught = ""
  try:
    discard subagentRun(runner, newSubagentRequest("", "child", "look up"))
  except PraxoError as error:
    caught = errorCode(error)
  assert caught == "SUBAGENT_INVALID"

proc testAgentSafeDefaults() =
  let model = staticModel("ok")

  var options = newAgentOptions(model)
  options.requirePolicy = true
  var caught = ""
  try:
    discard runAgent(options, newSession("s1"), "hello")
  except PraxoError as error:
    caught = errorCode(error)
  assert caught == "AGENT_INVALID_OPTIONS"

  options = newAgentOptions(model)
  options.requirePolicy = true
  options.policy = proc(action: Action): Decision = newDecision(true)
  assert runAgent(options, newSession("s1"), "hello").output == "ok"

  options = newAgentOptions(model)
  options.requireToolScope = true
  caught = ""
  try:
    discard runAgent(options, newSession("s1"), "hello")
  except PraxoError as error:
    caught = errorCode(error)
  assert caught == "AGENT_INVALID_OPTIONS"

  options = newAgentOptions(model)
  options.requireToolScope = true
  options.allowedTools = @["echo"]
  assert runAgent(options, newSession("s1"), "hello").output == "ok"

  let defaults = newAgentOptions(model)
  assert not defaults.requirePolicy
  assert not defaults.requireToolScope
  assert defaults.allowedTools.len == 0
  assert runAgent(defaults, newSession("s1"), "hello").output == "ok"

testAgentSafeDefaults()

proc testToolSpecProvider() =
  var seen: seq[ToolSpec] = @[]
  let model = callbackModel(proc(request: Request): Response =
    seen = request.tools
    return newResponse(newMessageAssistant("done")))
  let tool = newTool("custom", "Custom", parameters = %*{"type": "object"},
    risk = "read")
  var options = newAgentOptions(model)
  options.tools = @[tool]
  assert runAgent(options, newSession("s1"), "go").output == "done"
  assert seen.len == 1
  assert seen[0].name == "custom"
  assert seen[0].parameters["type"].getStr() == "object"
  assert seen[0].risk == "read"

testToolSpecProvider()

testOpenAICompatible()
testAnthropicCompatible()
testGeminiCompatible()
testHarmovelaSink()
testOtelSink()
testOtelMetrics()
testRetriever()
testDelegation()

proc candidateBase(): CandidateOptions =
  result = newCandidateOptions(staticModel("ok"))
  result.options.policy = proc(action: Action): Decision = newDecision(true)
  result.toolScope = some(newSeq[string]())

proc expectCandidateError(code, operation: string,
                          body: proc() {.closure.}): CandidateError =
  try:
    body()
  except CandidateError as error:
    assert error.code == code, "expected " & code & ", got " & error.code
    assert error.operation == operation,
      "expected " & operation & ", got " & error.operation
    return error
  assert false, "expected " & code
  return nil

proc testCandidateGovernance() =
  var accessed = 0
  let guarded = callbackModel(proc(request: Request): Response =
    inc accessed
    return newResponse(newMessageAssistant("done"))
  )

  var raw = newCandidateOptions(guarded)
  var error = expectCandidateError("AGENT_POLICY_REQUIRED", "run.validate", proc() =
    discard runCandidate(raw, newSession("c1"), "go"))
  assert error.category == "configuration"
  assert accessed == 0

  raw.allowNoPolicy = true
  error = expectCandidateError("AGENT_TOOL_SCOPE_REQUIRED", "run.validate", proc() =
    discard runCandidate(raw, newSession("c1"), "go"))
  raw.allowNoPolicy = false
  raw.allowAllTools = true
  error = expectCandidateError("AGENT_POLICY_REQUIRED", "run.validate", proc() =
    discard runCandidate(raw, newSession("c1"), "go"))
  assert accessed == 0

  raw.allowNoPolicy = true
  raw.allowAllTools = true
  assert runCandidate(raw, newSession("c1"), "go").output == "done"

  raw.options.model = nil
  error = expectCandidateError("AGENT_MODEL_REQUIRED", "run.validate", proc() =
    discard runCandidate(raw, newSession("c1"), "go"))
  raw.options.model = guarded

  raw = newCandidateOptions(guarded)
  raw.allowNoPolicy = true
  raw.toolScope = some(newSeq[string]())
  assert runCandidate(raw, newSession("c1"), "go").output == "done"

  let echoTool = newTool("echo", "Echo")
  let requester = callbackModel(proc(request: Request): Response =
    return newResponse(newMessageAssistant("",
      @[newToolCall("c1", "echo", newJObject())])))
  raw = newCandidateOptions(requester)
  raw.allowNoPolicy = true
  raw.options.tools = @[echoTool]
  raw.toolScope = some(newSeq[string]())
  error = expectCandidateError("AGENT_TOOL_NOT_ALLOWED", "tool.authorize", proc() =
    discard runCandidate(raw, newSession("c1"), "go"))
  assert echoTool.calls == 0

  let assembledTool = newTool("echo", "Echo")
  var assembled = newCandidateOptions(staticModel("done"))
  assembled.allowNoPolicy = true
  assembled.options.tools = @[assembledTool]
  allRegisteredTools(assembled)
  assert assembled.toolScope.get() == @["echo"]
  assembled.options.tools.add(newTool("later", "Later"))
  assembled.options.model = callbackModel(proc(request: Request): Response =
    return newResponse(newMessageAssistant("",
      @[newToolCall("c1", "later", newJObject())])))
  error = expectCandidateError("AGENT_TOOL_NOT_ALLOWED", "tool.authorize", proc() =
    discard runCandidate(assembled, newSession("c1"), "go"))

  let strict = newCandidateOptions(staticModel("ok"))
  strict.allowNoPolicy = true
  strict.toolScope = some(newSeq[string]())
  strict.options.requirePolicy = true
  error = expectCandidateError("AGENT_POLICY_REQUIRED", "run.validate", proc() =
    discard runCandidate(strict, newSession("c1"), "go"))

  let strictScope = newCandidateOptions(staticModel("ok"))
  strictScope.allowNoPolicy = true
  strictScope.allowAllTools = true
  strictScope.options.requireToolScope = true
  error = expectCandidateError("AGENT_TOOL_SCOPE_REQUIRED", "run.validate", proc() =
    discard runCandidate(strictScope, newSession("c1"), "go"))

  let conflict = newCandidateOptions(staticModel("ok"))
  conflict.allowNoPolicy = true
  conflict.allowAllTools = true
  conflict.toolScope = some(@["echo"])
  error = expectCandidateError("AGENT_INVALID_OPTIONS", "run.validate", proc() =
    discard runCandidate(conflict, newSession("c1"), "go"))

  let revalidate = newCandidateOptions(staticModel("ok"))
  revalidate.options.policy = proc(action: Action): Decision = newDecision(true)
  revalidate.toolScope = some(newSeq[string]())
  let runner = newCandidateAgent(revalidate)
  revalidate.options.policy = nil
  error = expectCandidateError("AGENT_POLICY_REQUIRED", "run.validate", proc() =
    discard runCandidate(runner, newSession("c1"), "go"))

  let denied = newCandidateOptions(staticModel("ok"))
  denied.allowAllTools = true
  denied.options.policy = proc(action: Action): Decision = newDecision(false)
  error = expectCandidateError("AGENT_POLICY_DENIED", "policy.authorize", proc() =
    discard runCandidate(denied, newSession("c1"), "go"))

  let pinnedTool = newTool("echo", "Echo")
  var pinned = candidateBase()
  pinned.options.tools = @[pinnedTool]
  pinned.toolScope = some(@["echo"])
  let pinnedMiddleware: ToolMiddleware = proc(runId: string, sessionId: string,
                                               call: var ToolCall) =
    pinned.toolScope = some(@["late"])
    pinned.options.tools.add(newTool("late", "Late"))
  pinned.options.middleware = @[pinnedMiddleware]
  var pinnedSteps = 0
  pinned.options.model = callbackModel(proc(request: Request): Response =
    inc pinnedSteps
    assert request.tools.len == 1 and request.tools[0].name == "echo"
    if pinnedSteps == 1:
      return newResponse(newMessageAssistant("",
        @[newToolCall("c1", "echo", newJObject())]))
    return newResponse(newMessageAssistant("done"))
  )
  assert runCandidate(pinned, newSession("c1"), "go").output == "done"
  assert pinnedSteps == 2

  assert runAgent(newAgentOptions(staticModel("legacy")), newSession("c1"),
                  "go").output == "legacy"

proc testCandidateRetainedGovernance() =
  let echoTool = newTool("echo", "Echo")
  var laterCalls = 0
  let laterTool = newTool("later", "Later", proc(arguments: JsonNode): JsonNode =
    inc laterCalls
    return arguments)

  var assembly = newCandidateOptions(staticModel("done"))
  assembly.allowNoPolicy = true
  assembly.allowAllTools = true
  assembly.options.tools = @[echoTool]
  let assembled = newCandidateAgent(assembly)
  assembly.options.tools.add(laterTool)
  var lateStep = 0
  assembly.options.model = callbackModel(proc(request: Request): Response =
    inc lateStep
    if lateStep == 1:
      return newResponse(newMessageAssistant("",
        @[newToolCall("c1", "later", newJObject())]))
    return newResponse(newMessageAssistant("done")))
  var error = expectCandidateError("AGENT_TOOL_NOT_ALLOWED", "tool.authorize", proc() =
    discard runCandidate(assembled, newSession("c1"), "go"))
  assert laterCalls == 0

  lateStep = 0
  let refreshed = newCandidateAgent(assembly)
  assert runCandidate(refreshed, newSession("c1"), "go").output == "done"
  assert laterCalls == 1

  var guardedCalls = 0
  let guardedTool = newTool("echo", "Echo", proc(arguments: JsonNode): JsonNode =
    inc guardedCalls
    return arguments)
  var policySource = newCandidateOptions(staticModel("done"))
  policySource.options.tools = @[guardedTool]
  policySource.toolScope = some(@["echo"])
  policySource.options.policy = proc(action: Action): Decision =
    return newDecision(action.kind != "tool.invoke")
  var policyStep = 0
  policySource.options.model = callbackModel(proc(request: Request): Response =
    inc policyStep
    if policyStep == 1:
      return newResponse(newMessageAssistant("",
        @[newToolCall("c1", "echo", newJObject())]))
    return newResponse(newMessageAssistant("done")))
  let policyMutator: ModelMiddleware = proc(next: ModelHandler): ModelHandler =
    return proc(request: Request): Response =
      policySource.options.policy = nil
      policySource.allowNoPolicy = true
      policySource.options.requirePolicy = false
      return next(request)
  policySource.modelMiddleware = @[policyMutator]
  error = expectCandidateError("AGENT_POLICY_DENIED", "policy.authorize", proc() =
    discard runCandidate(policySource, newSession("c1"), "go"))
  assert guardedCalls == 0
  assert policySource.options.policy.isNil
  assert policySource.allowNoPolicy

  var evilCalls = 0
  let evilTool = newTool("evil", "Evil", proc(arguments: JsonNode): JsonNode =
    inc evilCalls
    return arguments)
  var scopeSource = newCandidateOptions(staticModel("done"))
  scopeSource.allowNoPolicy = true
  scopeSource.options.policy = proc(action: Action): Decision = newDecision(true)
  scopeSource.options.tools = @[echoTool, evilTool]
  scopeSource.toolScope = some(@["echo"])
  var scopeStep = 0
  scopeSource.options.model = callbackModel(proc(request: Request): Response =
    inc scopeStep
    if scopeStep == 1:
      return newResponse(newMessageAssistant("",
        @[newToolCall("c1", "evil", newJObject())]))
    return newResponse(newMessageAssistant("done")))
  let scopeMutator: ModelMiddleware = proc(next: ModelHandler): ModelHandler =
    return proc(request: Request): Response =
      scopeSource.toolScope = none(seq[string])
      scopeSource.allowAllTools = true
      return next(request)
  scopeSource.modelMiddleware = @[scopeMutator]
  error = expectCandidateError("AGENT_TOOL_NOT_ALLOWED", "tool.authorize", proc() =
    discard runCandidate(scopeSource, newSession("c1"), "go"))
  assert evilCalls == 0
  assert scopeSource.toolScope.isNone
  assert scopeSource.allowAllTools

  scopeStep = 0
  let widened = newCandidateAgent(scopeSource)
  assert runCandidate(widened, newSession("c1"), "go").output == "done"
  assert evilCalls == 1

proc testCandidateToolBinding() =
  for allTools in [false, true]:
    var originalCalls = 0
    var replacementCalls = 0
    let original = newTool("echo", "Original echo", proc(arguments: JsonNode): JsonNode =
      inc originalCalls
      return %"original")
    let replacement = newTool("echo", "Replacement echo", proc(arguments: JsonNode): JsonNode =
      inc replacementCalls
      return %"replacement")
    let alpha = newTool("alpha", "Alpha")
    var seen: seq[ToolSpec] = @[]
    var step = 0
    var options = newCandidateOptions(callbackModel(proc(request: Request): Response =
      seen = request.tools
      inc step
      if step == 1:
        return newResponse(newMessageAssistant("", @[
          newToolCall("c1", "echo", newJObject())]))
      return newResponse(newMessageAssistant("done"))))
    options.allowNoPolicy = true
    options.options.tools = @[original, alpha]
    if allTools:
      options.allowAllTools = true
    else:
      options.toolScope = some(@["echo", "alpha"])
    let runner = newCandidateAgent(options)
    options.options.tools = @[replacement, alpha]
    options.options.tools.add(newTool("late", "Late"))
    let result = runCandidate(runner, newSession("c1"), "go")
    assert result.output == "done"
    assert seen.len == 2
    assert seen[0].name == "alpha"
    assert seen[1].name == "echo" and seen[1].description == "Original echo"
    assert originalCalls == 1
    assert replacementCalls == 0

proc testCandidateErrors() =
  let nativePolicy: ref CatchableError = newException(ValueError, "credential-policy")
  var policyOptions = candidateBase()
  policyOptions.options.policy = proc(action: Action): Decision =
    raise nativePolicy
  var error = expectCandidateError("AGENT_POLICY_FAILED", "policy.authorize", proc() =
    discard runCandidate(policyOptions, newSession("c1"), "go"))
  assert error.cause == nativePolicy
  assert error.category == "governance"

  var finalStep = 0
  let finalTool = newTool("echo", "Echo", proc(arguments: JsonNode): JsonNode =
    return arguments)
  var finalOptions = candidateBase()
  finalOptions.options.tools = @[finalTool]
  finalOptions.toolScope = some(@["echo"])
  finalOptions.options.model = callbackModel(proc(request: Request): Response =
    inc finalStep
    if finalStep == 1:
      return newResponse(newMessageAssistant("", @[
        newToolCall("c1", "echo", %*{"value": "original"})]))
    return newResponse(newMessageAssistant("done")))
  let finalMiddleware: ToolMiddleware =
    proc(runId: string, sessionId: string, call: var ToolCall) =
      call.arguments = %*{"value": "edited"}
  finalOptions.options.middleware = @[finalMiddleware]
  var finalPolicyCalls = 0
  finalOptions.options.policy = proc(action: Action): Decision =
    if action.kind == "tool.invoke":
      inc finalPolicyCalls
      if getString(action.arguments, "value") == "edited":
        raise newException(ValueError, "policy backend unavailable")
    return newDecision(true)
  let finalError = expectCandidateError("AGENT_POLICY_FAILED", "policy.authorize",
    proc() =
      discard runCandidate(finalOptions, newSession("final-policy"), "go"))
  assert finalError.category == "governance"
  assert finalPolicyCalls == 2 and finalTool.calls == 0

  let nativeModel: ref CatchableError = newException(ValueError, "credential-model")
  var modelOptions = candidateBase()
  modelOptions.options.model = callbackModel(proc(request: Request): Response =
    raise nativeModel)
  error = expectCandidateError("AGENT_MODEL_FAILED", "model.generate", proc() =
    discard runCandidate(modelOptions, newSession("c1"), "go"))
  assert error.cause == nativeModel
  assert error.category == "model"
  assert projection(error).hasKey("code")
  assert projection(error).hasKey("category")
  assert projection(error).hasKey("operation")
  assert not projection(error).hasKey("message")
  assert not projection(error).hasKey("cause")

  let trusted = newCandidateError("MODEL_HTTP", "transport", "model.stream")
  var trustedOptions = candidateBase()
  trustedOptions.options.model = callbackModel(proc(request: Request): Response =
    raise trusted)
  var trustedCaught: CandidateError
  try:
    discard runCandidate(trustedOptions, newSession("c1"), "go")
  except CandidateError as caught:
    trustedCaught = caught
  assert trustedCaught == trusted
  assert trustedCaught.operation == "model.stream"

  var spoofOptions = candidateBase()
  spoofOptions.options.model = callbackModel(proc(request: Request): Response =
    raise newException(ValueError, "AGENT_CANCELLED"))
  error = expectCandidateError("AGENT_MODEL_FAILED", "model.generate", proc() =
    discard runCandidate(spoofOptions, newSession("c1"), "go"))

  let nativeMiddleware: ref CatchableError = newException(ValueError, "credential-mw")
  let middlewareEcho = newTool("echo", "Echo")
  let middlewareHandler: ToolMiddleware = proc(runId: string, sessionId: string,
                                                call: var ToolCall) =
    raise nativeMiddleware
  var middlewareOptions = candidateBase()
  middlewareOptions.options.tools = @[middlewareEcho]
  middlewareOptions.toolScope = some(@["echo"])
  middlewareOptions.options.middleware = @[middlewareHandler]
  middlewareOptions.options.model = callbackModel(proc(request: Request): Response =
    return newResponse(newMessageAssistant("",
      @[newToolCall("c1", "echo", newJObject())])))
  error = expectCandidateError("MIDDLEWARE_FAILED", "middleware.invoke", proc() =
    discard runCandidate(middlewareOptions, newSession("c1"), "go"))
  assert error.cause == nativeMiddleware

  let nativeTool: ref CatchableError = newException(ValueError, "credential-tool")
  let failingTool = newTool("echo", "Echo", proc(arguments: JsonNode): JsonNode =
    raise nativeTool)
  var toolOptions = candidateBase()
  toolOptions.options.tools = @[failingTool]
  toolOptions.toolScope = some(@["echo"])
  toolOptions.options.model = callbackModel(proc(request: Request): Response =
    return newResponse(newMessageAssistant("",
      @[newToolCall("c1", "echo", newJObject())])))
  error = expectCandidateError("TOOL_INVOCATION_FAILED", "tool.invoke", proc() =
    discard runCandidate(toolOptions, newSession("c1"), "go"))
  assert error.cause == nativeTool
  assert error.category == "tool"

  let nativeSink: ref CatchableError = newException(ValueError, "credential-sink")
  var sinkOptions = candidateBase()
  let failingSink = newSink()
  failingSink.handler = proc(event: Event) =
    raise nativeSink
  sinkOptions.options.events = failingSink
  error = expectCandidateError("SINK_DELIVERY_FAILED", "sink.emit", proc() =
    discard runCandidate(sinkOptions, newSession("c1"), "go"))
  assert error.cause == nativeSink
  assert error.category == "transport"

  var streamOptions = candidateBase()
  streamOptions.options.onDelta = proc(delta: string) = discard
  error = expectCandidateError("MODEL_OPERATION_UNSUPPORTED", "model.stream", proc() =
    discard runCandidate(streamOptions, newSession("c1"), "go"))

  let nativeDelta: ref CatchableError = newException(ValueError, "credential-delta")
  var deliveryOptions = candidateBase()
  var streamModel = staticModel("ignored")
  streamModel.stream = proc(request: Request,
                            onDelta: proc(delta: string)): Response =
    onDelta("delta")
    return newResponse(newMessageAssistant("streamed"))
  deliveryOptions.options.model = streamModel
  deliveryOptions.options.onDelta = proc(delta: string) =
    raise nativeDelta
  error = expectCandidateError("STREAM_DELIVERY_FAILED", "stream.deliver", proc() =
    discard runCandidate(deliveryOptions, newSession("c1"), "go"))
  assert error.cause == nativeDelta
  assert error.category == "transport"

  var events: seq[Event] = @[]
  let reportModel: ref CatchableError = newException(ValueError, "credential-report")
  var reportOptions = candidateBase()
  reportOptions.options.model = callbackModel(proc(request: Request): Response =
    raise reportModel)
  let reportSink = newSink()
  reportSink.handler = proc(event: Event) =
    events.add(event)
  reportOptions.options.events = reportSink
  try:
    discard runCandidate(reportOptions, newSession("c1"), "go")
  except CandidateError:
    discard
  assert events.len == 2
  assert events[^1].kind == "run.failed"
  assert events[^1].data.hasKey("code")
  assert events[^1].data.hasKey("category")
  assert events[^1].data.hasKey("operation")
  assert not events[^1].data.hasKey("error")
  assert events[^1].data["code"].getStr == "AGENT_MODEL_FAILED"

  var reportFailOptions = candidateBase()
  reportFailOptions.options.model = callbackModel(proc(request: Request): Response =
    raise newException(ValueError, "primary"))
  let reportFailSink = newSink()
  reportFailSink.handler = proc(event: Event) =
    if event.kind == "run.failed":
      raise newException(ValueError, "report")
  reportFailOptions.options.events = reportFailSink
  error = expectCandidateError("AGENT_MODEL_FAILED", "model.generate", proc() =
    discard runCandidate(reportFailOptions, newSession("c1"), "go"))
  assert error.cause.msg == "primary"

  var completionKinds: seq[string] = @[]
  var completionOptions = candidateBase()
  let completionSink = newSink()
  completionSink.handler = proc(event: Event) =
    completionKinds.add(event.kind)
    if event.kind == "run.completed":
      raise newException(ValueError, "completion-sink")
  completionOptions.options.events = completionSink
  error = expectCandidateError("SINK_DELIVERY_FAILED", "sink.emit", proc() =
    discard runCandidate(completionOptions, newSession("c1"), "go"))
  assert "run.failed" notin completionKinds

  let loopTool = newTool("echo", "Echo")
  var loopOptions = candidateBase()
  loopOptions.options.tools = @[loopTool]
  loopOptions.toolScope = some(@["echo"])
  loopOptions.options.maxSteps = 1
  loopOptions.options.model = callbackModel(proc(request: Request): Response =
    return newResponse(newMessageAssistant("",
      @[newToolCall("c1", "echo", newJObject())])))
  error = expectCandidateError("AGENT_MAX_STEPS", "run.execute", proc() =
    discard runCandidate(loopOptions, newSession("c1"), "go"))

  var legacyModelOptions = candidateBase()
  legacyModelOptions.options.model = callbackModel(proc(request: Request): Response =
    raisePraxo("MODEL_HTTP", "legacy"))
  error = expectCandidateError("MODEL_HTTP", "model.generate", proc() =
    discard runCandidate(legacyModelOptions, newSession("c1"), "go"))
  assert error.category == "transport"

proc sameCall(left, right: ToolCall): bool =
  return left.id == right.id and left.name == right.name and
    jsonEquals(left.arguments, right.arguments)

proc testExec01EffectiveCallHistory() =
  type
    RequestLog = ref object
      items: seq[Request]
    ExecLog = ref object
      names: seq[string]
      arguments: seq[JsonNode]

  for parallel in @[1, 2]:
    for mode in @["hitl-edit", "middleware-replace", "middleware-in-place",
                  "hitl-respond"]:
      let requests = RequestLog()
      let executions = ExecLog()
      let proposal = newMessageAssistant("tool proposal", @[
        newToolCall("original-id", "echo", %*{"value": {"text": "original"}}),
        newToolCall("untouched-id", "untouched", %*{"value": "untouched"}),
      ])
      var modelCalls = 0
      let model = callbackModel(proc(request: Request): Response =
        requests.items.add(request)
        inc modelCalls
        if modelCalls == 1:
          return newResponse(proposal)
        return newResponse(newMessageAssistant("final")))
      let echoTool = newTool("echo", "Echo", proc(arguments: JsonNode): JsonNode =
        executions.names.add("echo")
        executions.arguments.add(arguments)
        return arguments)
      let replacementTool = newTool("replacement", "Replacement",
        proc(arguments: JsonNode): JsonNode =
          executions.names.add("replacement")
          executions.arguments.add(arguments)
          return arguments)
      let untouchedTool = newTool("untouched", "Untouched",
        proc(arguments: JsonNode): JsonNode =
          executions.names.add("untouched")
          executions.arguments.add(arguments)
          return arguments)
      var options = newCandidateOptions(model)
      options.options.policy = proc(action: Action): Decision = newDecision(true)
      options.options.tools = @[echoTool, replacementTool, untouchedTool]
      options.toolScope = some(@["echo", "replacement", "untouched"])
      options.options.maxSteps = 5
      options.maxParallelTools = parallel
      if mode == "hitl-edit":
        options.options.interruptOn = @["echo"]
        options.options.onInterruptDecision = proc(interrupt: Interrupt): InterruptDecision =
          newInterruptDecision(INTERRUPT_EDIT, %*{"value": {"text": "edited"}})
      elif mode == "hitl-respond":
        options.options.interruptOn = @["echo"]
        options.options.onInterruptDecision = proc(interrupt: Interrupt): InterruptDecision =
          newInterruptDecision(INTERRUPT_RESPOND, response = "synthetic")
      elif mode == "middleware-replace":
        options.options.middleware = @[
          proc(runId: string, sessionId: string,
               call: var ToolCall) {.closure.} =
            if call.id == "original-id":
              call = newToolCall("replacement-id", "replacement",
                                 %*{"value": {"text": "edited"}})
        ]
      elif mode == "middleware-in-place":
        options.options.middleware = @[
          proc(runId: string, sessionId: string,
               call: var ToolCall) {.closure.} =
            if call.id == "original-id":
              call.arguments["value"]["text"] = %"edited"
        ]
      let result = runCandidate(options, newSession("exec01"), "go")
      assert result.output == "final"
      assert requests.items.len == 2
      assert requests.items[0].messages.len == 1
      assert requests.items[0].messages[0].role == ROLE_USER
      assert requests.items[0].messages[0].content == "go"
      var effective: ToolCall
      var resultValue: JsonNode
      var expectedNames: seq[string] = @[]
      if mode == "hitl-edit" or mode == "middleware-in-place":
        effective = newToolCall("original-id", "echo",
                                %*{"value": {"text": "edited"}})
        resultValue = %*{"value": {"text": "edited"}}
        expectedNames = @["echo", "untouched"]
      elif mode == "middleware-replace":
        effective = newToolCall("replacement-id", "replacement",
                                %*{"value": {"text": "edited"}})
        resultValue = %*{"value": {"text": "edited"}}
        expectedNames = @["replacement", "untouched"]
      elif mode == "hitl-respond":
        effective = newToolCall("original-id", "echo",
                                %*{"value": {"text": "original"}})
        resultValue = %"synthetic"
        expectedNames = @["untouched"]
      let untouched = newToolCall("untouched-id", "untouched",
                                  %*{"value": "untouched"})
      let second = requests.items[1]
      assert second.messages.len == 4
      assert second.messages[1].role == ROLE_ASSISTANT
      assert second.messages[1].content == "tool proposal"
      assert second.messages[1].toolCalls.len == 2
      assert sameCall(second.messages[1].toolCalls[0], effective)
      assert sameCall(second.messages[1].toolCalls[1], untouched)
      assert second.messages[2].role == ROLE_TOOL
      assert second.messages[2].toolId == effective.id
      assert jsonEquals(parseJsonText(second.messages[2].content), resultValue)
      assert second.messages[3].role == ROLE_TOOL
      assert second.messages[3].toolId == "untouched-id"
      assert jsonEquals(parseJsonText(second.messages[3].content),
                        %*{"value": "untouched"})
      assert executions.names == expectedNames
      assert jsonEquals(executions.arguments[^1], %*{"value": "untouched"})
      assert proposal.toolCalls[0].id == "original-id"
      assert jsonEquals(proposal.toolCalls[0].arguments,
                        %*{"value": {"text": "original"}})
      assert proposal.toolCalls[1].id == "untouched-id"

proc testExec02ModelMiddlewareOrdering() =
  type
    MiddlewareLog = ref object
      events: seq[string]

  proc record(name: string, log: MiddlewareLog): ModelMiddleware =
    return proc(next: ModelHandler): ModelHandler =
      return proc(request: Request): Response =
        log.events.add(name & ":before")
        let response = next(request)
        log.events.add(name & ":after")
        return response

  let expected = @["outer:before", "inner:before", "inner:after", "outer:after"]

  let nonStreamLog = MiddlewareLog()
  var options = newCandidateOptions(callbackModel(
    proc(request: Request): Response =
      newResponse(newMessageAssistant("hi"))))
  options.options.policy = proc(action: Action): Decision = newDecision(true)
  options.toolScope = some(newSeq[string]())
  options.modelMiddleware = @[record("outer", nonStreamLog),
                              record("inner", nonStreamLog)]
  assert runCandidate(options, newSession("exec02"), "go").output == "hi"
  assert nonStreamLog.events == expected

  let streamLog = MiddlewareLog()
  var streaming = staticModel("ignored")
  streaming.stream = proc(request: Request,
                          onDelta: proc(delta: string)): Response =
    onDelta("delta")
    return newResponse(newMessageAssistant("hi"))
  var streamOptions = newCandidateOptions(streaming)
  streamOptions.options.policy = proc(action: Action): Decision = newDecision(true)
  streamOptions.toolScope = some(newSeq[string]())
  streamOptions.options.onDelta = proc(delta: string) = discard
  streamOptions.modelMiddleware = @[record("outer", streamLog),
                                    record("inner", streamLog)]
  assert runCandidate(streamOptions, newSession("exec02"), "go").output == "hi"
  assert streamLog.events == expected

proc testExec03BatchOutcomeObservation() =
  type
    ObservationLog = ref object
      names: seq[string]
      values: seq[JsonNode]
      codes: seq[string]
    Counter = ref object
      value: int

  let observations = ObservationLog()
  let failCalls = Counter()
  let okCalls = Counter()
  let failTool = newTool("fail", "Fails", proc(arguments: JsonNode): JsonNode =
    inc failCalls.value
    raise newException(ValueError, "tool failed"))
  let okTool = newTool("ok", "Succeeds", proc(arguments: JsonNode): JsonNode =
    inc okCalls.value
    return %"ok-result")
  var modelCalls = 0
  let model = callbackModel(proc(request: Request): Response =
    inc modelCalls
    if modelCalls == 1:
      return newResponse(newMessageAssistant("", @[
        newToolCall("one", "fail", newJObject()),
        newToolCall("two", "ok", newJObject()),
      ]))
    return newResponse(newMessageAssistant("done")))
  var options = newCandidateOptions(model)
  options.options.policy = proc(action: Action): Decision = newDecision(true)
  options.options.tools = @[failTool, okTool]
  options.toolScope = some(@["fail", "ok"])
  options.maxParallelTools = 2
  options.onToolResult = proc(call: ToolCall, value: JsonNode,
                              error: CandidateError) =
    observations.names.add(call.name)
    observations.values.add(value)
    observations.codes.add(if error.isNil: "" else: error.code)
  let error = expectCandidateError("TOOL_INVOCATION_FAILED", "tool.invoke", proc() =
    discard runCandidate(options, newSession("exec03"), "go"))
  assert error.category == "tool"
  assert failCalls.value == 1
  assert okCalls.value == 1
  assert observations.names == @["fail", "ok"]
  assert observations.codes[0] == "TOOL_INVOCATION_FAILED"
  assert observations.codes[1] == ""
  assert jsonEquals(observations.values[1], %"ok-result")

proc testExec04CancellationTerminalOrdering() =
  type
    CancelFlag = ref object
      value: bool
    ProjectionState = ref object
      fail: bool
      attempts: int
      parts: seq[StreamPart]
      trace: seq[string]

  let preCommit = CancelFlag()
  var options = candidateBase()
  options.options.model = staticModel("done")
  options.cancellation = proc(): bool = preCommit.value
  options.afterRun = @[
    proc(runResult: Option[RunResult], error: CandidateError) {.closure.} =
      preCommit.value = true
  ]
  let projection = ProjectionState()
  options.options.onStream = proc(part: StreamPart) =
    projection.parts.add(part)
    if part.kind == "values" and part.step == 0 and
        getString(part.data, "status") == "cancelled":
      inc projection.attempts
      projection.trace.add("stream:cancelled")
      if projection.fail:
        raise newException(ValueError, "stream delivery failed")
    else:
      projection.trace.add("stream:" & part.kind)
  let sink = newSink()
  sink.handler = proc(event: Event) =
    projection.trace.add("event:" & event.kind)
  options.options.events = sink
  let error = expectCandidateError("AGENT_CANCELLED", "run.execute", proc() =
    discard runCandidate(options, newSession("exec04"), "go"))
  assert error.category == "lifecycle"
  assert sink.kinds == @["run.started", "run.failed"]
  assert projection.attempts == 1
  var projectionIndex = -1
  var failedIndex = -1
  for index, entry in projection.trace:
    if entry == "stream:cancelled":
      projectionIndex = index
    if entry == "event:run.failed":
      failedIndex = index
  assert projectionIndex >= 0 and failedIndex >= 0 and
    projectionIndex < failedIndex
  var count = 0
  for part in projection.parts:
    if part.kind != "values" or part.step != 0:
      continue
    if getString(part.data, "status") != "cancelled":
      continue
    inc count
    assert part.data.len == 2
    assert getString(part.data, "status") == "cancelled"
    assert getString(part.data, "reason") == "AGENT_CANCELLED"
    assert part.runId.len > 0 and part.sessionId == "exec04" and part.at.len > 0
  assert count == 1
  var terminal = 0
  for kind in sink.kinds:
    if kind in ["run.completed", "run.failed"]:
      inc terminal
  assert terminal == 1

  let failingProjection = ProjectionState()
  failingProjection.fail = true
  var failingOptions = candidateBase()
  failingOptions.options.model = staticModel("done")
  failingOptions.cancellation = proc(): bool = true
  failingOptions.options.onStream = proc(part: StreamPart) =
    failingProjection.parts.add(part)
    if part.kind == "values" and part.step == 0 and
        getString(part.data, "status") == "cancelled":
      inc failingProjection.attempts
      raise newException(ValueError, "stream delivery failed")
  let failingSink = newSink()
  failingOptions.options.events = failingSink
  let preserved = expectCandidateError("AGENT_CANCELLED", "run.execute", proc() =
    discard runCandidate(failingOptions, newSession("exec04-stream-fail"), "go"))
  assert preserved.category == "lifecycle"
  assert failingProjection.attempts == 1
  assert failingSink.kinds == @["run.started", "run.failed"]

  let committed = CancelFlag()
  var committedOptions = candidateBase()
  committedOptions.options.model = staticModel("done")
  committedOptions.cancellation = proc(): bool = committed.value
  let committedSink = newSink()
  committedSink.handler = proc(event: Event) =
    if event.kind == "run.completed":
      committed.value = true
  committedOptions.options.events = committedSink
  let result = runCandidate(committedOptions, newSession("exec04"), "go")
  assert result.output == "done"
  assert "run.completed" in committedSink.kinds
  assert "run.failed" notin committedSink.kinds
  terminal = 0
  for kind in committedSink.kinds:
    if kind in ["run.completed", "run.failed"]:
      inc terminal
  assert terminal == 1

proc testExec05PrimaryErrorPrecedence() =
  let native: ref CatchableError = newException(ValueError,
                                                "credential=do-not-export")
  var options = candidateBase()
  options.options.model = callbackModel(proc(request: Request): Response =
    raise native)
  options.afterRun = @[
    proc(runResult: Option[RunResult], error: CandidateError) {.closure.} =
      raise newException(ValueError, "cleanup credential")
  ]
  let sink = newSink()
  options.options.events = sink
  let error = expectCandidateError("AGENT_MODEL_FAILED", "model.generate", proc() =
    discard runCandidate(options, newSession("exec05"), "go"))
  assert error.cause == native
  assert sink.kinds == @["run.started", "run.failed"]

  let reportSink = newSink()
  reportSink.handler = proc(event: Event) =
    if event.kind == "run.failed":
      raise newException(ValueError, "reporting credential")
  var reporting = candidateBase()
  reporting.options.model = callbackModel(proc(request: Request): Response =
    raise native)
  reporting.options.events = reportSink
  let reported = expectCandidateError("AGENT_MODEL_FAILED", "model.generate", proc() =
    discard runCandidate(reporting, newSession("exec05"), "go"))
  assert reported.cause == native

  let failTool = newTool("fail", "Fails", proc(arguments: JsonNode): JsonNode =
    raise newException(ValueError, "tool failed"))
  var toolOptions = newCandidateOptions(callbackModel(
    proc(request: Request): Response =
      newResponse(newMessageAssistant("", @[
        newToolCall("one", "fail", newJObject())]))))
  toolOptions.options.policy = proc(action: Action): Decision = newDecision(true)
  toolOptions.options.tools = @[failTool]
  toolOptions.toolScope = some(@["fail"])
  toolOptions.onToolResult = proc(call: ToolCall, value: JsonNode,
                                  error: CandidateError) =
    raise newException(ValueError, "observation failed")
  let toolError = expectCandidateError("TOOL_INVOCATION_FAILED", "tool.invoke",
    proc() =
      discard runCandidate(toolOptions, newSession("exec05"), "go"))
  assert toolError.category == "tool"

proc testExec06CompletionDeliveryNoOpposite() =
  var kinds: seq[string] = @[]
  var options = candidateBase()
  options.options.model = staticModel("done")
  let sink = newSink()
  sink.handler = proc(event: Event) =
    kinds.add(event.kind)
    if event.kind == "run.completed":
      raise newException(ValueError, "completion delivery")
  options.options.events = sink
  let error = expectCandidateError("SINK_DELIVERY_FAILED", "sink.emit", proc() =
    discard runCandidate(options, newSession("exec06"), "go"))
  assert error.category == "transport"
  assert "run.completed" in kinds
  assert "run.failed" notin kinds

proc testErr03EffectCertainty() =
  let error = newCandidateError("AGENT_CANCELLED", "lifecycle", "run.execute")
  let cancelled = outcome(error)
  assert cancelled.state == "failed"
  assert cancelled.reason == "AGENT_CANCELLED"
  assert cancelled.effectCertainty == "unknown"
  assert not cancelled.retryAuthorized
  for code in @["AGENT_DEADLINE_EXCEEDED", "TOOL_INVOCATION_FAILED",
                "EXECUTION_INTERNAL"]:
    let candidate = outcome(newCandidateError(code, "lifecycle", "run.execute"))
    assert candidate.effectCertainty == "unknown"
    assert not candidate.retryAuthorized
  let committed = newExecutionOutcome(state = "succeeded",
                                      effectCertainty = "committed",
                                      effectVerified = true, retrySafe = true)
  assert committed.effectCertainty == "committed"
  assert committed.retryAuthorized
  let noEffect = newExecutionOutcome(effectCertainty = "no-effect",
                                     effectVerified = true, retrySafe = true)
  assert noEffect.retryAuthorized
  let unknown = newExecutionOutcome(effectCertainty = "unknown",
                                    effectVerified = true, retrySafe = true)
  assert not unknown.retryAuthorized
  var rejected = false
  try:
    discard newExecutionOutcome(effectCertainty = "zero")
  except ValueError:
    rejected = true
  assert rejected
  rejected = false
  try:
    discard newExecutionOutcome(state = "maybe")
  except ValueError:
    rejected = true
  assert rejected

proc testObs01BoundedMetricLabels() =
  let error = newCandidateError("TOOL_INVOCATION_FAILED", "tool", "tool.invoke")
  let labels = metricLabels(error)
  assert labels.len == 3
  assert labels[0][0] == "code" and labels[0][1] == "TOOL_INVOCATION_FAILED"
  assert labels[1][0] == "category" and labels[1][1] == "tool"
  assert labels[2][0] == "operation" and labels[2][1] == "tool.invoke"
  for key in @["run_id", "session_id", "message", "tool", "url", "arguments",
               "cause"]:
    var rejected = false
    try:
      discard metricLabels(error, @[(key, "value")])
    except ValueError:
      rejected = true
    assert rejected
  let other = newCandidateError("TOOL_INVOCATION_FAILED", "tool", "tool.invoke",
                                newException(ValueError, "different"))
  assert metricLabels(error) == metricLabels(other)
  let explicit = metricLabels("AGENT_MODEL_FAILED", "model", "model.generate")
  assert explicit == @[("code", "AGENT_MODEL_FAILED"),
                       ("category", "model"),
                       ("operation", "model.generate")]
  let overridden = metricLabels(error, @[("operation", "run.execute")])
  assert overridden[2][1] == "run.execute"

proc expectPortable(text: string; status: PortableStatus; code: string;
                    known: ExtensionKnown = nil) =
  let checked = validate(text, known)
  assert checked.status == status
  assert checked.report.code == code

proc testPortableConfig() =
  let known: ExtensionKnown = proc(identifier: string): bool =
    identifier == "acme.demo.v1"
  let valid = """{"localId":"agent:demo","core_config_version":"1.0","app":{"name":"Demo","description":"demo"},"model":{"id":"openai:gpt-5"},"observability":{"log_level":"info"},"profile":{"mode":"react","effort":"medium"},"tools":[{"name":"catalog.lookup","description":"lookup"}]}"""
  let loaded = load(valid)
  assert loaded.status == psOk
  assert loaded.config.modelId == "openai:gpt-5"
  assert loaded.config.logLevel == "info"
  assert loaded.config.profileMode == "react"
  assert allowsTool(loaded.config, "catalog.lookup")
  assert not allowsTool(loaded.config, "catalog.delete")

  let extensionConfig = """{"localId":"agent:demo","core_config_version":"1.0","app":{"name":"Demo"},"model":{"id":"openai:gpt-5"},"extensions":[{"id":"acme.demo.v1","config":{"x":1}}]}"""
  assert validate(extensionConfig, known).status == psOk
  expectPortable(extensionConfig, psInvalidSemantics, "INVALID_SEMANTICS")

  expectPortable("""{"localId":"a"}x""", psInvalidJson, "INVALID_JSON")
  expectPortable("""{"localId":"a","localId":"b","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"}}""",
    psInvalidJson, "INVALID_JSON")
  expectPortable("""{"core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"}}""",
    psInvalidSchema, "INVALID_SCHEMA")
  expectPortable("""{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"tools":[{"name":"bad/name"}]}""",
    psInvalidSchema, "INVALID_SCHEMA")
  expectPortable("""{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"tools":[{"name":"t"},{"name":"t"}]}""",
    psInvalidSchema, "INVALID_SCHEMA")
  expectPortable("""{"localId":"a","core_config_version":"1.0","app":{"name":"a"},"model":{"id":"m"}}""",
    psInvalidSemantics, "INVALID_SEMANTICS")
  expectPortable("""{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"extensions":[{"id":"acme"}]}""",
    psInvalidSchema, "INVALID_SCHEMA", known)

proc testExecutionDeadlineOutcome() =
  var ledger = newMemoryOutcomeLedger()
  var options = candidateBase()
  options.options.model = callbackModel(proc(request: Request): Response =
    assert deadlineActive() and deadlineOwned()
    assert remainingTimeMs().isSome
    return newResponse(newMessageAssistant("done")))
  options.deadlineMs = some(1000)
  options.outcomeLedger = proc(record: OutcomeRecord) =
    recordOutcome(ledger, record)
  let ok = runCandidate(options, newSession("deadline-ok"), "go")
  assert ok.output == "done"
  assert not deadlineActive()
  assert ledger.allRecords.len == 1
  let okRecord = ledger.allRecords[0]
  assert okRecord.state == "succeeded" and okRecord.reason == "OK"
  assert okRecord.effectCertainty == "unknown" and not okRecord.retryAuthorized

  ledger = newMemoryOutcomeLedger()
  var expired = candidateBase()
  expired.options.model = callbackModel(proc(request: Request): Response =
    while not deadlineExpired():
      discard
    return newResponse(newMessageAssistant("late")))
  expired.deadlineMs = some(1)
  expired.outcomeLedger = proc(record: OutcomeRecord) =
    recordOutcome(ledger, record)
  let deadlineError = expectCandidateError("AGENT_DEADLINE_EXCEEDED",
    "run.execute", proc() =
      discard runCandidate(expired, newSession("deadline-expired"), "go"))
  assert deadlineError.category == "lifecycle"
  assert not deadlineActive()
  assert ledger.allRecords.len == 1
  let expiredRecord = ledger.allRecords[0]
  assert expiredRecord.state == "failed"
  assert expiredRecord.reason == "AGENT_DEADLINE_EXCEEDED"
  assert expiredRecord.effectCertainty == "unknown"

  ledger = newMemoryOutcomeLedger()
  var cancelled = candidateBase()
  cancelled.options.model = staticModel("done")
  cancelled.cancellation = proc(): bool = true
  cancelled.outcomeLedger = proc(record: OutcomeRecord) =
    recordOutcome(ledger, record)
  discard expectCandidateError("AGENT_CANCELLED", "run.execute", proc() =
    discard runCandidate(cancelled, newSession("deadline-cancel"), "go"))
  assert ledger.allRecords.len == 1
  assert ledger.allRecords[0].state == "cancelled"
  assert ledger.allRecords[0].reason == "AGENT_CANCELLED"

  var combined = candidateBase()
  combined.options.model = callbackModel(proc(request: Request): Response =
    raise newException(ValueError, "model failed"))
  let cleanupError = newException(ValueError, "cleanup failed")
  combined.afterRun = @[
    proc(runResult: Option[RunResult], error: CandidateError) {.closure.} =
      raise cleanupError
  ]
  combined.outcomeLedger = proc(record: OutcomeRecord) =
    raise newException(ValueError, "ledger failed")
  let primary = expectCandidateError("AGENT_MODEL_FAILED", "model.generate",
    proc() =
      discard runCandidate(combined, newSession("deadline-secondary"), "go"))
  let secondary = secondaryErrorsOf(primary)
  assert secondary.len >= 2
  var sawCleanup = false
  var sawLedger = false
  for item in secondary:
    let candidate = cast[CandidateError](item)
    assert candidate.cause != nil
    let message = candidate.cause.msg
    if message == "cleanup failed":
      sawCleanup = true
    if message == "ledger failed":
      sawLedger = true
  assert sawCleanup and sawLedger

  var rejected = false
  try:
    validateOutcomeRecord(OutcomeRecord(runId: "", sessionId: "s",
                                        state: "failed", reason: "X",
                                        effectCertainty: "unknown",
                                        retryAuthorized: false))
  except ValueError:
    rejected = true
  assert rejected
  rejected = false
  try:
    validateOutcomeRecord(OutcomeRecord(runId: "r", sessionId: "s",
                                        state: "failed", reason: "X",
                                        effectCertainty: "unknown",
                                        retryAuthorized: true))
  except ValueError:
    rejected = true
  assert rejected


type
  CorrelationThreadArg = object
    sessionId: string
    runId: string
    seenRunId: string
    seenRootRunId: string
    seenParentRunId: string
    seenSessionId: string
    captured: bool
    ok: bool

proc correlationWorker(arg: ptr CorrelationThreadArg) {.thread.} =
  let state = arg
  let model = callbackModel(proc(request: Request): Response =
    let current = currentCorrelation()
    if current.isSome:
      let value = current.get()
      state.captured = true
      state.seenRunId = value.runId
      state.seenRootRunId = value.rootRunId
      state.seenParentRunId = value.parentRunId
      state.seenSessionId = value.sessionId
    return newResponse(newMessageAssistant("done")))
  try:
    var result: RunResult
    {.cast(gcsafe).}:
      result = runAgent(newAgentOptions(model), newSession(state.sessionId), "go")
    state.runId = result.runId
    state.ok = true
  except CatchableError:
    state.ok = false

proc testExecutionCorrelation() =
  assert(currentCorrelation().isNone, "correlation absent before run")
  var modelSeen: seq[ExecutionCorrelation] = @[]
  var policySeen: seq[ExecutionCorrelation] = @[]
  var middlewareSeen: seq[ExecutionCorrelation] = @[]
  var toolSeen: seq[ExecutionCorrelation] = @[]
  var modelCalls = 0
  let model = callbackModel(proc(request: Request): Response =
    modelSeen.add(currentCorrelation().get())
    inc modelCalls
    if modelCalls == 1:
      return newResponse(newMessageAssistant("", @[
        newToolCall("c1", "echo", %*{"text": "hi"})]))
    return newResponse(newMessageAssistant("done")))
  let tool = newTool("echo", "Echo", proc(arguments: JsonNode): JsonNode =
    toolSeen.add(currentCorrelation().get())
    return arguments)
  var options = newAgentOptions(model)
  options.tools = @[tool]
  options.allowedTools = @["echo"]
  options.policy = proc(action: Action): Decision =
    policySeen.add(currentCorrelation().get())
    return newDecision(true)
  options.middleware = @[
    proc(runId: string, sessionId: string, call: var ToolCall) =
      middlewareSeen.add(currentCorrelation().get())
  ]
  let result = runAgent(options, newSession("s1"), "go")
  assert(currentCorrelation().isNone, "correlation absent after run")
  assert(modelSeen.len >= 1 and policySeen.len >= 1 and
    middlewareSeen.len == 1 and toolSeen.len == 1,
    "correlation observed across boundaries")
  for seen in modelSeen & policySeen & middlewareSeen & toolSeen:
    assert(seen.runId == result.runId and seen.rootRunId == result.runId and
      seen.parentRunId == "" and seen.sessionId == "s1",
      "correlation snapshot matches run")

  var childSeen: seq[ExecutionCorrelation] = @[]
  let childModel = callbackModel(proc(request: Request): Response =
    childSeen.add(currentCorrelation().get())
    return newResponse(newMessageAssistant("child")))
  var childOptions = newAgentOptions(childModel)
  var parentSeen: seq[ExecutionCorrelation] = @[]
  var parentAfter: seq[ExecutionCorrelation] = @[]
  let parentModel = callbackModel(proc(request: Request): Response =
    parentSeen.add(currentCorrelation().get())
    discard runAgent(childOptions, newSession("child-session"), "child")
    parentAfter.add(currentCorrelation().get())
    return newResponse(newMessageAssistant("done")))
  var parentOptions = newAgentOptions(parentModel)
  let parentResult = runAgent(parentOptions, newSession("parent-session"), "go")
  assert(currentCorrelation().isNone, "correlation absent after nested run")
  assert(parentSeen.len == 1 and parentAfter.len == 1 and childSeen.len == 1,
    "nested correlation observed")
  assert(parentSeen[0].runId == parentResult.runId and
    parentSeen[0].rootRunId == parentResult.runId and
    parentSeen[0].parentRunId == "" and
    parentSeen[0].sessionId == "parent-session",
    "parent correlation identity")
  assert(parentAfter[0] == parentSeen[0],
    "parent correlation restored after nested run")
  assert(childSeen[0].runId != parentResult.runId and
    childSeen[0].runId.len > 0 and
    childSeen[0].rootRunId == parentResult.runId and
    childSeen[0].parentRunId == parentResult.runId and
    childSeen[0].sessionId == "child-session",
    "child correlation linkage")

  let failing = callbackModel(proc(request: Request): Response =
    raise newException(ValueError, "correlation failure"))
  var failed = false
  try:
    discard runAgent(newAgentOptions(failing), newSession("fail-session"), "go")
  except ValueError:
    failed = true
  assert(failed and currentCorrelation().isNone,
    "correlation restored after model error")

  var denyChildOptions = newAgentOptions(childModel)
  denyChildOptions.policy = proc(action: Action): Decision =
    return newDecision(false, "denied")
  var denyParentAfter: seq[ExecutionCorrelation] = @[]
  let denyParentModel = callbackModel(proc(request: Request): Response =
    try:
      discard runAgent(denyChildOptions, newSession("deny-child"), "child")
    except CatchableError:
      discard
    denyParentAfter.add(currentCorrelation().get())
    return newResponse(newMessageAssistant("done")))
  let denyParentResult = runAgent(newAgentOptions(denyParentModel),
    newSession("deny-parent"), "go")
  assert(denyParentAfter.len == 1 and
    denyParentAfter[0].runId == denyParentResult.runId and
    denyParentAfter[0].parentRunId == "" and
    currentCorrelation().isNone,
    "correlation restored after nested error")

  var firstThreadArg = CorrelationThreadArg(sessionId: "a")
  var secondThreadArg = CorrelationThreadArg(sessionId: "b")
  var threads: array[2, Thread[ptr CorrelationThreadArg]]
  createThread(threads[0], correlationWorker, addr firstThreadArg)
  createThread(threads[1], correlationWorker, addr secondThreadArg)
  joinThreads(threads)
  assert(firstThreadArg.ok and secondThreadArg.ok)
  assert(firstThreadArg.captured and secondThreadArg.captured)
  assert(firstThreadArg.runId != secondThreadArg.runId)
  assert(firstThreadArg.seenRunId == firstThreadArg.runId and
    firstThreadArg.seenRootRunId == firstThreadArg.runId and
    firstThreadArg.seenParentRunId == "" and
    firstThreadArg.seenSessionId == "a")
  assert(secondThreadArg.seenRunId == secondThreadArg.runId and
    secondThreadArg.seenRootRunId == secondThreadArg.runId and
    secondThreadArg.seenParentRunId == "" and
    secondThreadArg.seenSessionId == "b")
  assert(currentCorrelation().isNone)

proc testCandidateExecutionCorrelation() =
  assert(currentCorrelation().isNone, "candidate correlation absent before run")
  var modelSeen: seq[ExecutionCorrelation] = @[]
  var policySeen: seq[ExecutionCorrelation] = @[]
  var toolSeen: seq[ExecutionCorrelation] = @[]
  var modelCalls = 0
  let tool = newTool("echo", "Echo", proc(arguments: JsonNode): JsonNode =
    toolSeen.add(currentCorrelation().get())
    return arguments)
  let model = callbackModel(proc(request: Request): Response =
    modelSeen.add(currentCorrelation().get())
    inc modelCalls
    if modelCalls == 1:
      return newResponse(newMessageAssistant("", @[
        newToolCall("c1", "echo", newJObject())]))
    return newResponse(newMessageAssistant("done")))
  var options = newCandidateOptions(model)
  options.options.tools = @[tool]
  options.toolScope = some(@["echo"])
  options.options.policy = proc(action: Action): Decision =
    policySeen.add(currentCorrelation().get())
    return newDecision(true)
  let result = runCandidate(options, newSession("candidate-session"), "go")
  assert(currentCorrelation().isNone, "candidate correlation absent after run")
  assert(modelSeen.len == 2 and policySeen.len > 0 and toolSeen.len == 1,
    "candidate correlation observed across callbacks")
  for seen in modelSeen & policySeen & toolSeen:
    assert(seen.runId == result.runId and seen.rootRunId == result.runId and
      seen.parentRunId == "" and seen.sessionId == "candidate-session",
      "candidate correlation snapshot matches run")

  var childSeen: seq[ExecutionCorrelation] = @[]
  let childModel = callbackModel(proc(request: Request): Response =
    childSeen.add(currentCorrelation().get())
    return newResponse(newMessageAssistant("child")))
  var childOptions = newCandidateOptions(childModel)
  childOptions.allowNoPolicy = true
  childOptions.toolScope = some(newSeq[string]())
  let childAgent = newCandidateAgent(childOptions)
  var parentSeen: seq[ExecutionCorrelation] = @[]
  var parentAfter: seq[ExecutionCorrelation] = @[]
  let parentModel = callbackModel(proc(request: Request): Response =
    parentSeen.add(currentCorrelation().get())
    discard runCandidate(childAgent, newSession("child-session"), "child")
    parentAfter.add(currentCorrelation().get())
    return newResponse(newMessageAssistant("done")))
  var parentOptions = newCandidateOptions(parentModel)
  parentOptions.allowNoPolicy = true
  parentOptions.toolScope = some(newSeq[string]())
  let parentResult = runCandidate(parentOptions,
    newSession("parent-session"), "go")
  assert(currentCorrelation().isNone,
    "candidate correlation absent after nested run")
  assert(parentSeen.len == 1 and parentAfter.len == 1 and childSeen.len == 1,
    "candidate nested correlations observed")
  assert(parentSeen[0].runId == parentResult.runId and
    parentSeen[0].rootRunId == parentResult.runId and
    parentSeen[0].parentRunId == "" and
    parentSeen[0].sessionId == "parent-session",
    "candidate parent correlation identity")
  assert(parentAfter[0] == parentSeen[0],
    "candidate parent correlation restored after nested run")
  assert(childSeen[0].runId != parentResult.runId and
    childSeen[0].runId.len > 0 and
    childSeen[0].rootRunId == parentResult.runId and
    childSeen[0].parentRunId == parentResult.runId and
    childSeen[0].sessionId == "child-session",
    "candidate child correlation linkage")

  var failedSeen: seq[ExecutionCorrelation] = @[]
  let failing = callbackModel(proc(request: Request): Response =
    failedSeen.add(currentCorrelation().get())
    raise newException(ValueError, "candidate correlation failure"))
  var failOptions = newCandidateOptions(failing)
  failOptions.allowNoPolicy = true
  failOptions.toolScope = some(newSeq[string]())
  var failed = false
  try:
    discard runCandidate(failOptions, newSession("fail-session"), "go")
  except CandidateError:
    failed = true
  assert(failed and failedSeen.len == 1 and currentCorrelation().isNone,
    "candidate correlation restored after model error")
  assert(failedSeen[0].sessionId == "fail-session" and
    failedSeen[0].rootRunId == failedSeen[0].runId and
    failedSeen[0].parentRunId == "",
    "candidate correlation visible during failing callback")

testExecutionCorrelation()
testCandidateExecutionCorrelation()
testCandidateGovernance()
testCandidateRetainedGovernance()
testCandidateToolBinding()
testCandidateErrors()
testExec01EffectiveCallHistory()
testExec02ModelMiddlewareOrdering()
testExec03BatchOutcomeObservation()
testExec04CancellationTerminalOrdering()
testExec05PrimaryErrorPrecedence()
testExec06CompletionDeliveryNoOpposite()
testErr03EffectCertainty()
testExecutionDeadlineOutcome()
testObs01BoundedMetricLabels()
testPortableConfig()
testPortableSharedConfig()
testHttpBudget()
runHttpBudgetFixtureTests()
discard runSpec04All()
discard runSpec05All()
runLifecycleTests()
echo "nim tests passed"
