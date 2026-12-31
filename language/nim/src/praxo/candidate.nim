import std/json
import std/options
import std/times

import ./agent
import ./errors as coreErrors
import ./candidate/errors
import ./candidate/outcome
import ./hitl
import ./internal/correlation as correlationState
import ./jsonutil
import ./middleware
import ./models
import ./runtime

export errors
export outcome

type
  ModelHandler* = proc(request: Request): Response {.closure.}
  ModelMiddleware* = proc(next: ModelHandler): ModelHandler {.closure.}
  AfterRun* = proc(result: Option[RunResult], error: CandidateError) {.closure.}
  ToolResultObserver* = proc(call: ToolCall, value: JsonNode,
                             error: CandidateError) {.closure.}
  Cancellation* = proc(): bool {.closure.}

  CandidateOptions* = ref object
    options*: AgentOptions
    toolScope*: Option[seq[string]]
    allowNoPolicy*: bool
    allowAllTools*: bool
    modelMiddleware*: seq[ModelMiddleware]
    onToolResult*: ToolResultObserver
    maxParallelTools*: int
    cancellation*: Cancellation
    afterRun*: seq[AfterRun]
    deadlineMs*: Option[int]
    outcomeLedger*: OutcomeLedger

  CandidateAgent* = ref object
    options*: CandidateOptions
    assembledTools: Option[seq[string]]
    assembledToolBindings: Option[seq[Tool]]

  Effective = object
    lifecycleObserver: LifecycleObserver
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
    onStream: proc(part: StreamPart) {.closure.}
    interruptOn: seq[string]
    onInterruptDecision: InterruptHandler
    onInterrupt: InterruptApproval
    toolSelection: Option[ToolSelection]
    modelMiddleware: seq[ModelMiddleware]
    onToolResult: ToolResultObserver
    maxParallelTools: int
    cancellation: Cancellation
    afterRun: seq[AfterRun]
    deadlineMs: Option[int]
    outcomeLedger: OutcomeLedger

  RunControl = ref object
    afterRunDone: bool
    suppressReport: bool

  PreparedTool = object
    lifecycleAction: LifecycleSpan
    toolIndex: int
    call: ToolCall
    skip: bool
    response: string

  ToolOutcome = object
    call: ToolCall
    index: int
    value: JsonNode
    message: Message
    error: CandidateError

var runSequence = 0

proc newCandidateOptions*(model: Model): CandidateOptions =
  return CandidateOptions(options: newAgentOptions(model),
                          toolScope: none(seq[string]))

proc allRegisteredTools*(candidate: CandidateOptions) =
  var names: seq[string] = @[]
  for tool in candidate.options.tools:
    names.add(tool.name)
  candidate.toolScope = some(names)

proc sortToolsByName(tools: var seq[Tool]) =
  for index in 1 ..< tools.len:
    let current = tools[index]
    var position = index
    while position > 0 and tools[position - 1].name > current.name:
      tools[position] = tools[position - 1]
      dec position
    tools[position] = current

proc newCandidateAgent*(options: CandidateOptions): CandidateAgent =
  var assembled = none(seq[string])
  var bindings = none(seq[Tool])
  if not options.isNil:
    var scopeNames: seq[string] = @[]
    var hasScope = false
    if options.toolScope.isSome:
      hasScope = true
      for name in options.toolScope.get():
        scopeNames.add(name)
    elif options.allowAllTools:
      hasScope = true
      for tool in options.options.tools:
        scopeNames.add(tool.name)
      assembled = some(scopeNames)
    if hasScope:
      var bound: seq[Tool] = @[]
      for tool in options.options.tools:
        if tool.name in scopeNames:
          bound.add(tool)
      sortToolsByName(bound)
      bindings = some(bound)
  return CandidateAgent(options: options, assembledTools: assembled,
                        assembledToolBindings: bindings)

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
      result.add(newToolSpec(tool.name, tool.description,
        tool.parameters, tool.risk))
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
  observeLifecycle("policy.evaluate"):
    let decision = eff.policy(action)
    if decision.allowed:
      return
    fail("AGENT_POLICY_DENIED", "governance", "policy.authorize")

proc emitEvent(events: Sink, kind, sessionId, runId: string, data: JsonNode) =
  if events.isNil:
    return
  boundary("sink.emit"):
    events.emit(newEvent(kind, sessionId, runId, data))

