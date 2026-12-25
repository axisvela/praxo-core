import std/[json, locks, sets, tables]

import ../agent
import ../errors
import ../jsonutil
import ../models
import ./delegation_types
import ./json_strict

export delegation_types

const
  MaxPortableUnit04 = 2147483647
  BudgetUnits04 = ["childRuns", "modelCalls", "toolCalls"]

var ownerSeqLock: Lock
var ownerSeqCounter: uint64 = 1

initLock(ownerSeqLock)

proc nextOwnerId04(): uint64 =
  ownerSeqLock.acquire()
  result = ownerSeqCounter
  inc ownerSeqCounter
  ownerSeqLock.release()

proc parseUnit04(value: JsonNode): int =
  if value.isNil or value.kind != JInt:
    raisePraxo("AGENT_INVALID_OPTIONS", "explicit portable integer required")
  let v = value.getInt()
  if v < 0 or v > MaxPortableUnit04:
    raisePraxo("AGENT_INVALID_OPTIONS", "explicit portable integer required")
  return int(v)

proc parseLimitsMap04(limits: JsonNode): Table[string, int] =
  result = initTable[string, int]()
  if limits.isNil or limits.kind != JObject or limits.len != 3:
    raisePraxo("AGENT_INVALID_OPTIONS", "three explicit budgets required")
  for unit in BudgetUnits04:
    if not limits.hasKey(unit):
      raisePraxo("AGENT_INVALID_OPTIONS", "three explicit budgets required")
    result[unit] = parseUnit04(limits[unit])

proc dedup04(values: seq[string]): seq[string] =
  result = @[]
  var seen = initHashSet[string]()
  for value in values:
    if value notin seen:
      seen.incl(value)
      result.add(value)

proc intersection04(left, right: seq[string]): seq[string] =
  result = @[]
  for value in left:
    if value in right and value notin result:
      result.add(value)

proc union04(left, right: seq[string]): seq[string] =
  result = dedup04(left)
  for value in right:
    if value notin result:
      result.add(value)

proc validNodeIndex(m: DelegationManager04, node: DelegationNode04): bool =
  not node.isNil and node.ownerId == m.ownerId and node.index >= 0 and
    node.index < m.nodeDatas.len

proc ownerIdInitialized(m: DelegationManager04): bool

proc newDelegation04*(maxDepth: JsonNode, limits: JsonNode,
                      tools, delegable, ceiling: seq[string],
                      registry: seq[Tool] = @[],
                      policies: seq[Policy] = @[],
                      deniedTools: seq[string] = @[],
                      policyError: bool = false,
                      workers: int = 1,
                      queueCapacity: int = 64): DelegationManager04 =
  let parsedDepth = parseUnit04(maxDepth)
  let parsedLimits = parseLimitsMap04(limits)
  if workers < 1 or workers > 64 or queueCapacity < 1 or
      queueCapacity > MaxPortableUnit04:
    raisePraxo("AGENT_INVALID_OPTIONS", "invalid worker bound")
  result = DelegationManager04(maxDepth: parsedDepth, limits: parsedLimits,
    consumed: {"childRuns": 0, "modelCalls": 0, "toolCalls": 0}.toTable,
    registryTools: initTable[string, Tool](), usedReservations: initTable[string, bool](),
    identities: initTable[string, bool](), workers: workers, queueCapacity: queueCapacity)
  locks.initLock(result.lock)
  locks.initCond(result.workCond)

  let frozen = intersection04(dedup04(tools), dedup04(ceiling))
  for name in frozen:
    for candidate in registry:
      if candidate.name == name and candidate.name notin result.registryTools:
        let innerTool = candidate
        let frozenTool = newTool(innerTool.name, innerTool.description,
          proc(arguments: JsonNode): JsonNode {.closure.} =
            result = innerTool.call(arguments),
          deepCopy04(innerTool.parameters), innerTool.risk)
        result.registryTools[name] = frozenTool
        break

  let rootData = NodeData04(parentIndex: -1, depth: 0, tools: frozen,
    delegable: dedup04(delegable), denied: dedup04(deniedTools),
    policies: policies, policyError: policyError, cancelled: false)
  result.nodeDatas.add(rootData)
  let rootHandle = DelegationNode04(ownerId: result.ownerId, index: 0)
  result.nodeHandles.add(rootHandle)
  result.identities["root"] = true

  if not ownerIdInitialized(result):
    discard

proc ownerIdInitialized(m: DelegationManager04): bool =
  m.ownerId = nextOwnerId04()
  m.nodeHandles[0].ownerId = m.ownerId
  return true

proc rootNode04*(m: DelegationManager04): DelegationNode04 =
  m.nodeHandles[0]

proc limitsJson04*(childRuns, modelCalls, toolCalls: int): JsonNode =
  %*{"childRuns": childRuns, "modelCalls": modelCalls, "toolCalls": toolCalls}

