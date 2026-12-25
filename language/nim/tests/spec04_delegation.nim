import std/[json, strutils, tables]

import praxo/agent
import praxo/errors
import praxo/jsonutil
import praxo/models
import praxo/contract04/delegation
import praxo/contract04/delegation_types
import praxo/contract04/json_strict
import ./spec04_support

proc traceOutcome04(m: DelegationManager04, step: JsonNode,
                    nodes: var Table[string, DelegationNode04],
                    reservations: var Table[string, DelegationReservation04]): string =
  let op = getString(step, "op")
  let id = optStr(step, "id")
  let reservationId = optStr(step, "reservation")
  case op
  of "launch":
    let parentId = getString(step, "parent")
    let parentNode = if nodes.hasKey(parentId): nodes[parentId] else: nil
    let result = m.admit(parentNode, getStrSeq(step, "tools"),
      identity = id, deniedTools = getStrSeq(step, "deniedTools"),
      request = step)
    if not result.node.isNil and id.len > 0:
      nodes[id] = result.node
    return result.outcome
  of "reserve":
    let node = if nodes.hasKey(id): nodes[id] else: nil
    let toolName = optStr(step, "tool")
    let result = m.reserve(node, getString(step, "unit"), reservationId, toolName)
    if not result.reservation.isNil and reservationId.len > 0:
      reservations[reservationId] = result.reservation
    return result.outcome
  of "dispatch":
    let reservation =
      if reservations.hasKey(reservationId): reservations[reservationId] else: nil
    return m.dispatch(reservation)
  of "release":
    let reservation =
      if reservations.hasKey(reservationId): reservations[reservationId] else: nil
    return m.release(reservation)
  of "cancel":
    let node = if nodes.hasKey(id): nodes[id] else: nil
    return m.cancel(node)
  of "call":
    let node = if nodes.hasKey(id): nodes[id] else: nil
    let toolName = optStr(step, "tool")
    return m.call(node, getString(step, "unit"), toolName)
  else:
    raise newException(ValueError, "unknown native trace operation: " & op)

proc delegationSuite04*() =
  let fixture = delegationFixture()
  var traces = 0
  var steps = 0
  for item in getArray(fixture, "cases"):
    let root = copy04(getNode(fixture, "root"))
    if item.hasKey("root"):
      updateObject04(root, getNode(item, "root"))
    let manager = newDelegation04(getNode(root, "maxDepth"), getNode(root, "limits"),
      getStrSeq(root, "tools"), getStrSeq(root, "delegable"),
      getStrSeq(root, "ceiling"), registry = @[],
      deniedTools = getStrSeq(root, "deniedTools"),
      policyError = getBool(root, "policyError", false))
    var nodes = initTable[string, DelegationNode04]()
    var reservations = initTable[string, DelegationReservation04]()
    nodes["root"] = rootNode04(manager)
    for rawStep in getArray(item, "steps"):
      let step = rawStep
      let outcome = traceOutcome04(manager, step, nodes, reservations)
      check04(outcome == getString(step, "expect"),
        getString(item, "id") & " step " & $steps & " op=" & getString(step, "op") &
        " got=" & outcome & " want=" & getString(step, "expect"))
      inc steps
    let actual = %*{"effects": effects04(manager), "consumed": consumedJson04(manager)}
    check04(jsonEquals(actual, getNode(item, "expect")),
      getString(item, "id") & " totals: " & encodeJson(actual))
    inc traces
  check04(traces == 17, "17 native delegation traces")
  echo "SPEC04 delegation traces=", traces, " steps=", steps, " passed"

  var checks = 0
  let invalidLimits = [
    parseJsonText("{}"),
    parseJsonText("""{"childRuns":1,"modelCalls":1}"""),
    parseJsonText("""{"childRuns":true,"modelCalls":1,"toolCalls":1}"""),
    parseJsonText("""{"childRuns":1.0,"modelCalls":1,"toolCalls":1}"""),
    parseJsonText("""{"childRuns":-1,"modelCalls":1,"toolCalls":1}"""),
    parseJsonText("""{"childRuns":2147483648,"modelCalls":1,"toolCalls":1}"""),
    parseJsonText("""{"childRuns":1,"modelCalls":1,"toolCalls":1,"other":1}"""),
  ]
  for limits in invalidLimits:
    var rejected = false
    try:
      discard newDelegation04(%1, limits, @[], @[], @[])
    except CatchableError as error:
      rejected = errorCode(error) == "AGENT_INVALID_OPTIONS"
    check04(rejected, "invalid explicit root limits " & encodeJson(limits))
    inc checks
  let invalidDepths = [newJNull(), %true, %0.5, %(-1), %2147483648]
  for depth in invalidDepths:
    var rejected = false
    try:
      discard newDelegation04(depth,
        parseJsonText("""{"childRuns":0,"modelCalls":0,"toolCalls":0}"""),
        @[], @[], @[])
    except CatchableError as error:
      rejected = errorCode(error) == "AGENT_INVALID_OPTIONS"
    check04(rejected, "invalid depth " & encodeJson(depth))
    inc checks
  var manager = newDelegation04(%1,
    parseJsonText("""{"childRuns":1,"modelCalls":1,"toolCalls":1}"""),
    @["read"], @["read"], @["read"])
  let first = manager.reserve(rootNode04(manager), "modelCalls", "once")
  check04(manager.release(first.reservation) == "released", "release reservation")
  inc checks
  check04(manager.reserve(rootNode04(manager), "modelCalls", "once").outcome ==
    "reservation-denied", "released identity cannot be reused")
  inc checks
  check04(manager.dispatch(first.reservation) == "reservation-denied",
    "released handle cannot dispatch")
  inc checks
  let foreign = newDelegation04(%1,
    parseJsonText("""{"childRuns":1,"modelCalls":1,"toolCalls":1}"""),
    @[], @[], @[])
  check04(manager.admit(rootNode04(foreign), @[]).outcome == "parent-denied",
    "foreign parent handle denied")
  inc checks
  var arguments = parseJsonText("""{"value":"original"}""")
  let snapshotPolicy: Policy = proc(action: Action): Decision =
    Decision(allowed: getString(action.arguments, "value") == "original", reason: "denied")
  let snapshots = newDelegation04(%1,
    parseJsonText("""{"childRuns":1,"modelCalls":1,"toolCalls":1}"""),
    @["read"], @["read"], @["read"], policies = @[snapshotPolicy])
  let reserved = snapshots.reserve(rootNode04(snapshots), "toolCalls", "snapshot",
    "read", newAction("tool.invoke", "snapshot", "read", arguments))
  arguments["value"] = %"changed"
  check04(reserved.outcome == "reserved" and
    snapshots.dispatch(reserved.reservation) == "dispatched",
    "reservation owns private argument snapshot")
  inc checks
  echo "SPEC04 delegation root/reservation edges=", checks, " passed"