proc emitStream(eff: Effective, runId, sessionId, kind: string, step: int,
                data: JsonNode) =
  if eff.onStream.isNil:
    return
  eff.onStream(newStreamPart(runId, sessionId, kind, step, data))

proc streamValuesData(prompt: string, count: int): JsonNode =
  result = newJObject()
  result["prompt"] = %prompt
  result["messages"] = %count

proc streamUpdatesData(count: int, tool: string): JsonNode =
  result = newJObject()
  result["messages"] = %count
  result["tool"] = %tool

proc streamTaskStartData(name: string, arguments: JsonNode): JsonNode =
  result = newJObject()
  result["status"] = %"start"
  result["name"] = %name
  result["arguments"] = if arguments.isNil: newJObject() else: copyJsonNode(arguments)

proc streamTaskEndData(name: string, value: JsonNode, error: string): JsonNode =
  result = newJObject()
  result["status"] = %"end"
  result["name"] = %name
  result["result"] = if value.isNil: newJNull() else: value
  if error.len > 0:
    result["error"] = %error

proc reportFailure(eff: Effective, sessionId, runId: string,
                   error: CandidateError) =
  try:
    emitEvent(eff.events, "run.failed", sessionId, runId, projection(error))
  except CatchableError as reportError:
    attachSecondary(error, asCandidate(reportError, "sink.emit"))

proc emitCancellationProjection(eff: Effective, sessionId, runId: string) =
  var data = newJObject()
  data["status"] = %"cancelled"
  data["reason"] = %"AGENT_CANCELLED"
  try:
    emitStream(eff, runId, sessionId, "values", 0, data)
  except CatchableError:
    discard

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

proc snapshot(agent: CandidateAgent): Effective =
  if agent.isNil:
    fail("AGENT_INVALID_OPTIONS", "configuration", "run.validate")
  let candidate = agent.options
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
    if agent.assembledTools.isSome:
      for name in agent.assembledTools.get():
        scope.add(name)
    else:
      for tool in source.tools:
        scope.add(tool.name)
  else:
    fail("AGENT_TOOL_SCOPE_REQUIRED", "configuration", "run.validate")
  for name in scope:
    if name.len == 0:
      fail("AGENT_INVALID_OPTIONS", "configuration", "run.validate")
  result.model = source.model
  result.lifecycleObserver = source.lifecycleObserver
  result.tools = @[]
  if agent.assembledToolBindings.isSome:
    for tool in agent.assembledToolBindings.get():
      result.tools.add(tool)
  else:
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
  result.modelMiddleware = @[]
  for middleware in candidate.modelMiddleware:
    result.modelMiddleware.add(middleware)
  result.onToolResult = candidate.onToolResult
  result.maxParallelTools = candidate.maxParallelTools
  result.cancellation = candidate.cancellation
  result.afterRun = @[]
  for handler in candidate.afterRun:
    result.afterRun.add(handler)
  result.deadlineMs = candidate.deadlineMs
  result.outcomeLedger = candidate.outcomeLedger
  if source.onDelta != nil:
    let handler = source.onDelta
    result.onDelta = proc(delta: string) =
      boundary("stream.deliver"):
        handler(delta)
  if source.onStream != nil:
    let handler = source.onStream
    result.onStream = proc(part: StreamPart) =
      boundary("stream.deliver"):
        handler(part)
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

proc checkDeadline() =
  if deadlineExpired():
    fail("AGENT_DEADLINE_EXCEEDED", "lifecycle", "run.execute")

proc checkCancelled(eff: Effective) =
  checkDeadline()
  if eff.cancellation.isNil:
    return
  var cancelled = false
  try:
    cancelled = eff.cancellation()
  except CatchableError as error:
    raise asCandidate(error, "run.execute")
  if cancelled:
    fail("AGENT_CANCELLED", "lifecycle", "run.execute")

proc recordOutcome(eff: Effective, runId, sessionId, state,
                   reason: string; primary: CandidateError = nil) =
  if eff.outcomeLedger.isNil:
    return
  let record = OutcomeRecord(
    runId: runId,
    sessionId: sessionId,
    state: state,
    reason: reason,
    effectCertainty: "unknown",
    retryAuthorized: false
  )
  validateOutcomeRecord(record)
  try:
    eff.outcomeLedger(record)
  except CatchableError as ledgerError:
    if primary != nil:
      attachSecondary(primary, asCandidate(ledgerError, "run.execute"))
    else:
      raise

