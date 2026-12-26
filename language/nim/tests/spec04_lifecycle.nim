import std/[json, options, os, strutils, tables]

import praxo/agent
import praxo/errors
import praxo/jsonutil
import praxo/models
import praxo/contract04/config_assembly
import praxo/contract04/config_schema
import praxo/contract04/config_types
import praxo/contract04/config_validate
import praxo/contract04/lifecycle
import praxo/contract04/json_strict
import ./spec04_support

proc withServers04(ids: seq[string]): JsonNode =
  result = minimal04()
  var servers = newJArray()
  for id in ids:
    servers.add(%*{
      "id": id & ".v1",
      "binding": "mcp." & id & ".v1",
      "transport": "host-bound",
      "capabilities": ["tools.list", "tools.call"]
    })
  result["mcpServers"] = servers

proc ownedPlan04(log: EventLog04, id: string, failOpen: bool = false,
                 closeFail: bool = false): McpPlan04 =
  let binding = newMcpServerBinding04(id & ".v1", "mcp." & id & ".v1",
    @["tools.list", "tools.call"])
  let openProc: OpenProc04 = proc(): string =
    log.add("open:" & id)
    if failOpen:
      raisePartialResource04(id)
    return id
  let closeProc: CloseProc04 = proc(resource: string) =
    log.add("close:" & resource)
    if closeFail:
      raise newException(ValueError, "close failed")
  return ownedMcp04(binding, openProc, closeProc)

