import std/[json, locks, monotimes, os, strutils, tables, times, typedthreads]

import ../agent
import ../errors
import ../hitl
import ../jsonutil
import ../models
import ./delegation
import ./delegation_types
import ./json_strict

proc wrapTool04(m: DelegationManager04, node: DelegationNode04, inner: Tool,
                sessionId: string): Tool =
  let toolName = inner.name
  return newTool(inner.name, inner.description,
    proc(arguments: JsonNode): JsonNode =
      if nodeCancelled04(m, node):
        raisePraxo("AGENT_CANCELLED", "governed delegation cancelled")
      let snapshot = deepCopy04(arguments)
      let action = newAction("tool.invoke", sessionId, toolName, deepCopy04(snapshot))
      let outcome = m.call(node, "toolCalls", toolName, action)
      if outcome != "dispatched":
        rejectOutcome04(outcome, "toolCalls")
      result = inner.call(snapshot)
      if nodeCancelled04(m, node):
        raisePraxo("AGENT_CANCELLED", "governed delegation cancelled"),
    deepCopy04(inner.parameters), inner.risk)

proc wrapModel04(m: DelegationManager04, node: DelegationNode04,
                 inner: Model): Model =
  return callbackModel(proc(request: Request): Response =
    if nodeCancelled04(m, node):
      raisePraxo("AGENT_CANCELLED", "governed delegation cancelled")
    let outcome = m.call(node, "modelCalls")
    if outcome != "dispatched":
      rejectOutcome04(outcome, "modelCalls")
    result = inner.generate(request)
    if nodeCancelled04(m, node):
      raisePraxo("AGENT_CANCELLED", "governed delegation cancelled")
  )

proc runDelegatedAgent04*(m: DelegationManager04, node: DelegationNode04,
                          model: Model, session: Session, prompt: string,
                          onInterruptDecision: InterruptHandler = nil,
                          interruptOn: seq[string] = @[]): RunResult =
  if node.isNil or node.ownerId != m.ownerId or node.index < 0 or
      node.index >= m.nodeDatas.len:
    rejectOutcome04("parent-denied", "childRuns")
  let nodeTools = m.nodeDatas[node.index].tools
  var wrappedTools: seq[Tool] = @[]
  for name in nodeTools:
    let key = $name
    if m.registryTools.hasKey(key):
      wrappedTools.add(wrapTool04(m, node, m.registryTools[key], session.id))
  var options = newAgentOptions(wrapModel04(m, node, model))
  options.tools = wrappedTools
  options.allowedTools = nodeTools
  options.requirePolicy = true
  options.maxSteps = 8
  options.onInterruptDecision = onInterruptDecision
  options.interruptOn = interruptOn
  let capturedNode = node
  options.policy = proc(action: Action): Decision =
    let unit = if action.kind == "tool.invoke": "toolCalls" else: "modelCalls"
    let outcome = m.authorize04(capturedNode, unit, action.toolName, action.arguments)
    if outcome == "allowed":
      return Decision(allowed: true, reason: "")
    if outcome == "cancelled":
      raisePraxo("AGENT_CANCELLED", "governed delegation cancelled")
    rejectOutcome04(outcome, unit)
  result = runAgent(options, session, prompt)

proc workerLoop04(arg: pointer) {.thread.} =
  let m = cast[DelegationManager04](arg)
  while true:
    var taskIndex = -1
    var params: TaskParams04
    var node: DelegationNode04
    locks.acquire(m.lock)
    while true:
      if m.closed:
        locks.release(m.lock)
        return
      if not m.paused:
        for i in 0 ..< m.tasks.len:
          if m.tasks[i].state == TaskQueued04:
            taskIndex = i
            break
        if taskIndex >= 0:
          m.tasks[taskIndex].state = TaskRunning04
          inc m.activeRunning
          params = m.tasks[taskIndex].params
          let nodeIndex = m.tasks[taskIndex].nodeIndex
          node =
            if nodeIndex >= 0 and nodeIndex < m.nodeHandles.len: m.nodeHandles[nodeIndex]
            else: nil
          break
      locks.wait(m.workCond, m.lock)
    locks.release(m.lock)

    var output = ""
    var errCode = ""
    var errMsg = ""
    try:
      if node.isNil:
        rejectOutcome04("parent-denied", "childRuns")
      var res: RunResult
      {.cast(gcsafe).}:
        res = runDelegatedAgent04(m, node, params.model, params.session,
          params.prompt, params.onInterruptDecision, params.interruptOn)
      output = res.output
    except CatchableError as error:
      errCode = errorCode(error)
      let sep = error.msg.find('|')
      errMsg = if sep >= 0: error.msg[sep + 1 .. ^1] else: error.msg
    let cancelled = (not node.isNil and nodeCancelled04(m, node)) or
      errCode == "AGENT_CANCELLED"

    locks.acquire(m.lock)
    if not m.tasks[taskIndex].done:
      if cancelled:
        m.tasks[taskIndex].output = ""
        m.tasks[taskIndex].errorCode = ""
        m.tasks[taskIndex].errorMsg = ""
        m.tasks[taskIndex].state = TaskCancelled04
      else:
        m.tasks[taskIndex].output = output
        m.tasks[taskIndex].errorCode = errCode
        m.tasks[taskIndex].errorMsg = errMsg
        if errCode.len > 0:
          m.tasks[taskIndex].state = TaskFailed04
        else:
          m.tasks[taskIndex].state = TaskCompleted04
      m.tasks[taskIndex].done = true
    m.tasks[taskIndex].params = nil
    if m.activeRunning > 0:
      dec m.activeRunning
    locks.release(m.lock)

