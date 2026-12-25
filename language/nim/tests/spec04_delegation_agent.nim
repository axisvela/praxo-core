import std/[json, strutils, tables]

import praxo/agent
import praxo/errors
import praxo/hitl
import praxo/jsonutil
import praxo/models
import praxo/contract04/delegation
import praxo/contract04/delegation_types
import praxo/contract04/delegation_agent
import praxo/contract04/json_strict
import ./spec04_support

proc manager04(registry: seq[Tool], children: int = 2, models: int = 4,
               tools: int = 2, policies: seq[Policy] = @[],
               denied: seq[string] = @[], policyError: bool = false,
               workers: int = 1): DelegationManager04 =
  return newDelegation04(%2, limitsJson04(children, models, tools),
    @["read", "write"], @["read"], @["read", "write"], registry = registry,
    policies = policies, deniedTools = denied, policyError = policyError,
    workers = workers, queueCapacity = 64)

proc checkConsumed04(m: DelegationManager04, childRuns, modelCalls, toolCalls: int,
                     label: string) =
  let consumed = consumed04(m)
  check04(consumed["childRuns"] == childRuns and
    consumed["modelCalls"] == modelCalls and consumed["toolCalls"] == toolCalls,
    label & ": " & $consumed)

proc delegationAgentSuite04*() =
  var tests = 0
  let effects = newCounter04()
  let readTool = newTool("read", "read", proc(arguments: JsonNode): JsonNode =
    discard effects.inc()
    return %"read")
  let writeTool = newTool("write", "write", proc(arguments: JsonNode): JsonNode =
    discard effects.inc()
    return %"write")
  let registry = @[readTool, writeTool]

  # 1. Real Agent child + descendant share root budget.
  let good = manager04(registry)
  let childOne = oneTool04("read")
  let childTask = launchAgent04(good, rootNode04(good), @["read"], childOne.model,
    Session(id: "child"), "go")
  let firstResult = waitTask04(good, childTask)
  check04(firstResult.state == "completed" and effects.value == 1,
    "real Agent child succeeds: " & firstResult.state & "/" & firstResult.errorCode)
  checkConsumed04(good, 1, 2, 1, "actual model/tool budget")
  let childNode = taskNode04(good, childTask)
  check04(not childNode.isNil, "task exposes parent node")
  let descendantTask = launchAgent04(good, childNode, @["read"],
    oneTool04("read").model, Session(id: "descendant"), "go")
  let descendantResult = waitTask04(good, descendantTask)
  check04(descendantResult.state == "completed" and effects.value == 2,
    "real descendant shares budget: " & descendantResult.state)
  checkConsumed04(good, 2, 4, 2, "root ledger shared")
  let untouched = oneTool04("read")
  var deniedLaunch = false
  try:
    discard launchAgent04(good, rootNode04(good), @["read"], untouched.model,
      Session(id: "overflow"), "go")
  except CatchableError as error:
    deniedLaunch = errorCode(error) == "AGENT_INVALID_OPTIONS"
  check04(deniedLaunch and untouched.state.calls == 0 and effects.value == 2,
    "exhausted admission has no effects")
  closeDelegation04(good)
  inc tests

  # 2. Shared actual model limit blocks sibling before model call.
  let budgets = manager04(registry, 2, 2, 1)
  let firstA = launchAgent04(budgets, rootNode04(budgets), @["read"],
    oneTool04("read").model, Session(id: "a"), "go")
  check04(waitTask04(budgets, firstA).state == "completed", "first sibling completes")
  let secondModel = oneTool04("read")
  let secondB = launchAgent04(budgets, rootNode04(budgets), @["read"],
    secondModel.model, Session(id: "b"), "go")
  let blocked = waitTask04(budgets, secondB)
  check04(blocked.state == "failed" and blocked.errorCode == "AGENT_MODEL_CALL_LIMIT" and
    secondModel.state.calls == 0, "shared actual model limit: " & $blocked)
  closeDelegation04(budgets)
  inc tests

  # 3. Shared tool limit blocks before invocation.
  let toolBudget = manager04(registry, 2, 4, 1)
  let firstTool = launchAgent04(toolBudget, rootNode04(toolBudget), @["read"],
    oneTool04("read").model, Session(id: "t1"), "go")
  discard waitTask04(toolBudget, firstTool)
  let beforeEffects = effects.value
  let secondTool = launchAgent04(toolBudget, rootNode04(toolBudget), @["read"],
    oneTool04("read").model, Session(id: "t2"), "go")
  let toolBlocked = waitTask04(toolBudget, secondTool)
  check04(toolBlocked.state == "failed" and toolBlocked.errorCode == "AGENT_TOOL_CALL_LIMIT" and
    effects.value == beforeEffects, "tool limit before actual invocation: " & $toolBlocked)
  closeDelegation04(toolBudget)
  inc tests

  # 4. Inherited parent policy cannot be replaced or bypassed.
  for errorBackend in [false, true]:
    let backendError = errorBackend
    let inherited: Policy = proc(action: Action): Decision =
      if action.kind == "tool.invoke":
        if backendError:
          raise newException(ValueError, "backend failed")
        return Decision(allowed: false, reason: "parent denied")
      return Decision(allowed: true, reason: "")
    let denied = manager04(registry, policies = @[inherited])
    let currentEffects = effects.value
    let child = launchAgent04(denied, rootNode04(denied), @["read"],
      oneTool04("read").model, Session(id: "deny"), "go", policy = allowPolicy04())
    let result = waitTask04(denied, child)
    let expectedCode = if errorBackend: "POLICY_ERROR" else: "AGENT_POLICY_DENIED"
    check04(result.state == "failed" and result.errorCode == expectedCode and
      effects.value == currentEffects,
      "inherited policy cannot be replaced: expected " & expectedCode &
      " got " & $result)
    closeDelegation04(denied)
    inc tests

  # 5. Child policy narrows; empty scope valid; widening denied.
  let narrowed = manager04(registry)
  let narrow = launchAgent04(narrowed, rootNode04(narrowed), @["read"],
    oneTool04("read").model, Session(id: "narrow"), "go",
    policy = denyToolsPolicy04())
  check04(waitTask04(narrowed, narrow).state == "failed", "child policy narrows")
  let emptyTask = launchAgent04(narrowed, rootNode04(narrowed), @[],
    staticModel("empty"), Session(id: "empty"), "go")
  let emptyResult = waitTask04(narrowed, emptyTask)
  check04(emptyResult.state == "completed" and emptyResult.output == "empty",
    "empty tool scope is valid: " & $emptyResult)
  check04(narrowed.admit(rootNode04(narrowed), @["write"]).outcome == "scope-denied",
    "widening rejected before budget")
  closeDelegation04(narrowed)
  inc tests

  # 6. Frozen tool identity across later registry changes.
  let frozen = manager04(registry)
  let replacement = newCounter04()
  let replacementTool = newTool("read", "replaced", proc(arguments: JsonNode): JsonNode =
    discard replacement.inc()
    return %"replaced")
  discard replacementTool
  let newToolEntry = newTool("new", "new", proc(arguments: JsonNode): JsonNode =
    discard replacement.inc()
    return %"new")
  discard newToolEntry
  let frozenTask = launchAgent04(frozen, rootNode04(frozen), @["read"],
    oneTool04("read").model, Session(id: "frozen"), "go")
  check04(waitTask04(frozen, frozenTask).state == "completed" and replacement.value == 0,
    "tool identity frozen")
  check04(frozen.admit(rootNode04(frozen), @["new"]).outcome == "scope-denied",
    "registry cannot widen")
  closeDelegation04(frozen)
  inc tests

  # 7. Failed dispatch never refunds sibling budget.
  let failed = manager04(registry, 2, 1, 0)
  let entered = newCounter04()
  let badModel = callbackModel(proc(request: Request): Response =
    discard entered.inc()
    raise newException(ValueError, "model failed"))
  let bad = launchAgent04(failed, rootNode04(failed), @[], badModel,
    Session(id: "bad"), "go")
  check04(waitTask04(failed, bad).state == "failed", "child failure observed")
  let siblingModel = callbackModel(proc(request: Request): Response =
    discard entered.inc()
    return newResponse(newMessageAssistant("no")))
  let sibling = launchAgent04(failed, rootNode04(failed), @[], siblingModel,
    Session(id: "sibling"), "go")
  let siblingResult = waitTask04(failed, sibling)
  check04(siblingResult.state == "failed" and entered.value == 1 and
    consumed04(failed)["modelCalls"] == 1,
    "failed dispatch never refunds sibling budget: " & $siblingResult)
  closeDelegation04(failed)
  inc tests

  # 8. Final child HITL edit reauthorized.
  let textPolicy: Policy = proc(action: Action): Decision =
    let allowed = action.kind != "tool.invoke" or
      (not action.arguments.isNil and action.arguments.kind == JObject and
       getString(action.arguments, "text") == "hello")
    return Decision(allowed: allowed, reason: if allowed: "" else: "denied")
  let edited = manager04(registry, policies = @[textPolicy])
  let editTask = launchAgent04(edited, rootNode04(edited), @["read"],
    oneTool04("read").model, Session(id: "edit"), "go", policy = nil,
    onInterruptDecision = proc(interrupt: Interrupt): InterruptDecision =
      newInterruptDecision(INTERRUPT_EDIT, parseJsonText("""{"text":"changed"}""")),
    interruptOn = @["read"])
  let editResult = waitTask04(edited, editTask)
  check04(editResult.state == "failed" and editResult.errorCode == "AGENT_POLICY_DENIED" and
    consumed04(edited)["toolCalls"] == 0,
    "final child HITL edit reauthorized: " & $editResult)
  closeDelegation04(edited)
  inc tests

  # 9. Queued cancellation has zero runner entries.
  let canceled = manager04(registry)
  pauseDelegation04(canceled)
  let queuedModel = oneTool04("read")
  let queuedTask = launchAgent04(canceled, rootNode04(canceled), @["read"],
    queuedModel.model, Session(id: "queued"), "go")
  discard canceled.cancel(rootNode04(canceled))
  resumeDelegation04(canceled)
  let queuedResult = waitTask04(canceled, queuedTask)
  check04(queuedResult.state == "cancelled" and queuedModel.state.calls == 0 and
    consumed04(canceled)["childRuns"] == 1,
    "queued cancel has zero runner entries: " & $queuedResult)
  closeDelegation04(canceled)
  inc tests

  # 10. Running cancellation keeps dispatch debit and single terminal result.
  let running = manager04(registry)
  let runningModel = callbackModel(proc(request: Request): Response =
    discard running.cancel(rootNode04(running))
    return newResponse(newMessageAssistant("remote completed")))
  let runningTask = launchAgent04(running, rootNode04(running), @[], runningModel,
    Session(id: "running"), "go")
  let runningResult = waitTask04(running, runningTask)
  check04(runningResult.state == "cancelled" and
    consumed04(running)["modelCalls"] == 1,
    "running cancellation keeps dispatch debit: " & $runningResult)
  check04(waitTask04(running, runningTask).state == "cancelled",
    "single terminal result")
  closeDelegation04(running)
  inc tests

  # 11. Concurrent admission exact capacity without oversubscription.
  let concurrent = manager04(registry, 4, 4, 0, workers = 4)
  let enteredConcurrent = newCounter04()
  var accepted: seq[DelegationTask04] = @[]
  var refused = 0
  for index in 0 ..< 24:
    try:
      let model = callbackModel(proc(request: Request): Response =
        discard enteredConcurrent.inc()
        return newResponse(newMessageAssistant("ok")))
      let task = launchAgent04(concurrent, rootNode04(concurrent), @[], model,
        Session(id: "parallel-" & $index), "go")
      accepted.add(task)
    except CatchableError as error:
      check04(errorCode(error) == "AGENT_INVALID_OPTIONS", "concurrent refusal code")
      inc refused
  for task in accepted:
    check04(waitTask04(concurrent, task).state == "completed",
      "concurrent task completed")
  check04(accepted.len == 4 and refused == 20 and enteredConcurrent.value == 4,
    "atomic concurrent admission exact capacity: accepted=" & $accepted.len &
    " refused=" & $refused & " entered=" & $enteredConcurrent.value)
  checkConsumed04(concurrent, 4, 4, 0, "no concurrent oversubscription")
  closeDelegation04(concurrent)
  inc tests

  echo "SPEC04 real Agent tests=", tests,
    " concurrency=1 admitted=4 denied=20 passed"
