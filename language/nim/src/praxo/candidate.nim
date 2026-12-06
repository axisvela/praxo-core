import std/json
import std/options
import std/times

import ./agent
import ./candidate/errors
import ./hitl
import ./jsonutil
import ./middleware
import ./models
import ./runtime

export errors

type
  CandidateOptions* = ref object
    options*: AgentOptions
    toolScope*: Option[seq[string]]
    allowNoPolicy*: bool
    allowAllTools*: bool

  CandidateAgent* = ref object
    options*: CandidateOptions

  Effective = object
    model: Model
    tools: seq[Tool]
    scope: seq[string]
    policy: Policy
    events: Sink
    systemPrompt: string
    maxSteps: int
    maxTokens: int
    pii: bool
    structuredOutput: Option[StructuredOutput]
    modelCallLimit: int
    toolCallLimit: int
    middleware: seq[ToolMiddleware]
    onDelta: proc(delta: string) {.closure.}
    interruptOn: seq[string]
    onInterruptDecision: InterruptHandler
    onInterrupt: InterruptApproval
    toolSelection: Option[ToolSelection]

var runSequence = 0

proc newCandidateOptions*(model: Model): CandidateOptions =
  return CandidateOptions(options: newAgentOptions(model),
                          toolScope: none(seq[string]))

proc allRegisteredTools*(candidate: CandidateOptions) =
  var names: seq[string] = @[]
  for tool in candidate.options.tools:
    names.add(tool.name)
  candidate.toolScope = some(names)

proc newCandidateAgent*(options: CandidateOptions): CandidateAgent =
  return CandidateAgent(options: options)

proc copyJsonNode(value: JsonNode): JsonNode =
  if value.isNil:
    return nil
  return parseJson(encodeJson(value))

proc findToolIndex(tools: seq[Tool], name: string): int =
  for index, tool in tools:
    if tool.name == name:
      return index
  return -1

proc advertiseSpecs(eff: Effective): seq[ToolSpec] =
  for tool in eff.tools:
    if tool.name in eff.scope:
      result.add(newToolSpec(tool.name, tool.description))
  if eff.toolSelection.isSome:
    result = selectTools(eff.toolSelection.get(), result)

proc piiMessages(eff: Effective, messages: seq[Message]): seq[Message] =
  if not eff.pii:
    return messages
  result = @[]
  for original in messages:
    var message = original
    message.content = piiRedact(message.content)
    message.contentBlocks = @[]
    for entry in original.contentBlocks:
      var item = entry
      item.text = piiRedact(item.text)
      message.contentBlocks.add(item)
    var toolCalls: seq[ToolCall] = @[]
    for call in original.toolCalls:
      var item = call
      item.arguments = redactValue(item.arguments)
      toolCalls.add(item)
    message.toolCalls = toolCalls
    result.add(message)

proc authorizeEffective(eff: Effective, action: Action) =
  if eff.policy.isNil:
    return
  let decision = eff.policy(action)
  if decision.allowed:
    return
  fail("AGENT_POLICY_DENIED", "governance", "policy.authorize")

proc emitEvent(events: Sink, kind, sessionId, runId: string, data: JsonNode) =
  if events.isNil:
    return
  boundary("sink.emit"):
    events.emit(newEvent(kind, sessionId, runId, data))

proc validateResponse(response: Response, operation: string) =
  if response.message.role.len == 0:
    fail("MODEL_RESPONSE", "model", operation)

proc applyInterruptEffective(eff: Effective, active: var ToolCall, runId,
                             sessionId: string): tuple[skip: bool, response: string] =
  if active.name notin eff.interruptOn:
    return (false, "")
  if eff.onInterruptDecision.isNil and eff.onInterrupt.isNil:
    fail("AGENT_INTERRUPT_UNHANDLED", "configuration", "approval.decide")
  var data = newJObject()
  data["name"] = %active.name
  data["arguments"] = if active.arguments.isNil: newJObject() else: active.arguments
  emitEvent(eff.events, "tool.interrupt", sessionId, runId, data)
  let interrupt = newInterrupt(runId, sessionId, active)
  if not eff.onInterruptDecision.isNil:
    let decision = eff.onInterruptDecision(interrupt)
    case decision.action
    of INTERRUPT_APPROVE:
      return (false, "")
    of INTERRUPT_EDIT:
      if decision.arguments.isNil:
        fail("AGENT_INTERRUPT_DECISION_INVALID", "governance", "approval.decide")
      active.arguments = decision.arguments
      return (false, "")
    of INTERRUPT_REJECT:
      fail("AGENT_APPROVAL_DENIED", "governance", "approval.decide")
    of INTERRUPT_RESPOND:
      return (true, decision.response)
    else:
      fail("AGENT_INTERRUPT_DECISION_INVALID", "governance", "approval.decide")
  if not eff.onInterrupt(interrupt):
    fail("AGENT_APPROVAL_DENIED", "governance", "approval.decide")
  return (false, "")

