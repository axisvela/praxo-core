import std/[algorithm, json, tables]

import ../agent
import ../errors
import ../models
import ./config_schema
import ./config_types
import ./config_validate
import ./json_strict
import ./lifecycle
import ./sha256

type
  McpOpenEntry04 = object
    serverId: string
    path: string
    openFn: OpenProc04
    closeFn: CloseProc04

  PreflightPlan04 = object
    model: Model
    tools: seq[Tool]
    policy: Policy
    scopeNames: seq[string]
    maxSteps: int
    requirePolicy: bool
    mcpEntries: seq[McpOpenEntry04]
    installer: ExtensionInstaller04
    extensions: seq[ExtensionPlan04]

proc noopClose04(resource: string) =
  discard

proc isCancelled04(options: AssembleOptions04): bool =
  if options.cancel.isNil:
    return false
  try:
    result = options.cancel()
  except Exception:
    result = true

proc refusal04(code, path: string, stage: string = "binding") {.noreturn.} =
  raiseConfig04(@[diag04(stage, code, path,
    "candidate preparation rejected the definition or host binding")])

proc safeBool04(cb: proc(id: string): bool {.closure.}, id: string): bool =
  try:
    result = cb(id)
  except Exception:
    result = false

proc failClosedPolicy04(inner: Policy): Policy =
  result = proc(action: Action): Decision {.closure.} =
    var copyAction = action
    copyAction.arguments = deepCopy04(action.arguments)
    try:
      result = inner(copyAction)
    except PraxoError:
      raise
    except Exception:
      raisePraxo("POLICY_ERROR", "policy backend unavailable")

proc preflightMcp04(document: JsonNode, bindings: Bindings04,
                    report: AssemblyReport04): seq[McpOpenEntry04] =
  result = @[]
  let servers = fieldAt04(document, "mcpServers")
  if servers.isNil or servers.kind != JArray:
    return
  for index in 0 ..< servers.len:
    let server = servers[index]
    let id = strAt04(server, "id")
    let bindingId = strAt04(server, "binding")
    var required = true
    if server.hasKey("required") and server["required"].kind == JBool:
      required = server["required"].getBool()
    let path = "mcpServers[" & $index & "]"
    var plan: McpPlan04 = nil
    var absent = false
    if not bindings.mcpPlanner.isNil:
      try:
        plan = bindings.mcpPlanner(id, bindingId)
      except McpAbsentError04:
        absent = true
      except Exception:
        refusal04("CONFIG_BINDING_UNRESOLVED", path)
    else:
      let key = if bindings.mcpServers.hasKey(bindingId): bindingId else: id
      if not bindings.mcpServers.hasKey(key):
        absent = true
      else:
        plan = bindings.mcpServers[key]
    if absent:
      if required:
        refusal04("CONFIG_BINDING_UNRESOLVED", path)
      report.skippedMcpServers.add(id)
      continue
    if plan.isNil or plan.binding.isNil or plan.binding.id != id or
        plan.binding.binding != bindingId:
      refusal04("CONFIG_BINDING_UNRESOLVED", path)
    if server.hasKey("capabilities") and server["capabilities"].kind == JArray:
      for cap in server["capabilities"].items:
        if cap.kind != JString or cap.getStr() notin plan.binding.capabilities:
          refusal04("CONFIG_BINDING_UNRESOLVED", path & ".capabilities")
    var closeFn = plan.close
    if closeFn.isNil:
      closeFn = proc(resource: string) = noopClose04(resource)
    result.add(McpOpenEntry04(serverId: id, path: path, openFn: plan.open,
      closeFn: closeFn))
    report.mcpServers.add(id)