proc launchAgent04*(m: DelegationManager04, parent: DelegationNode04,
                    tools: seq[string], model: Model, session: Session,
                    prompt: string, policy: Policy = nil,
                    request: JsonNode = nil,
                    onInterruptDecision: InterruptHandler = nil,
                    interruptOn: seq[string] = @[]): DelegationTask04 =
  locks.acquire(m.lock)
  if m.closed:
    locks.release(m.lock)
    rejectOutcome04("closed", "childRuns")
  var queuedCount = 0
  for item in m.tasks:
    if item.state == TaskQueued04:
      inc queuedCount
  if queuedCount + m.activeRunning >= m.queueCapacity + m.workers:
    locks.release(m.lock)
    rejectOutcome04("queue-denied", "childRuns")
  locks.release(m.lock)
  let admission = m.admit(parent, tools, identity = "", deniedTools = @[],
    policy = policy, request = request)
  if admission.outcome != "admitted":
    rejectOutcome04(admission.outcome, "childRuns")
  let nodeIndex = admission.node.index
  locks.acquire(m.lock)
  if m.closed:
    locks.release(m.lock)
    rejectOutcome04("closed", "childRuns")
  m.tasks.add(TaskData04(
    nodeIndex: nodeIndex,
    params: TaskParams04(model: model, session: session, prompt: prompt,
      policy: policy, onInterruptDecision: onInterruptDecision,
      interruptOn: interruptOn),
    state: TaskQueued04,
    done: false))
  let taskIndex = m.tasks.len - 1
  result = DelegationTask04(ownerId: m.ownerId, index: taskIndex)
  if not m.startedWorkers:
    m.startedWorkers = true
    m.workerCount = m.workers
    for i in 0 ..< m.workers:
      createThread(m.threads[i], workerLoop04, cast[pointer](m))
  locks.broadcast(m.workCond)
  locks.release(m.lock)

proc taskNode04*(m: DelegationManager04, task: DelegationTask04): DelegationNode04 =
  if task.isNil or task.ownerId != m.ownerId or task.index < 0 or
      task.index >= m.tasks.len:
    return nil
  let nodeIndex = m.tasks[task.index].nodeIndex
  if nodeIndex < 0 or nodeIndex >= m.nodeHandles.len:
    return nil
  return m.nodeHandles[nodeIndex]

proc waitTask04*(m: DelegationManager04, task: DelegationTask04,
                 timeoutMs: int = 10000): tuple[state, output, errorCode,
                                                errorMsg: string] =
  let deadline = getMonoTime() + initDuration(milliseconds = timeoutMs)
  while true:
    locks.acquire(m.lock)
    if task.isNil or task.ownerId != m.ownerId or task.index < 0 or
        task.index >= m.tasks.len:
      locks.release(m.lock)
      raise newException(ValueError, "invalid delegation task")
    if m.tasks[task.index].done:
      result = (m.tasks[task.index].state, m.tasks[task.index].output,
                m.tasks[task.index].errorCode, m.tasks[task.index].errorMsg)
      locks.release(m.lock)
      return result
    locks.release(m.lock)
    if getMonoTime() >= deadline:
      raise newException(ValueError, "delegation task wait timed out")
    sleep(1)

proc taskState04*(m: DelegationManager04, task: DelegationTask04): string =
  locks.acquire(m.lock)
  if task.isNil or task.ownerId != m.ownerId or task.index < 0 or
      task.index >= m.tasks.len:
    result = ""
  else:
    result = m.tasks[task.index].state
  locks.release(m.lock)

proc pauseDelegation04*(m: DelegationManager04) =
  locks.acquire(m.lock)
  m.paused = true
  locks.release(m.lock)

proc resumeDelegation04*(m: DelegationManager04) =
  locks.acquire(m.lock)
  m.paused = false
  locks.broadcast(m.workCond)
  locks.release(m.lock)

proc closeDelegation04*(m: DelegationManager04) =
  if m.isNil:
    return
  locks.acquire(m.lock)
  m.closed = true
  m.paused = false
  for i in 0 ..< m.tasks.len:
    if m.tasks[i].state == TaskQueued04:
      m.tasks[i].state = TaskCancelled04
      m.tasks[i].done = true
      m.tasks[i].output = ""
      m.tasks[i].errorCode = ""
      m.tasks[i].errorMsg = ""
    m.tasks[i].params = nil
  let shouldJoin = m.startedWorkers and not m.workersJoined
  if shouldJoin:
    m.workersJoined = true
  locks.broadcast(m.workCond)
  locks.release(m.lock)
  if shouldJoin:
    for i in 0 ..< m.workerCount:
      joinThread(m.threads[i])