proc snapshot(candidate: CandidateOptions): Effective =
  if candidate.isNil:
    fail("AGENT_INVALID_OPTIONS", "configuration", "run.validate")
  let source = candidate.options
  if source.model.isNil:
    fail("AGENT_MODEL_REQUIRED", "configuration", "run.validate")
  if source.policy.isNil and (not candidate.allowNoPolicy or source.requirePolicy):
    fail("AGENT_POLICY_REQUIRED", "configuration", "run.validate")
  if candidate.allowAllTools and candidate.toolScope.isSome:
    fail("AGENT_INVALID_OPTIONS", "configuration", "run.validate")
  var scope: seq[string] = @[]
  if candidate.toolScope.isSome:
    for name in candidate.toolScope.get():
      scope.add(name)
  elif candidate.allowAllTools and not source.requireToolScope:
    for tool in source.tools:
      scope.add(tool.name)
  else:
    fail("AGENT_TOOL_SCOPE_REQUIRED", "configuration", "run.validate")
  for name in scope:
    if name.len == 0:
      fail("AGENT_INVALID_OPTIONS", "configuration", "run.validate")
  result.model = source.model
  result.tools = @[]
  for tool in source.tools:
    result.tools.add(tool)
  result.scope = scope
  result.policy = source.policy
  result.events = source.events
  result.systemPrompt = source.systemPrompt
  result.maxSteps = source.maxSteps
  result.maxTokens = source.maxTokens
  result.pii = source.pii
  result.structuredOutput = source.structuredOutput
  result.modelCallLimit = source.modelCallLimit
  result.toolCallLimit = source.toolCallLimit
  result.middleware = @[]
  for handler in source.middleware:
    result.middleware.add(handler)
  result.interruptOn = @[]
  for name in source.interruptOn:
    result.interruptOn.add(name)
  result.toolSelection = source.toolSelection
  if source.onDelta != nil:
    let handler = source.onDelta
    result.onDelta = proc(delta: string) =
      boundary("stream.deliver"):
        handler(delta)
  if source.onInterruptDecision != nil:
    let handler = source.onInterruptDecision
    result.onInterruptDecision = proc(interrupt: Interrupt): InterruptDecision =
      boundary("hook.invoke"):
        handler(interrupt)
  if source.onInterrupt != nil:
    let handler = source.onInterrupt
    result.onInterrupt = proc(interrupt: Interrupt): bool =
      boundary("hook.invoke"):
        handler(interrupt)