proc consumed04*(m: DelegationManager04): Table[string, int] =
  locks.acquire(m.lock)
  result = m.consumed
  locks.release(m.lock)

proc consumedJson04*(m: DelegationManager04): JsonNode =
  locks.acquire(m.lock)
  result = %*{
    "childRuns": m.consumed["childRuns"],
    "modelCalls": m.consumed["modelCalls"],
    "toolCalls": m.consumed["toolCalls"],
  }
  locks.release(m.lock)

proc effects04*(m: DelegationManager04): int =
  locks.acquire(m.lock)
  result = m.effects
  locks.release(m.lock)

proc availableLocked(m: DelegationManager04, unit: string): bool =
  var held = 0
  for item in m.reservations:
    if item.active and item.unit == unit:
      inc held
  return m.consumed.getOrDefault(unit, 0) + held < m.limits.getOrDefault(unit, 0)

proc authorizeLocked(m: DelegationManager04, nodeIndex: int, unit, tool: string,
                     arguments: JsonNode): string =
  if nodeIndex < 0 or nodeIndex >= m.nodeDatas.len:
    return "parent-denied"
  let node = m.nodeDatas[nodeIndex]
  if node.cancelled:
    return "cancelled"
  if unit notin ["modelCalls", "toolCalls"]:
    return "unit-denied"
  if unit == "toolCalls" and tool notin node.tools:
    return "scope-denied"
  if node.policyError:
    return "policy-error"
  if unit == "toolCalls" and tool in node.denied:
    return "policy-denied"
  for i in 0 ..< m.nodeDatas[nodeIndex].policies.len:
    let policyAction = newAction(
      if unit == "modelCalls": "model.generate" else: "tool.invoke",
      "", tool, if arguments.isNil: newJObject() else: deepCopy04(arguments))
    var decision: Decision
    try:
      decision = m.nodeDatas[nodeIndex].policies[i](policyAction)
    except Exception:
      return "policy-error"
    if not decision.allowed:
      return "policy-denied"
  return "allowed"

proc authorize04*(m: DelegationManager04, parent: DelegationNode04, unit: string,
                  tool: string = "", arguments: JsonNode = nil): string =
  locks.acquire(m.lock)
  result =
    if not validNodeIndex(m, parent): "parent-denied"
    else: authorizeLocked(m, parent.index, unit, tool, arguments)
  locks.release(m.lock)

