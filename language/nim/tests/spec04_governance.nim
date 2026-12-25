import std/[json, options, strutils, tables]

import praxo/agent
import praxo/errors
import praxo/hitl
import praxo/jsonutil
import praxo/models
import praxo/runtime
import praxo/contract04/json_strict
import ./spec04_support

proc policyMatches04(definition: JsonNode, action: Action): Decision =
  if action.kind != "tool.invoke":
    return allow04(action)
  if action.toolName in getStrSeq(definition, "denyTools"):
    return Decision(allowed: false, reason: "denied")
  var path = optStr(definition, "allowNestedPath")
  if path.len == 0:
    path = optStr(definition, "allowArgument")
  if path.len > 0:
    var value = action.arguments
    for key in path.split('.'):
      if not value.isNil and value.kind == JObject and value.hasKey(key):
        value = value[key]
      else:
        value = newJNull()
    var allowed = false
    for candidate in getArray(definition, "allowValues"):
      if jsonEquals(value, candidate):
        allowed = true
    return Decision(allowed: allowed, reason: if allowed: "" else: "denied")
  return allow04(action)

proc governanceSuite04*() =
  let fixture = governanceFixture()
  var common = 0
  var skipped = 0
  for raw in getArray(fixture, "vectors"):
    let vector = raw
    if getString(vector, "scope") == "seam":
      check04(fixture.hasKey("seams") and
        getNode(fixture, "seams").hasKey(getString(vector, "requiresSeam")),
        "seam skip must be declared in fixture seams")
      inc skipped
      continue
    let names = getStrSeq(vector, "tools")
    var invoked: seq[JsonNode] = @[]
    var invokedNames: seq[string] = @[]
    var tools: seq[Tool] = @[]
    for toolName in names:
      let captured = toolName
      tools.add(newTool(captured, captured, proc(arguments: JsonNode): JsonNode =
        invoked.add(copy04(arguments))
        invokedNames.add(captured)
        return %"recorded"))
    let sink = newSink()
    let scripted = makeScriptModel04(getNode(vector, "script"))
    let model = scripted.model
    var lastAuthorized = ""
    var hasLastAuthorized = false
    let policyErrorOnTool = optStr(vector, "policyErrorOnTool")
    let policyDefinition =
      if vector.hasKey("policy"): copy04(getNode(vector, "policy")) else: newJObject()
    let policy = proc(action: Action): Decision =
      if action.kind != "tool.invoke":
        return allow04(action)
      lastAuthorized = action.toolName
      hasLastAuthorized = true
      if policyErrorOnTool.len > 0 and action.toolName == policyErrorOnTool:
        raise newException(ValueError, "backend failed")
      return policyMatches04(policyDefinition, action)

    var options = newAgentOptions(model)
    options.tools = tools
    options.policy = policy
    options.requirePolicy = true
    options.requireToolScope = true
    options.allowedTools = names
    options.events = sink
    options.maxSteps = getInt(vector, "maxSteps", 8)

    let vectorRef = vector
    options.middleware.add(proc(runId: string, sessionId: string, call: var ToolCall) =
      let deepPatch = vectorRef.hasKey("beforeToolDeepPatch")
      let hasPatch = vectorRef.hasKey("beforeToolPatch")
      if deepPatch or hasPatch:
        let patch = copy04(if deepPatch: getNode(vectorRef, "beforeToolDeepPatch")
                           else: getNode(vectorRef, "beforeToolPatch"))
        if call.arguments.isNil or call.arguments.kind != JObject:
          call.arguments = newJObject()
        updateObject04(call.arguments, patch)
      let renameTo = optStr(vectorRef, "beforeToolRename")
      if renameTo.len > 0:
        call.name = renameTo)

    if vector.hasKey("interruptTool") and
        getNode(vector, "interruptTool").kind == JString:
      options.interruptOn = @[getString(vector, "interruptTool")]
      let mode = getString(vector, "interrupt")
      options.onInterruptDecision = proc(interrupt: Interrupt): InterruptDecision =
        if vectorRef.hasKey("approvalCallbackPatch"):
          let patch = copy04(getNode(vectorRef, "approvalCallbackPatch"))
          if not interrupt.call.arguments.isNil and
              interrupt.call.arguments.kind == JObject:
            updateObject04(interrupt.call.arguments, patch)
        if mode == "edit":
          return newInterruptDecision(INTERRUPT_EDIT,
            copy04(getNode(vectorRef, "interruptArguments")))
        if mode == "reject":
          return newInterruptDecision(INTERRUPT_REJECT, newJNull(), "",
            "fixture rejected")
        return newInterruptDecision(INTERRUPT_APPROVE)

    var failure: ref CatchableError = nil
    var runOutcome: RunResult
    var hasResult = false
    try:
      runOutcome = runAgent(options, Session(id: "gov04", messages: @[]), "go")
      hasResult = true
    except CatchableError as error:
      failure = error
    let expectation = getNode(vector, "expect")
    var outcomes: seq[JsonNode] = @[]
    if expectation.hasKey("acceptedOutcomes"):
      outcomes = getArray(expectation, "acceptedOutcomes")
    else:
      outcomes = @[expectation]
    proc matches04(expected: JsonNode): bool =
      let expectError = getBool(expected, "error", false)
      if expectError != (not failure.isNil):
        return false
      if expected.hasKey("errorCode"):
        if failure.isNil or errorCode(failure) != getString(expected, "errorCode"):
          return false
      if expected.hasKey("errorContains"):
        if failure.isNil or not failure.msg.contains(getString(expected, "errorContains")):
          return false
      if expected.hasKey("output"):
        if not hasResult or runOutcome.output != getString(expected, "output"):
          return false
      if expected.hasKey("toolInvocations"):
        if invoked.len != getInt(expected, "toolInvocations"):
          return false
      if expected.hasKey("events"):
        if not jsonEquals(jsonStrings(sink.kinds), getNode(expected, "events")):
          return false
      if expected.hasKey("invokedArguments"):
        if not jsonEquals(%invoked, getNode(expected, "invokedArguments")):
          return false
      if expected.hasKey("invokedToolNames"):
        if not jsonEquals(jsonStrings(invokedNames), getNode(expected, "invokedToolNames")):
          return false
      if expected.hasKey("lastAuthorizedToolName"):
        if not hasLastAuthorized or lastAuthorized != getString(expected, "lastAuthorizedToolName"):
          return false
      return true
    var matched = false
    for expected in outcomes:
      if matches04(expected):
        matched = true
    check04(matched, getString(vector, "id") & ": failure=" &
      (if failure.isNil: "null" else: failure.msg) &
      " effects=" & $invoked.len &
      " events=" & $sink.kinds)
    if failure.isNil and invoked.len > 0:
      let history = scripted.state.history[^1]
      var calls: seq[ToolCall] = @[]
      var results: seq[Message] = @[]
      for message in history:
        for call in message.toolCalls:
          calls.add(call)
        if message.role == ROLE_TOOL:
          results.add(message)
      check04(calls.len == invoked.len, "final history call count")
      for i in 0 ..< calls.len:
        check04(jsonEquals(calls[i].arguments, invoked[i]), "final arguments/history")
        check04(calls[i].name == invokedNames[i], "final names/history")
      check04(calls.len == results.len, "final ids/history count")
      for i in 0 ..< results.len:
        check04(results[i].toolId == calls[i].id, "final ids/history")
    inc common
  check04(common == 11 and skipped == 1, "complete active governance inventory")
  echo "SPEC04 governance common=", common, " passed; skipped=", skipped,
    " Go-only on-tool-call seam"
