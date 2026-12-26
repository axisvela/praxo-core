import std/[json, locks, os, sequtils, strutils, tables]

import praxo/agent
import praxo/errors
import praxo/hitl
import praxo/jsonutil
import praxo/models
import praxo/contract04/config_schema
import praxo/contract04/config_types
import praxo/contract04/json_strict

const
  GOVERNANCE_FIXTURE_FILE* = "governance.json"
  CONFIGURATION_FIXTURE_FILE* = "configuration.json"
  CONFIG_MANIFEST_FIXTURE_FILE* = "config-manifest.json"
  DELEGATION_FIXTURE_FILE* = "delegation.json"

var specRootOverrideValue = ""

proc setSpecRootOverride*(root: string) =
  specRootOverrideValue = root

proc check04*(condition: bool, message: string) =
  if not condition:
    raise newException(ValueError, "SPEC04 check failed: " & message)

proc isSpecRoot*(path: string): bool =
  path.len > 0 and fileExists(path / "contract-0.4.0" / GOVERNANCE_FIXTURE_FILE)

proc specRoot04*(): string =
  if specRootOverrideValue.len > 0:
    if isSpecRoot(specRootOverrideValue): return specRootOverrideValue
    if isSpecRoot(specRootOverrideValue / "spec"): return specRootOverrideValue / "spec"
    raise newException(ValueError, "configured PRAXO spec root missing: " & specRootOverrideValue)
  let envRoot = getEnv("PRAXO_SPEC_ROOT")
  if envRoot.len > 0:
    if isSpecRoot(envRoot): return envRoot
    if isSpecRoot(envRoot / "spec"): return envRoot / "spec"
    raise newException(ValueError, "PRAXO_SPEC_ROOT missing contract-0.4.0: " & envRoot)
  var cur = getCurrentDir()
  for _ in 0 ..< 10:
    if isSpecRoot(cur / "spec"): return cur / "spec"
    if isSpecRoot(cur): return cur
    let parent = parentDir(cur)
    if parent == cur: break
    cur = parent
  raise newException(ValueError, "active spec fixtures not found from cwd " & getCurrentDir())

proc portableRoot04*(): string =
  specRoot04() / "portable-config"

proc readText04*(path: string): string =
  readFile(path)

proc fixture04*(relativePath: string): JsonNode =
  parseJsonText(readText04(specRoot04() / relativePath))

proc governanceFixture*(): JsonNode =
  fixture04("contract-0.4.0" / GOVERNANCE_FIXTURE_FILE)

proc configurationFixture*(): JsonNode =
  fixture04("contract-0.4.0" / CONFIGURATION_FIXTURE_FILE)

proc configManifestFixture*(): JsonNode =
  fixture04("contract-0.4.0" / CONFIG_MANIFEST_FIXTURE_FILE)

proc delegationFixture*(): JsonNode =
  fixture04("contract-0.4.0" / DELEGATION_FIXTURE_FILE)

proc copy04*(value: JsonNode): JsonNode =
  deepCopy04(value)

proc updateObject04*(target, patch: JsonNode) =
  if target.isNil or target.kind != JObject or patch.isNil or patch.kind != JObject:
    return
  for key, value in patch.pairs:
    if value.kind == JObject and target.hasKey(key) and target[key].kind == JObject:
      updateObject04(target[key], value)
    else:
      target[key] = copy04(value)

proc promote04*(text: string): string =
  text.replace("\"contractVersion\": \"0.3.0\"",
               "\"contractVersion\": \"0.4.0\"")

proc strSeq*(value: JsonNode): seq[string] =
  result = @[]
  if not value.isNil and value.kind == JArray:
    for item in value.items:
      if item.kind == JString:
        result.add(item.getStr())

proc getStrSeq*(node: JsonNode, key: string): seq[string] =
  strSeq(getNode(node, key))

proc optStr*(node: JsonNode, key: string, fallback: string = ""): string =
  let value = getNode(node, key)
  if not value.isNil and value.kind == JString:
    return value.getStr()
  return fallback

type
  ScriptState04* = ref object
    script*: seq[JsonNode]
    calls*: int
    history*: seq[seq[Message]]
    requests*: seq[Request]

proc makeScriptModel04*(steps: JsonNode): tuple[model: Model, state: ScriptState04] =
  let state = ScriptState04(script: @[], calls: 0, history: @[], requests: @[])
  if not steps.isNil and steps.kind == JArray:
    for item in steps.items:
      state.script.add(copy04(item))
  let model = callbackModel(proc(request: Request): Response =
    state.history.add(request.messages)
    state.requests.add(request)
    if state.calls >= state.script.len:
      raise newException(ValueError, "script exhausted")
    let item = state.script[state.calls]
    inc state.calls
    var calls: seq[ToolCall] = @[]
    for raw in getArray(item, "toolCalls"):
      calls.add(newToolCall(getString(raw, "id"), getString(raw, "name"),
        copy04(getNode(raw, "arguments"))))
    result = newResponse(newMessageAssistant(getString(item, "content"), calls)))
  return (model, state)