proc admit*(m: DelegationManager04, parent: DelegationNode04,
            tools: seq[string], identity: string = "",
            deniedTools: seq[string] = @[], policy: Policy = nil,
            request: JsonNode = nil): AdmissionResult04 =
  for key in ["depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "policy"]:
    if not request.isNil and request.kind == JObject and request.hasKey(key):
      return AdmissionResult04(outcome: "reset-denied")

  locks.acquire(m.lock)
  defer:
    locks.release(m.lock)
  if not validNodeIndex(m, parent):
    return AdmissionResult04(outcome: "parent-denied")
  let parentData = m.nodeDatas[parent.index]
  if parentData.cancelled:
    return AdmissionResult04(outcome: "cancelled")
  var id = identity
  if id.len == 0:
    inc m.sequence
    id = "child-" & $m.sequence
  if m.identities.hasKey(id):
    return AdmissionResult04(outcome: "identity-denied")
  if parentData.depth + 1 > m.maxDepth:
    return AdmissionResult04(outcome: "depth-denied")
  let names = dedup04(tools)
  let allowedScope = intersection04(parentData.tools, parentData.delegable)
  for name in names:
    if name notin allowedScope:
      return AdmissionResult04(outcome: "scope-denied")
  if not availableLocked(m, "childRuns"):
    return AdmissionResult04(outcome: "budget-denied")

  m.consumed["childRuns"] = m.consumed["childRuns"] + 1
  var policies = parentData.policies
  if policy != nil:
    policies.add(policy)
  let childData = NodeData04(
    parentIndex: parent.index,
    depth: parentData.depth + 1,
    tools: names,
    delegable: intersection04(names, parentData.delegable),
    denied: union04(parentData.denied, deniedTools),
    policies: policies,
    policyError: parentData.policyError,
    cancelled: false,
  )
  m.nodeDatas.add(childData)
  let handle = DelegationNode04(ownerId: m.ownerId, index: m.nodeDatas.len - 1)
  m.nodeHandles.add(handle)
  m.identities[id] = true
  result = AdmissionResult04(outcome: "admitted", node: handle)

proc reserveLocked(m: DelegationManager04, nodeIndex: int, unit, tool,
                   identity: string, arguments: JsonNode): ReservationResult04 =
  let authorized = authorizeLocked(m, nodeIndex, unit, tool, arguments)
  if authorized != "allowed":
    return ReservationResult04(outcome: authorized)
  if m.usedReservations.hasKey(identity):
    return ReservationResult04(outcome: "reservation-denied")
  if not availableLocked(m, unit):
    return ReservationResult04(outcome: "budget-denied")

  inc m.nextSerial
  let entry = ReservationEntry04(
    serial: m.nextSerial,
    nodeIndex: nodeIndex,
    unit: unit,
    tool: tool,
    arguments: deepCopy04(arguments),
    active: true,
  )
  m.reservations.add(entry)
  m.usedReservations[identity] = true
  let handle = DelegationReservation04(ownerId: m.ownerId, serial: m.nextSerial)
  result = ReservationResult04(outcome: "reserved", reservation: handle)

proc reserve*(m: DelegationManager04, parent: DelegationNode04, unit: string,
              identity: string, tool: string = "",
              action: Action = Action()): ReservationResult04 =
  locks.acquire(m.lock)
  defer:
    locks.release(m.lock)
  let nodeIndex = if validNodeIndex(m, parent): parent.index else: -1
  result = reserveLocked(m, nodeIndex, unit, tool, identity, action.arguments)

proc findActiveReservation(m: DelegationManager04, handle: DelegationReservation04): int =
  if handle.isNil or handle.ownerId != m.ownerId:
    return -1
  for index in 0 ..< m.reservations.len:
    if m.reservations[index].active and m.reservations[index].serial == handle.serial:
      return index
  return -1

proc dispatchLocked(m: DelegationManager04, handle: DelegationReservation04): string =
  let index = findActiveReservation(m, handle)
  if index < 0:
    return "reservation-denied"
  m.reservations[index].active = false
  let saved = m.reservations[index]
  let authorized = authorizeLocked(m, saved.nodeIndex, saved.unit, saved.tool,
    saved.arguments)
  if authorized != "allowed":
    return authorized
  m.consumed[saved.unit] = m.consumed[saved.unit] + 1
  if saved.unit == "toolCalls":
    inc m.effects
  return "dispatched"

proc dispatch*(m: DelegationManager04,
               reservation: DelegationReservation04): string =
  locks.acquire(m.lock)
  result = dispatchLocked(m, reservation)
  locks.release(m.lock)

proc release*(m: DelegationManager04,
              reservation: DelegationReservation04): string =
  locks.acquire(m.lock)
  defer:
    locks.release(m.lock)
  let index = findActiveReservation(m, reservation)
  if index < 0:
    return "reservation-denied"
  m.reservations[index].active = false
  return "released"

proc callLocked(m: DelegationManager04, nodeIndex: int, unit, tool: string,
                arguments: JsonNode): string =
  inc m.sequence
  let identity = "#call-" & $m.sequence
  let reserved = reserveLocked(m, nodeIndex, unit, tool, identity, arguments)
  if reserved.outcome != "reserved":
    return reserved.outcome
  return dispatchLocked(m, reserved.reservation)

proc call*(m: DelegationManager04, parent: DelegationNode04, unit: string,
           tool: string = "", action: Action = Action()): string =
  locks.acquire(m.lock)
  defer:
    locks.release(m.lock)
  let nodeIndex = if validNodeIndex(m, parent): parent.index else: -1
  result = callLocked(m, nodeIndex, unit, tool, action.arguments)

proc isNodeCancelled(m: DelegationManager04, nodeIndex: int): bool =
  nodeIndex >= 0 and nodeIndex < m.nodeDatas.len and m.nodeDatas[nodeIndex].cancelled

proc nodeCancelled04*(m: DelegationManager04, node: DelegationNode04): bool =
  locks.acquire(m.lock)
  result = not validNodeIndex(m, node) or m.nodeDatas[node.index].cancelled
  locks.release(m.lock)

proc cancel*(m: DelegationManager04, parent: DelegationNode04): string =
  locks.acquire(m.lock)
  defer:
    locks.release(m.lock)
  if not validNodeIndex(m, parent):
    return "parent-denied"
  let rootCancelIndex = parent.index
  for index in 0 ..< m.nodeDatas.len:
    var cur = index
    var descendant = false
    while cur >= 0:
      if cur == rootCancelIndex:
        descendant = true
        break
      cur = m.nodeDatas[cur].parentIndex
    if descendant:
      m.nodeDatas[index].cancelled = true

  for index in 0 ..< m.reservations.len:
    if m.reservations[index].active and
        m.nodeDatas[m.reservations[index].nodeIndex].cancelled:
      m.reservations[index].active = false

  var changed = false
  for index in 0 ..< m.tasks.len:
    if m.tasks[index].state == TaskQueued04 and
        m.nodeDatas[m.tasks[index].nodeIndex].cancelled:
      m.tasks[index].state = TaskCancelled04
      m.tasks[index].done = true
      changed = true
  if changed:
    locks.broadcast(m.workCond)
  return "cancelled"