proc runAfterRun(eff: Effective, runResult: Option[RunResult],
                 error: CandidateError) =
  for handler in eff.afterRun:
    try:
      boundary("middleware.invoke"):
        handler(runResult, error)
    except CatchableError as handlerError:
      if not error.isNil:
        attachSecondary(error, asCandidate(handlerError, "middleware.invoke"))

proc baseHandler(eff: Effective, limits: CallLimit): ModelHandler =
  return proc(request: Request): Response =
    if eff.onDelta.isNil:
      return boundary("model.generate"):
        limits.modelCall()
        let value = eff.model.generate(request)
        validateResponse(value, "model.generate")
        value
    if eff.model.stream.isNil:
      fail("MODEL_OPERATION_UNSUPPORTED", "model", "model.stream")
    return boundary("model.stream"):
      limits.modelCall()
      let value = eff.model.generateStream(request, eff.onDelta)
      validateResponse(value, "model.stream")
      value

proc generateResponse(eff: Effective, messages: seq[Message],
                      specs: seq[ToolSpec], limits: CallLimit): Response =
  let request = newRequest(messages, specs)
  var handler = baseHandler(eff, limits)
  if eff.modelMiddleware.len > 0:
    for index in countdown(eff.modelMiddleware.len - 1, 0):
      let next = handler
      let factory = eff.modelMiddleware[index]
      handler = boundary("middleware.invoke"):
        factory(next)
    return boundary("middleware.invoke"):
      handler(request)
  return handler(request)