proc lifecycleSuite04*() =
  var tests = 0
  var log = newEventLog04()

  # 1. Partial open rollback with cleanup failure preserves primary error.
  log = newEventLog04()
  let doc = withServers04(@["a", "b"])
  var plans1 = initTable[string, McpPlan04]()
  plans1["mcp.a.v1"] = ownedPlan04(log, "a")
  plans1["mcp.b.v1"] = ownedPlan04(log, "b", true, true)
  try:
    discard assembleConfig04(encodeJson(doc), makeBindings04(mcpServers = plans1))
    check04(false, "partial assembly escaped")
  except Config04Error as error:
    var sawPrimary = false
    var sawCleanup = false
    for diag in error.diagnostics:
      if diag.code == "CONFIG_BINDING_UNRESOLVED": sawPrimary = true
      if diag.code == "CONFIG_CLEANUP_FAILED": sawCleanup = true
    for diag in error.cleanupDiagnostics:
      if diag.code == "CONFIG_CLEANUP_FAILED": sawCleanup = true
    check04(sawPrimary and sawCleanup,
      "primary preserved through rollback failure: " &
      (if error.diagnostics.len > 0: error.diagnostics[0].code else: "none"))
  let rollbackEvents = log.list()
  check04(rollbackEvents == @["open:a", "open:b", "close:b", "close:a"],
    "reverse exactly-once partial rollback: " & $rollbackEvents)
  inc tests

  # 2. Extension activation failure triggers reverse cleanup after preflight.
  log = newEventLog04()
  let extDocument = withServers04(@["a", "b"])
  extDocument["extensions"] = %*[{"id": "middleware.test.v1"}]
  var plans2 = initTable[string, McpPlan04]()
  plans2["mcp.a.v1"] = ownedPlan04(log, "a")
  plans2["mcp.b.v1"] = ownedPlan04(log, "b")
  try:
    discard assembleConfig04(encodeJson(extDocument),
      makeBindings04(mcpServers = plans2, installer = installer04(log, true, false)))
    check04(false, "extension activation failure escaped")
  except Config04Error as error:
    check04(error.primaryCode04() == "CONFIG_EXTENSION_UNRESOLVED" or
      error.primaryCode04() == "CONFIG_EXTENSION_UNSUPPORTED",
      "activation primary code: " & error.primaryCode04())
  let extEvents = log.list()
  let expectedExt = @["plan:middleware.test.v1", "verify:middleware.test.v1",
    "open:a", "open:b", "install:middleware.test.v1", "activate:middleware.test.v1",
    "cleanup:middleware.test.v1", "close:b", "close:a"]
  check04(extEvents == expectedExt, "extension event sequence: " & $extEvents)
  inc tests

  # 3. Unsupported required extension preflight before any open.
  log = newEventLog04()
  var plans3 = initTable[string, McpPlan04]()
  plans3["mcp.a.v1"] = ownedPlan04(log, "a")
  plans3["mcp.b.v1"] = ownedPlan04(log, "b")
  let unsupportedBindings = makeBindings04(mcpServers = plans3)
  unsupportedBindings.supportsExtension = proc(id: string): bool = false
  try:
    discard assembleConfig04(encodeJson(extDocument), unsupportedBindings)
    check04(false, "missing extension not rejected")
  except Config04Error as error:
    check04(error.primaryCode04() == "CONFIG_EXTENSION_UNSUPPORTED",
      "preflight missing extension: " & error.primaryCode04())
  check04(log.list().len == 0, "no transports opened before complete preflight")
  inc tests

  # 4. Borrowed resources untouched; repeated releases close once.
  log = newEventLog04()
  var plans4 = initTable[string, McpPlan04]()
  plans4["mcp.a.v1"] = ownedPlan04(log, "a")
  plans4["mcp.b.v1"] = borrowedMcp04(newMcpServerBinding04("b.v1", "mcp.b.v1",
    @["tools.list", "tools.call"]))
  let successful = assembleConfig04(encodeJson(doc), makeBindings04(mcpServers = plans4))
  check04(successful.revision.len == 64 and successful.definitionDigest.len == 64,
    "run revision pinned")
  check04(runConfig04(successful, Session(id: "revision"), "go").output == "done",
    "assembly runs")
  discard closeConfig04(successful)
  discard releaseConfig04(successful)
  discard closeConfig04(successful)
  check04(log.list() == @["open:a", "close:a"],
    "borrowed untouched; repeated release closes once: " & $log.list())
  var closedRejected = false
  try:
    discard runConfig04(successful, Session(id: "closed"), "go")
  except CatchableError as error:
    closedRejected = errorCode(error) == "AGENT_INVALID_OPTIONS"
  check04(closedRejected, "released handle cannot run")
  inc tests

  # 5. Bounded open timeout; late resource still closed once.
  log = newEventLog04()
  let latePlanBinding = newMcpServerBinding04("a.v1", "mcp.a.v1",
    @["tools.list", "tools.call"])
  let latePlan = ownedMcp04(latePlanBinding,
    proc(): string =
      sleep(40)
      return "late",
    proc(resource: string) =
      log.add("late-close:" & resource))
  var plans5 = initTable[string, McpPlan04]()
  plans5["mcp.a.v1"] = latePlan
  try:
    discard assembleConfig04(encodeJson(withServers04(@["a"])),
      makeBindings04(mcpServers = plans5),
      AssembleOptions04(openTimeoutMs: 5, cleanupTimeoutMs: 5))
    check04(false, "unbounded open not rejected")
  except Config04Error as error:
    var sawPrimary = false
    var sawIncomplete = false
    for diag in error.diagnostics:
      if diag.code == "CONFIG_BINDING_UNRESOLVED": sawPrimary = true
      if diag.code == "CONFIG_CLEANUP_INCOMPLETE": sawIncomplete = true
    for diag in error.cleanupDiagnostics:
      if diag.code == "CONFIG_CLEANUP_INCOMPLETE": sawIncomplete = true
    check04(sawPrimary and sawIncomplete,
      "bounded open and cleanup timeout: " & error.primaryCode04())
  sleep(90)
  check04(log.list() == @["late-close:late"],
    "late owned resource reaped once: " & $log.list())
  inc tests

  # 6. Bounded teardown never duplicates close.
  log = newEventLog04()
  let slowBinding = newMcpServerBinding04("a.v1", "mcp.a.v1",
    @["tools.list", "tools.call"])
  let slowPlan = ownedMcp04(slowBinding,
    proc(): string = "a",
    proc(resource: string) =
      log.add("close")
      sleep(40))
  var plans6 = initTable[string, McpPlan04]()
  plans6["mcp.a.v1"] = slowPlan
  let bounded = assembleConfig04(encodeJson(withServers04(@["a"])),
    makeBindings04(mcpServers = plans6),
    AssembleOptions04(openTimeoutMs: 1000, cleanupTimeoutMs: 5))
  let diag1 = closeConfig04(bounded)
  var teardownIncomplete = false
  for diag in diag1:
    if diag.code == "CONFIG_CLEANUP_INCOMPLETE": teardownIncomplete = true
  check04(teardownIncomplete, "bounded teardown diagnostics")
  discard closeConfig04(bounded)
  sleep(90)
  check04(log.list() == @["close"],
    "timed out close never duplicated: " & $log.list())
  inc tests

  # 7. Assembly-time tool identity snapshot.
  let original = newCounter04()
  let replaced = newCounter04()
  var currentTool = newTool("read", "", proc(arguments: JsonNode): JsonNode =
    discard original.inc()
    return %"old")
  let frozen = assembleConfig04(encodeJson(minimal04(@["read"])),
    makeBindings04(model = oneTool04("read").model, tool = proc(name, binding: string): Tool =
      currentTool))
  currentTool = newTool("read", "", proc(arguments: JsonNode): JsonNode =
    discard replaced.inc()
    return %"new")
  discard runConfig04(frozen, Session(id: "frozen"), "go")
  check04(original.value == 1 and replaced.value == 0,
    "assembly-time tool identity snapshot")
  discard closeConfig04(frozen)
  inc tests

  # 8. Strict numeric validation and nested non-finite rejection.
  for field in ["maxSteps", "timeoutMs"]:
    for token in ["true", "0", "-1", "1.5", "2147483648"]:
      let base = encodeJson(minimal04())
      let raw =
        if field == "maxSteps":
          base.replace("\"governance\":",
            "\"limits\":{\"maxSteps\":" & token & "},\"governance\":")
        else:
          base.replace("\"adapter\":",
            "\"timeoutMs\":" & token & ",\"adapter\":")
      var schemaInvalid = false
      for diag in validateConfig04(raw):
        if diag.code == "CONFIG_SCHEMA_INVALID": schemaInvalid = true
      check04(schemaInvalid, "strict numeric " & field & "/" & token & " raw=" & raw)
  for token in ["NaN", "Infinity", "-Infinity", "1e999",
                "999999999999999999999999"]:
    let base = encodeJson(minimal04())
    let injected = "\"extensions\":[{\"id\":\"middleware.test.v1\",\"config\":{\"nested\":[" &
      token & "]}],\"agent\":"
    let raw = base.replace("\"agent\":", injected)
    var jsonInvalid = false
    for diag in validateConfig04(raw):
      if diag.code == "CONFIG_JSON_INVALID": jsonInvalid = true
    check04(jsonInvalid, "nested invalid numeric token " & token)
  let oversizedText = " ".repeat((1 shl 20) + 1)
  var tooLarge = false
  for diag in validateConfig04(oversizedText):
    if diag.code == "CONFIG_JSON_TOO_LARGE": tooLarge = true
  check04(tooLarge, "bounded UTF-8 input")
  inc tests

  echo "SPEC04 config lifecycle/strictness tests=", tests, " passed"