proc preflightExtensions04(document: JsonNode, bindings: Bindings04,
                           report: AssemblyReport04): seq[ExtensionPlan04] =
  result = @[]
  let extensions = fieldAt04(document, "extensions")
  if extensions.isNil or extensions.kind != JArray or extensions.len == 0:
    return
  let installer = bindings.extensionInstaller
  for item in extensions.items:
    let id = strAt04(item, "id")
    var required = true
    if item.hasKey("required") and item["required"].kind == JBool:
      required = item["required"].getBool()
    let supported =
      if not bindings.supportsExtension.isNil:
        safeBool04(bindings.supportsExtension, id)
      else:
        not installer.isNil
    if not supported:
      if required:
        refusal04("CONFIG_EXTENSION_UNSUPPORTED", "extensions", "semantics")
      report.skippedExtensions.add(id)
      continue
    if installer.isNil or not installer.isComplete04:
      refusal04("CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED", "extensions")
    var config = newJObject()
    if item.hasKey("config") and item["config"].kind == JObject:
      config = deepCopy04(item["config"])
    var plan: ExtensionPlan04 = nil
    try:
      plan = installer.plan(id, config)
    except Exception:
      plan = nil
    if plan.isNil:
      if required:
        refusal04("CONFIG_EXTENSION_UNSUPPORTED", "extensions", "semantics")
      report.skippedExtensions.add(id)
      continue
    if plan.id != id:
      refusal04("CONFIG_EXTENSION_UNRESOLVED", "extensions")
    var verified = false
    try:
      verified = installer.verify(plan)
    except Exception:
      verified = false
    if not verified:
      refusal04("CONFIG_EXTENSION_UNRESOLVED", "extensions")
    result.add(plan)

proc preflight04(document: JsonNode, bindings: Bindings04,
                 report: AssemblyReport04, options: AssembleOptions04,
                 hostAllowNoPolicy: bool): PreflightPlan04 =
  let agentSpec = fieldAt04(document, "agent")
  let limits = fieldAt04(agentSpec, "limits")
  var maxSteps = 8
  if not limits.isNil and limits.hasKey("maxSteps") and limits["maxSteps"].kind == JInt:
    maxSteps = limits["maxSteps"].getInt()
  if options.maxStepsCeiling != 0:
    if options.maxStepsCeiling < 1 or options.maxStepsCeiling > MaxPortableInt04:
      refusal04("CONFIG_HOST_LIMIT_INVALID", "agent.limits.maxSteps", "semantics")
    if maxSteps > options.maxStepsCeiling:
      refusal04("CONFIG_LIMIT_EXCEEDS_CEILING", "agent.limits.maxSteps", "semantics")

  result.mcpEntries = preflightMcp04(document, bindings, report)

  if agentSpec.hasKey("requirements") and agentSpec["requirements"].kind == JArray:
    for req in agentSpec["requirements"].items:
      if req.kind != JString:
        refusal04("CONFIG_CAPABILITY_UNSUPPORTED", "agent.requirements", "semantics")
      let cap = req.getStr()
      let supported =
        if not bindings.supportsCapability.isNil:
          safeBool04(bindings.supportsCapability, cap)
        else:
          cap in bindings.capabilities
      if not supported:
        refusal04("CONFIG_CAPABILITY_UNSUPPORTED", "agent.requirements", "semantics")

  result.installer = bindings.extensionInstaller
  result.extensions = preflightExtensions04(document, bindings, report)

  var toolsByName = initTable[string, Tool]()
  var declaredNames: seq[string] = @[]
  if agentSpec.hasKey("tools") and agentSpec["tools"].kind == JArray:
    for item in agentSpec["tools"].items:
      let name = strAt04(item, "name")
      let binding = strAt04(item, "binding")
      var tool: Tool = nil
      if not bindings.tool.isNil:
        try:
          tool = bindings.tool(name, binding)
        except Exception:
          tool = nil
      if tool.isNil or tool.name != name:
        refusal04("CONFIG_BINDING_UNRESOLVED", "agent.tools")
      let innerTool = tool
      let frozen = newTool(innerTool.name, innerTool.description,
        proc(arguments: JsonNode): JsonNode {.closure.} =
          result = innerTool.call(arguments),
        deepCopy04(innerTool.parameters), innerTool.risk)
      toolsByName[name] = frozen
      declaredNames.add(name)

  let governance = fieldAt04(agentSpec, "governance")
  let policySpec = fieldAt04(governance, "policy")
  let mode = strAt04(policySpec, "mode")
  result.requirePolicy = mode == "required"
  if mode == "required":
    var resolved: Policy = nil
    try:
      if not bindings.policy.isNil:
        resolved = bindings.policy(strAt04(policySpec, "binding"))
    except Exception:
      resolved = nil
    if resolved == nil:
      refusal04("CONFIG_BINDING_UNRESOLVED", "agent.governance.policy")
    result.policy = failClosedPolicy04(resolved)
  elif mode == "none":
    if not hostAllowNoPolicy:
      refusal04("CONFIG_POLICY_NOT_PERMITTED", "agent.governance.policy.mode", "semantics")
  else:
    refusal04("CONFIG_BINDING_UNRESOLVED", "agent.governance.policy")

  let modelSpec = fieldAt04(agentSpec, "model")
  var hints = ModelHints04(baseUrl: strAt04(modelSpec, "baseUrl"))
  if modelSpec.hasKey("credentials") and modelSpec["credentials"].kind == JObject:
    hints.credentialEnv = strAt04(modelSpec["credentials"], "apiKeyEnv")
  if modelSpec.hasKey("timeoutMs") and modelSpec["timeoutMs"].kind == JInt:
    hints.timeoutMs = modelSpec["timeoutMs"].getInt()
    hints.hasTimeoutMs = true
  var model: Model = nil
  try:
    if not bindings.model.isNil:
      model = bindings.model(strAt04(modelSpec, "adapter"),
        strAt04(modelSpec, "model"), hints)
  except Exception:
    model = nil
  if model.isNil:
    refusal04("CONFIG_BINDING_UNRESOLVED", "agent.model")
  result.model = model

  let scopeSpec = fieldAt04(governance, "toolScope")
  let scopeMode = strAt04(scopeSpec, "mode")
  var scopeNames: seq[string] = @[]
  case scopeMode
  of "named":
    if scopeSpec.hasKey("names") and scopeSpec["names"].kind == JArray:
      for nameNode in scopeSpec["names"].items:
        if nameNode.kind == JString:
          scopeNames.add(nameNode.getStr())
  of "all-registered":
    scopeNames = declaredNames
  of "none":
    scopeNames = @[]
  else:
    refusal04("CONFIG_SCHEMA_INVALID", "agent.governance.toolScope", "schema")

  result.scopeNames = scopeNames
  result.tools = @[]
  for name in scopeNames:
    if toolsByName.hasKey(name):
      result.tools.add(toolsByName[name])
  result.maxSteps = maxSteps