proc execute(eff: Effective, session: Session, prompt: string): RunResult =
  var messages: seq[Message] = @[]
  messages.add(session.messages)
  if eff.systemPrompt.len > 0:
    messages.insert(newMessage(ROLE_SYSTEM, eff.systemPrompt), 0)
  messages.add(newMessage(ROLE_USER, prompt))
  let now = getTime()
  inc runSequence
  let runId = "run-" & $now.toUnix() & "-" & $now.nanosecond & "-" & $runSequence
  var suppressFailure = false
  try:
    emitEvent(eff.events, "run.started", session.id, runId, newJNull())
    let maxSteps = if eff.maxSteps > 0: eff.maxSteps else: 8
    var total = newUsage()
    let limits = callLimit(eff.modelCallLimit, eff.toolCallLimit)
    for step in 1 .. maxSteps:
      let specs = advertiseSpecs(eff)
      let modelMessages = piiMessages(eff, messages)
      boundary("policy.authorize"):
        authorizeEffective(eff, newAction("model.generate", session.id))
      var response: Response
      if eff.onDelta.isNil:
        response = boundary("model.generate"):
          limits.modelCall()
          let value = eff.model.generate(newRequest(modelMessages, specs))
          validateResponse(value, "model.generate")
          value
      else:
        if eff.model.stream.isNil:
          fail("MODEL_OPERATION_UNSUPPORTED", "model", "model.stream")
        response = boundary("model.stream"):
          limits.modelCall()
          let value = eff.model.stream(newRequest(modelMessages, specs), eff.onDelta)
          validateResponse(value, "model.stream")
          value
      total = addUsage(total, response.usage)
      if eff.maxTokens > 0 and total.inputTokens + total.outputTokens > eff.maxTokens:
        fail("AGENT_MAX_TOKENS", "resource", "run.execute")
      messages.add(response.message)
      if response.message.toolCalls.len == 0:
        var output = response.message.content
        if eff.structuredOutput.isSome:
          let checked = boundary("model.generate"):
            eff.structuredOutput.get().apply(output)
          if checked.code.len > 0:
            fail("AGENT_STRUCTURED_OUTPUT", "model", "model.generate")
          output = checked.output
        suppressFailure = true
        emitEvent(eff.events, "run.completed", session.id, runId, newJNull())
        return newRunResult(runId, output, step, total)
      for callValue in response.message.toolCalls:
        let originalName = callValue.name
        let originalArguments = copyJsonNode(callValue.arguments)
        if originalName notin eff.scope:
          fail("AGENT_TOOL_NOT_ALLOWED", "governance", "tool.authorize")
        boundary("policy.authorize"):
          authorizeEffective(eff, newAction("tool.invoke", session.id, originalName,
                                           copyJsonNode(originalArguments)))
        var active = callValue
        for handler in eff.middleware:
          boundary("middleware.invoke"):
            handler(runId, session.id, active)
        if active.name notin eff.scope:
          fail("AGENT_TOOL_NOT_ALLOWED", "governance", "tool.authorize")
        let outcome = applyInterruptEffective(eff, active, runId, session.id)
        if outcome.skip:
          messages.add(newMessageTool(encodeJson(%outcome.response), active.id))
          continue
        if active.name notin eff.scope:
          fail("AGENT_TOOL_NOT_ALLOWED", "governance", "tool.authorize")
        if active.name != originalName or
            not jsonEquals(active.arguments, originalArguments):
          boundary("policy.authorize"):
            authorizeEffective(eff, newAction("tool.invoke", session.id, active.name,
                                             copyJsonNode(active.arguments)))
        let index = findToolIndex(eff.tools, active.name)
        if index < 0:
          fail("TOOL_NOT_FOUND", "tool", "tool.resolve")
        if eff.toolSelection.isSome:
          boundary("tool.authorize"):
            checkToolSelected(eff.toolSelection.get(), active.name)
        boundary("tool.invoke"):
          limits.toolCall()
        var data = newJObject()
        data["name"] = %active.name
        data["arguments"] = if active.arguments.isNil: newJObject()
                            else: copyJsonNode(active.arguments)
        emitEvent(eff.events, "tool.call", session.id, runId, data)
        let value = boundary("tool.invoke"):
          eff.tools[index].call(active.arguments)
        let wire = boundary("tool.result"):
          encodeJson(if eff.pii: redactValue(value) else: value)
        messages.add(newMessageTool(wire, active.id))
    fail("AGENT_MAX_STEPS", "resource", "run.execute")
  except CatchableError as error:
    let primary =
      if error of CandidateError: CandidateError(error)
      else: classify(error, "run.execute")
    if not suppressFailure:
      try:
        emitEvent(eff.events, "run.failed", session.id, runId, projection(primary))
      except CatchableError:
        discard
    raise primary

proc runCandidate*(agent: CandidateAgent, session: Session, prompt: string): RunResult =
  let eff = boundary("run.execute"):
    boundary("run.validate"):
      snapshot(agent.options)
  return execute(eff, session, prompt)

proc runCandidate*(candidate: CandidateOptions, session: Session,
                   prompt: string): RunResult =
  return runCandidate(newCandidateAgent(candidate), session, prompt)