proc oneTool04*(toolName: string): tuple[model: Model, state: ScriptState04] =
  let script = parseJsonText("""[{"toolCalls":[{"id":"c1","name":"read","arguments":{"text":"hello"}}]},{"content":"done"}]""")
  script[0]["toolCalls"][0]["name"] = %toolName
  return makeScriptModel04(script)

proc allow04*(action: Action): Decision =
  Decision(allowed: true, reason: "")

proc denyTools04*(action: Action): Decision =
  Decision(allowed: action.kind != "tool.invoke", reason: "denied")

proc allowPolicy04*(): Policy =
  result = proc(action: Action): Decision = allow04(action)

proc denyToolsPolicy04*(): Policy =
  result = proc(action: Action): Decision = denyTools04(action)

type
  EventLog04* = ref object
    lock: Lock
    items: seq[string]

proc newEventLog04*(): EventLog04 =
  result = EventLog04()
  initLock(result.lock)

proc add*(log: EventLog04, text: string) =
  if log.isNil: return
  acquire(log.lock)
  log.items.add(text)
  release(log.lock)

proc list*(log: EventLog04): seq[string] =
  if log.isNil: return @[]
  acquire(log.lock)
  result = log.items
  release(log.lock)

type
  CounterBox04* = ref object
    value*: int

proc newCounter04*(): CounterBox04 =
  CounterBox04(value: 0)

proc inc*(box: CounterBox04): int =
  inc box.value
  return box.value

proc installer04*(log: EventLog04 = nil, failActivate: bool = false,
                  failCleanup: bool = false): ExtensionInstaller04 =
  result = ExtensionInstaller04()
  result.plan = proc(id: string, config: JsonNode): ExtensionPlan04 =
    log.add("plan:" & id)
    newExtensionPlan04(id)
  result.verify = proc(plan: ExtensionPlan04): bool =
    log.add("verify:" & plan.id)
    return true
  result.install = proc(plan: ExtensionPlan04): string =
    log.add("install:" & plan.id)
    return plan.id
  result.activate = proc(installed: string) =
    log.add("activate:" & installed)
    if failActivate:
      raise newException(ValueError, "activation failed")
  result.cleanup = proc(installed: string) =
    log.add("cleanup:" & installed)
    if failCleanup:
      raise newException(ValueError, "cleanup failed")

proc makeBindings04*(
    model: Model = nil,
    policy: Policy = nil,
    tool: proc(name, binding: string): Tool {.closure.} = nil,
    mcpPlanner: proc(id, binding: string): McpPlan04 {.closure.} = nil,
    mcpServers: Table[string, McpPlan04] = initTable[string, McpPlan04](),
    capabilities: seq[string] = @["final-tool-reauthorization"],
    installer: ExtensionInstaller04 = nil): Bindings04 =
  result = Bindings04()
  let boundModel = if model.isNil: staticModel("done") else: model
  result.model = proc(adapter, modelName: string, hints: ModelHints04): Model = boundModel
  if not tool.isNil:
    result.tool = tool
  else:
    result.tool = proc(name, binding: string): Tool =
      newTool(name, name, proc(arguments: JsonNode): JsonNode = arguments)
  result.policy = proc(binding: string): Policy =
    if not policy.isNil:
      return policy
    return allowPolicy04()
  result.capabilities = capabilities
  if not mcpPlanner.isNil:
    result.mcpPlanner = mcpPlanner
  elif mcpServers.len > 0:
    result.mcpServers = mcpServers
  else:
    result.mcpPlanner = proc(id, binding: string): McpPlan04 =
      borrowedMcp04(newMcpServerBinding04(id, binding,
        @["tools.list", "tools.call", "tools.read"]))
  result.supportsExtension = proc(id: string): bool = true
  result.extensionInstaller =
    if installer.isNil: installer04() else: installer

proc minimal04*(tools: seq[string] = @[]): JsonNode =
  var toolDefs = newJArray()
  for name in tools:
    toolDefs.add(%*{"name": name, "binding": "tool." & name & ".v1"})
  result = %*{
    "apiVersion": "praxo.config/v1",
    "contractVersion": "0.4.0",
    "agent": {
      "model": {"adapter": "fixture", "model": "fixture"},
      "governance": {
        "policy": {"mode": "required", "binding": "policy.read.v1"},
        "toolScope": {"mode": "all-registered"}
      },
      "tools": toolDefs
    }
  }

proc diagKey04*(diag: Diagnostic04): string =
  diag.stage & "/" & diag.code

proc jsonStrings*(items: seq[string]): JsonNode =
  result = newJArray()
  for item in items:
    result.add(%item)