proc assembleConfig04*(text: string, bindings: Bindings04,
                       options: AssembleOptions04 = AssembleOptions04()): AssemblyHandle04 =
  let openTimeoutMs = if options.openTimeoutMs > 0: options.openTimeoutMs else: 5000
  let cleanupTimeoutMs = if options.cleanupTimeoutMs > 0: options.cleanupTimeoutMs else: 1000
  if options.openTimeoutMs < 0 or options.cleanupTimeoutMs < 0:
    raiseConfig04(@[diag04("binding", "CONFIG_BINDING_UNRESOLVED", "",
      "candidate preparation bounds are unavailable")])
  let bytes = text
  let revision = sha256Hex04(bytes)
  let hostAllow = options.hostAllowNoPolicy or options.allowNoPolicy
  let lifetime = newLifetime04(cleanupTimeoutMs)
  let report = AssemblyReport04(revision: revision)

  try:
    var document: JsonNode
    try:
      document = parseStrictDoc04(bytes)
    except JsonStrictError04 as error:
      raiseConfig04(@[diag04("parse", error.code, "", error.msg)])
    let diagnostics = validateDocument04(document, hostAllow)
    if diagnostics.len > 0:
      raiseConfig04(diagnostics)
    let expectedContract = if options.installedContract.len > 0:
      options.installedContract else: SupportedContract04
    if expectedContract != SupportedContract04 or
        strAt04(document, "contractVersion") != expectedContract:
      raiseConfig04(@[diag04("semantics", "CONFIG_CONTRACT_UNSUPPORTED",
        "contractVersion", "execution contract is not supported by this implementation")])

    if isCancelled04(options):
      refusal04("CONFIG_BINDING_UNRESOLVED", "")

    let plan = preflight04(document, bindings, report, options, hostAllow)
    var mcpResources = initTable[string, string]()
    for entry in plan.mcpEntries:
      if entry.openFn.isNil:
        continue
      if isCancelled04(options):
        refusal04("CONFIG_BINDING_UNRESOLVED", entry.path)
      let token = openOwned04(lifetime, entry.path, entry.openFn, entry.closeFn,
        "CONFIG_BINDING_UNRESOLVED", openTimeoutMs)
      mcpResources[entry.serverId] = token

    let installer = plan.installer
    for extPlan in plan.extensions:
      if isCancelled04(options):
        refusal04("CONFIG_BINDING_UNRESOLVED", "extensions")
      let capturedPlan = extPlan
      let openFn: OpenProc04 = proc(): string {.closure.} =
        var installed = ""
        installed = installer.install(capturedPlan)
        if installed.len == 0:
          raise newException(ValueError, "extension install returned no owned resource")
        try:
          installer.activate(installed)
        except Exception:
          raisePartialResource04(installed)
        return installed
      let closeFn: CloseProc04 = proc(resource: string) {.closure.} =
        installer.cleanup(resource)
      discard openOwned04(lifetime, "extensions", openFn, closeFn,
        "CONFIG_EXTENSION_UNRESOLVED", openTimeoutMs)
      report.extensions.add(capturedPlan.id)

    if isCancelled04(options):
      refusal04("CONFIG_BINDING_UNRESOLVED", "")

    var opts = newAgentOptions(plan.model)
    opts.tools = plan.tools
    opts.policy = plan.policy
    opts.maxSteps = plan.maxSteps
    opts.allowedTools = plan.scopeNames
    opts.requirePolicy = plan.requirePolicy
    opts.requireToolScope = false

    let digest = sha256Hex04($document)
    result = AssemblyHandle04(
      agentOptions: opts,
      report: report,
      revision: revision,
      definitionDigest: digest,
      mcpResources: mcpResources,
      lifetime: lifetime,
      closed: false,
      closeDone: false,
    )
  except Config04Error as error:
    let cleanup = releaseLifetime04(lifetime)
    var allDiags = error.diagnostics
    allDiags.add(cleanup)
    var combined = newException(Config04Error, error.msg)
    combined.diagnostics = allDiags
    combined.cleanupDiagnostics = cleanup
    raise combined
  except Exception:
    let cleanup = releaseLifetime04(lifetime)
    var allDiags = @[diag04("binding", "CONFIG_ASSEMBLY_FAILED", "agent",
      "candidate preparation failed")]
    allDiags.add(cleanup)
    var combined = newException(Config04Error, "CONFIG_ASSEMBLY_FAILED")
    combined.diagnostics = allDiags
    combined.cleanupDiagnostics = cleanup
    raise combined

proc runConfig04*(handle: AssemblyHandle04, session: Session,
                  prompt: string): RunResult =
  if handle.isNil or handle.closed:
    raisePraxo("AGENT_INVALID_OPTIONS", "contract04 assembly handle is closed")
  return runAgent(handle.agentOptions, session, prompt)

proc closeConfig04*(handle: AssemblyHandle04): seq[Diagnostic04] =
  if handle.isNil:
    return @[]
  handle.closed = true
  if not handle.closeDone:
    handle.closeDiagnostics = releaseLifetime04(handle.lifetime)
    handle.closeDone = true
  return handle.closeDiagnostics

proc releaseConfig04*(handle: AssemblyHandle04): seq[Diagnostic04] =
  closeConfig04(handle)

proc isClosed04*(handle: AssemblyHandle04): bool =
  handle.isNil or handle.closed