proc prepareTool(eff: Effective, call: ToolCall, runId, sessionId: string,
                 step: int, limits: CallLimit): PreparedTool =
  let originalName = call.name
  let originalArguments = copyJsonNode(call.arguments)
  if originalName notin eff.scope:
    fail("AGENT_TOOL_NOT_ALLOWED", "governance", "tool.authorize")
  boundary("policy.authorize"):
    authorizeEffective(eff, newAction("tool.invoke", sessionId, originalName,
                                      copyJsonNode(originalArguments)))
  var active = call
  active.arguments = copyJsonNode(call.arguments)
  for handler in eff.middleware:
    boundary("middleware.invoke"):
      handler(runId, sessionId, active)
  if active.name notin eff.scope:
    fail("AGENT_TOOL_NOT_ALLOWED", "governance", "tool.authorize")
  let decision = applyInterruptEffective(eff, active, runId, sessionId)
  if decision.skip:
    return PreparedTool(toolIndex: -1, call: active, skip: true,
                        response: decision.response)
  if active.name notin eff.scope:
    fail("AGENT_TOOL_NOT_ALLOWED", "governance", "tool.authorize")
  if active.name != originalName or
      not jsonEquals(active.arguments, originalArguments):
    boundary("policy.authorize"):
      authorizeEffective(eff, newAction("tool.invoke", sessionId, active.name,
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
  emitEvent(eff.events, "tool.call", sessionId, runId, data)
  emitStream(eff, runId, sessionId, "tasks", step,
    streamTaskStartData(active.name, active.arguments))
  return PreparedTool(toolIndex: index, call: active, skip: false)

proc executeTask(eff: Effective, item: PreparedTool): ToolOutcome =
  activateLifecycleSpan(item.lifecycleAction)
  var lifecycleCode = "OK"
  defer: finishLifecycleSpan(item.lifecycleAction, lifecycleCode)
  result.call = item.call
  result.index = item.toolIndex
  if item.skip:
    result.value = %item.response
    try:
      result.message = boundary("tool.result"):
        newMessageTool(encodeJson(result.value), item.call.id)
    except CatchableError as error:
      result.error = asCandidate(error, "tool.result")
    return result
  try:
    checkDeadline()
    let value = boundary("tool.invoke"):
      eff.tools[item.toolIndex].call(item.call.arguments)
    checkDeadline()
    result.value = if eff.pii: redactValue(value) else: value
    result.message = boundary("tool.result"):
      newMessageTool(encodeJson(result.value), item.call.id)
  except CatchableError as error:
    lifecycleCode = coreErrors.errorCode(error)
    if deadlineExpired():
      fail("AGENT_DEADLINE_EXCEEDED", "lifecycle", "run.execute")
    result.error = asCandidate(error, "tool.invoke")
    result.message = Message()

proc observeOutcome(eff: Effective, outcome: ToolOutcome): CandidateError =
  if eff.onToolResult.isNil:
    return nil
  try:
    eff.onToolResult(outcome.call, outcome.value, outcome.error)
    return nil
  except CatchableError as error:
    return asCandidate(error, "hook.invoke")

proc executeToolCalls(eff: Effective, calls: seq[ToolCall], runId,
                      sessionId: string, step, baseMessageCount: int,
                      limits: CallLimit): tuple[
                        effective: seq[ToolCall], messages: seq[Message]] =
  let parallel = if eff.maxParallelTools > 0: eff.maxParallelTools else: 1
  var position = 0
  while position < calls.len:
    checkCancelled(eff)
    let ending = min(position + parallel, calls.len)
    var prepared: seq[PreparedTool] = @[]
    for index in position ..< ending:
      let action = startLifecycleSpan("tool.invoke")
      try:
        var item = prepareTool(eff, calls[index], runId, sessionId, step, limits)
        item.lifecycleAction = action
        prepared.add(item)
        suspendLifecycleSpan(action)
      except CatchableError as error:
        finishLifecycleSpan(action, coreErrors.errorCode(error))
        raise
    var outcomes: seq[ToolOutcome] = @[]
    for item in prepared:
      outcomes.add(executeTask(eff, item))
    var streamError: CandidateError = nil
    var observationError: CandidateError = nil
    for outcome in outcomes:
      let endData = if outcome.error.isNil:
        streamTaskEndData(outcome.call.name, outcome.value, "")
      else:
        streamTaskEndData(outcome.call.name, newJNull(), outcome.error.code)
      try:
        emitStream(eff, runId, sessionId, "tasks", step, endData)
      except CatchableError as error:
        if streamError.isNil:
          streamError = asCandidate(error, "stream.deliver")
      let failure = observeOutcome(eff, outcome)
      if failure != nil and observationError.isNil:
        observationError = failure
    var firstError: CandidateError = nil
    for outcome in outcomes:
      if outcome.error != nil:
        firstError = outcome.error
        break
    if firstError.isNil:
      firstError = observationError
    if firstError.isNil:
      firstError = streamError
    if firstError != nil:
      raise firstError
    for outcome in outcomes:
      result.effective.add(outcome.call)
      result.messages.add(outcome.message)
      emitStream(eff, runId, sessionId, "updates", step,
        streamUpdatesData(baseMessageCount + result.messages.len,
          outcome.call.name))
    position = ending

proc finishSuccess(eff: Effective, control: RunControl, sessionId, runId: string,
                   runResult: RunResult): RunResult =
  try:
    for handler in eff.afterRun:
      boundary("middleware.invoke"):
        handler(some(runResult), nil)
  except CatchableError as error:
    control.afterRunDone = true
    raise asCandidate(error, "middleware.invoke")
  control.afterRunDone = true
  checkCancelled(eff)
  emitStream(eff, runId, sessionId, "checkpoint", runResult.steps,
    runResultWire(runResult))
  try:
    emitEvent(eff.events, "run.completed", sessionId, runId, newJNull())
  except CatchableError:
    control.suppressReport = true
    raise
  return runResult

proc execute(eff: Effective, session: Session, prompt: string): RunResult =
  var messages: seq[Message] = @[]
  messages.add(session.messages)
  if eff.systemPrompt.len > 0:
    messages.insert(newMessage(ROLE_SYSTEM, eff.systemPrompt), 0)
  messages.add(newMessage(ROLE_USER, prompt))
  let now = getTime()
  inc runSequence
  let runId = lifecycleId()
  let lifecycleScope = enterLifecycle(eff.lifecycleObserver, runId)
  var runCode = "OK"
  defer: leaveLifecycle(lifecycleScope, runCode)
  discard startLifecycleSpan("agent.run")
  let previousCorrelation = correlationState.enterCorrelation(runId, session.id)
  defer: correlationState.leaveCorrelation(previousCorrelation)
  let control = RunControl()
  if eff.deadlineMs.isSome and eff.deadlineMs.get() <= 0:
    fail("AGENT_DEADLINE_EXCEEDED", "lifecycle", "run.execute")
  var deadlineScope = DeadlineScope()
  if eff.deadlineMs.isSome:
    deadlineScope = enterDeadline(eff.deadlineMs.get())
  defer:
    deadlineScope.close()
  var outcomeRecorded = false
  try:
    emitStream(eff, runId, session.id, "values", 0,
      streamValuesData(prompt, messages.len))
    emitEvent(eff.events, "run.started", session.id, runId, newJNull())
    let maxSteps = if eff.maxSteps > 0: eff.maxSteps else: 8
    var total = newUsage()
    let limits = callLimit(eff.modelCallLimit, eff.toolCallLimit)
    var step = 1
    while step <= maxSteps:
      checkCancelled(eff)
      let specs = advertiseSpecs(eff)
      let modelMessages = piiMessages(eff, messages)
      var response: Response
      observeLifecycle("model.generate"):
        boundary("policy.authorize"):
          authorizeEffective(eff, newAction("model.generate", session.id))
        checkDeadline()
        try:
          response = generateResponse(eff, modelMessages, specs, limits)
        except CatchableError as error:
          if deadlineExpired():
            fail("AGENT_DEADLINE_EXCEEDED", "lifecycle", "run.execute")
          raise error
        checkDeadline()
      emitStream(eff, runId, session.id, "messages", step,
        messageWire(response.message))
      total = addUsage(total, response.usage)
      if eff.maxTokens > 0 and total.inputTokens + total.outputTokens > eff.maxTokens:
        fail("AGENT_MAX_TOKENS", "resource", "run.execute")
      checkCancelled(eff)
      if response.message.toolCalls.len == 0:
        var output = response.message.content
        if eff.structuredOutput.isSome:
          let checked = boundary("model.generate"):
            eff.structuredOutput.get().apply(output)
          if checked.code.len > 0:
            fail("AGENT_STRUCTURED_OUTPUT", "model", "model.generate")
          output = checked.output
        let result = newRunResult(runId, output, step, total)
        let finished = finishSuccess(eff, control, session.id, runId, result)
        control.suppressReport = true
        outcomeRecorded = true
        recordOutcome(eff, runId, session.id, "succeeded", "OK")
        return finished
      let calls = executeToolCalls(eff, response.message.toolCalls, runId,
                                   session.id, step, messages.len + 1, limits)
      var assistant = response.message
      assistant.toolCalls = calls.effective
      messages.add(assistant)
      messages.add(calls.messages)
      checkCancelled(eff)
      inc step
    fail("AGENT_MAX_STEPS", "resource", "run.execute")
  except CatchableError as error:
    runCode = coreErrors.errorCode(error)
    var primary = asCandidate(error, "run.execute")
    if deadlineExpired() and primary.code in ["AGENT_CANCELLED", "AGENT_ABORTED"]:
      primary = newCandidateError("AGENT_DEADLINE_EXCEEDED", "lifecycle",
                                  "run.execute")
    if not control.afterRunDone:
      control.afterRunDone = true
      runAfterRun(eff, none(RunResult), primary)
    if not control.suppressReport:
      if primary.code == "AGENT_CANCELLED":
        emitCancellationProjection(eff, session.id, runId)
      reportFailure(eff, session.id, runId, primary)
    if not outcomeRecorded:
      outcomeRecorded = true
      var state = "failed"
      var reason = primary.code
      if primary.code in ["AGENT_CANCELLED", "AGENT_ABORTED"]:
        state = "cancelled"
        reason = "AGENT_CANCELLED"
      elif primary.code == "AGENT_DEADLINE_EXCEEDED":
        reason = "AGENT_DEADLINE_EXCEEDED"
      elif reason.len == 0:
        reason = "EXECUTION_INTERNAL"
      recordOutcome(eff, runId, session.id, state, reason, primary)
    raise primary

proc runCandidate*(agent: CandidateAgent, session: Session, prompt: string): RunResult =
  let eff = boundary("run.execute"):
    boundary("run.validate"):
      snapshot(agent)
  return execute(eff, session, prompt)

proc runCandidate*(candidate: CandidateOptions, session: Session,
                   prompt: string): RunResult =
  return runCandidate(newCandidateAgent(candidate), session, prompt)
