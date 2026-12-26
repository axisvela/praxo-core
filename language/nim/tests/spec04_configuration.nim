import std/[json, options, os, sequtils, strutils, tables]

import praxo/agent
import praxo/errors
import praxo/jsonutil
import praxo/models
from praxo/experimental/portable_shared_config import load,
  PortableSharedError, SharedBindings
from praxo/experimental/portable_shared_validation import validateText
import praxo/contract04/config_assembly
import praxo/contract04/config_schema
import praxo/contract04/config_types
import praxo/contract04/config_validate
import praxo/contract04/json_strict
import ./spec04_support

proc configurationSuite04*() =
  let manifest = configManifestFixture()
  var count = 0
  var behavioral = 0
  var requiredPairs: seq[string] = @[]
  var observedPairs: seq[string] = @[]
  for rawItem in getArray(manifest, "cases"):
    let item = rawItem
    let file = getString(item, "file")
    let raw = readText04(portableRoot04() / file)
    let promoted = promote04(raw)
    var handle: AssemblyHandle04 = nil
    var diagnostics: seq[Diagnostic04] = @[]
    try:
      handle = assembleConfig04(promoted, makeBindings04(),
        AssembleOptions04(hostAllowNoPolicy: getBool(item, "hostAllowNoPolicy", false)))
    except Config04Error as error:
      diagnostics = error.diagnostics
    var keys: seq[string] = @[]
    for diag in diagnostics:
      keys.add(diagKey04(diag))
    observedPairs.add(keys)
    check04((not handle.isNil) == getBool(item, "valid", false),
      file & " assembly mismatch " & (if keys.len > 0: keys[0] else: ""))
    for expected in getArray(item, "expect"):
      let key = getString(expected, "stage") & "/" & getString(expected, "code")
      requiredPairs.add(key)
      check04(key in keys, file & " missing " & key)
    if not handle.isNil:
      check04(runConfig04(handle, Session(id: "manifest"), "go").output == "done",
        file & " valid native run")
      discard closeConfig04(handle)

      let document = parseJsonText(promoted)
      let agentSpec = getNode(document, "agent")
      var declaredNames: seq[string] = @[]
      for toolDef in getArray(agentSpec, "tools"):
        declaredNames.add(getString(toolDef, "name"))
      let scopeNode = getNode(getNode(agentSpec, "governance"), "toolScope")
      let mode = getString(scopeNode, "mode")
      let allowed =
        if mode == "named": getStrSeq(scopeNode, "names")
        elif mode == "none": @[]
        else: declaredNames
      if allowed.len > 0:
        for deny in [false, true]:
          let docCopy = parseJsonText(promoted)
          let policySpec = getNode(getNode(agentSpec, "governance"), "policy")
          var bindingId = getString(policySpec, "binding")
          if bindingId.len == 0:
            bindingId = "policy.read.v1"
          docCopy["agent"]["governance"]["policy"] = %*{"mode": "required", "binding": bindingId}
          let effects = newCounter04()
          let chosen = if deny: denyToolsPolicy04() else: allowPolicy04()
          let chosenModel = oneTool04(allowed[0]).model
          let toolBinding: proc(name, binding: string): Tool {.closure.} =
            proc(name, binding: string): Tool =
              newTool(name, name, proc(arguments: JsonNode): JsonNode =
                discard effects.inc()
                return %"ok")
          let host = makeBindings04(model = chosenModel, policy = chosen, tool = toolBinding)
          let loaded = assembleConfig04(encodeJson(docCopy), host)
          var code = ""
          try:
            discard runConfig04(loaded, Session(id: "allow-deny"), "go")
          except CatchableError as error:
            code = errorCode(error)
          check04(effects.value == (if deny: 0 else: 1) and
            (if deny: code == "AGENT_POLICY_DENIED" else: code.len == 0),
            "manifest real allow/deny")
          discard closeConfig04(loaded)
          inc behavioral
    inc count
  check04(count == 40, "manifest case count")
  for required in requiredPairs:
    check04(required in observedPairs, "missing observed diagnostic " & required)

  let sharedFixture = configurationFixture()
  var scenarios = 0
  for rawItem in getArray(sharedFixture, "cases"):
    let item = rawItem
    let document = copy04(getNode(sharedFixture, "document"))
    let server = document["mcpServers"][0]
    if item.hasKey("required"):
      server["required"] = copy04(getNode(item, "required"))
    if item.hasKey("inlineCommand"):
      server["command"] = copy04(getNode(item, "inlineCommand"))
    let bindingObj = getNode(sharedFixture, "binding")
    let bindingId = getString(bindingObj, "id")
    let bindingValue = getString(bindingObj, "binding")
    let bindingCaps = getStrSeq(bindingObj, "capabilities")
    let mode = getString(item, "bindings")
    let planner = proc(id, binding: string): McpPlan04 =
      if mode == "absent":
        raiseMcpAbsent04()
      let boundValue = if mode == "mismatched": "mcp.other.v1" else: bindingValue
      let caps = if mode == "missing-capability": @["tools.list"] else: bindingCaps
      return borrowedMcp04(newMcpServerBinding04(bindingId, boundValue, caps))
    let scenarioBindings = makeBindings04(mcpPlanner = planner)
    if item.hasKey("hostCapabilities"):
      scenarioBindings.capabilities = getStrSeq(item, "hostCapabilities")
    let installed =
      if item.hasKey("installedContract"): getString(item, "installedContract") else: ""
    var decision = "accepted"
    var skipped: seq[string] = @[]
    try:
      let handle = assembleConfig04(encodeJson(document), scenarioBindings,
        AssembleOptions04(installedContract: installed))
      skipped = handle.report.skippedMcpServers
      discard closeConfig04(handle)
    except Config04Error as error:
      case error.primaryCode04()
      of "CONFIG_SCHEMA_INVALID": decision = "schema-denied"
      of "CONFIG_CONTRACT_UNSUPPORTED": decision = "contract-denied"
      of "CONFIG_CAPABILITY_UNSUPPORTED": decision = "capability-denied"
      else: decision = "binding-denied"
    let observed = %*{"decision": decision, "skipped": jsonStrings(skipped)}
    check04(jsonEquals(observed, getNode(item, "expect")),
      getString(item, "id") & ": " & encodeJson(observed))
    inc scenarios
  check04(scenarios == 8, "configuration scenario count")

  let minimalText = encodeJson(minimal04())
  let oldText = minimalText.replace("0.4.0", "0.3.0")
  check04(validateText(oldText, false).len == 0,
    "legacy 0.3.0 schema accepts 0.3.0 document")
  var legacyModelCalls = 0
  var legacyBindings = SharedBindings()
  legacyBindings.model = proc(adapter, modelName: string): Model =
    inc legacyModelCalls
    return staticModel("done")
  legacyBindings.tool = proc(name, binding: string): Tool =
    newTool(name, name, proc(arguments: JsonNode): JsonNode = arguments)
  legacyBindings.policy = proc(binding: string): Policy = allowPolicy04()
  legacyBindings.capabilities = @["final-tool-reauthorization"]
  let legacyOptions = load(oldText, legacyBindings)
  check04(not legacyOptions.model.isNil and legacyModelCalls == 1,
    "legacy 0.3.0 loader accepts 0.3.0 document")
  legacyModelCalls = 0
  var legacyRejected = false
  try:
    discard load(minimalText, legacyBindings)
  except PortableSharedError as error:
    for diag in error.diagnostics:
      if diag.code == "CONFIG_CONTRACT_UNSUPPORTED":
        legacyRejected = true
  check04(legacyRejected and legacyModelCalls == 0,
    "legacy 0.3.0 loader rejects 0.4.0 before model resolution")
  var newRejected = false
  try:
    discard assembleConfig04(oldText, makeBindings04(),
      AssembleOptions04(installedContract: "0.3.0"))
  except Config04Error as error:
    newRejected = error.primaryCode04() == "CONFIG_CONTRACT_UNSUPPORTED"
  check04(newRejected, "new 0.4.0 loader rejects legacy contract")

  echo "SPEC04 config manifest=", count, " scenarios=", scenarios,
    " manifest allow/deny runs=", behavioral, " legacy-isolation=1 passed"
