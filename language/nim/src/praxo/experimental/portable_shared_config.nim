import std/json
import std/sets
import std/tables

import ../agent
import ./portable_shared_validation

type
  PortableSharedError* = object of CatchableError
    diagnostics*: seq[Diagnostic]

  ModelHints* = object
    baseUrl*: string
    credentialEnv*: string
    timeoutMs*: int

  ExtensionPlan* = object
    id*: string
    version*: string
    digest*: string
    permissions*: seq[string]

  MCPServerBinding* = ref object
    id*: string
    binding*: string
    capabilities*: seq[string]

  SharedBindings* = object
    model*: proc(adapter, model: string): Model {.closure.}
    modelWithHints*: proc(adapter, model: string;
                          hints: ModelHints): Model {.closure.}
    tool*: proc(name, binding: string): Tool {.closure.}
    policy*: proc(binding: string): Policy {.closure.}
    capabilities*: seq[string]
    extensions*: seq[string]
    extension*: proc(id: string; config: JsonNode): bool {.closure.}
    extensionPlan*: proc(id: string; config: JsonNode): ExtensionPlan {.closure.}
    extensionInstall*: proc(plan: ExtensionPlan): bool {.closure.}
    extensionActivate*: proc(plan: ExtensionPlan): bool {.closure.}
    extensionCleanup*: proc(plan: ExtensionPlan): bool {.closure.}
    mcpServer*: proc(id, binding: string): MCPServerBinding {.closure.}

  SharedLoadOptions* = object
    maxStepsCeiling*: int
    hostAllowNoPolicy*: bool

proc fail(diagnostics: seq[Diagnostic]) {.noreturn.} =
  var error = newException(PortableSharedError, "portable config rejected")
  error.diagnostics = diagnostics
  raise error

proc configDiag(stage, code, path: string): Diagnostic =
  Diagnostic(stage: stage, code: code, path: path)

proc hasExtensionSupport(bindings: SharedBindings): bool =
  not bindings.extensionPlan.isNil or bindings.extensions.len > 0 or
    not bindings.extension.isNil

type
  PendingExtension = object
    id: string
    config: JsonNode
    hasPlan: bool
    plan: ExtensionPlan

proc collectExtensions(root: JsonNode; bindings: SharedBindings):
    seq[PendingExtension] =
  if not root.hasKey("extensions") or not hasExtensionSupport(bindings):
    return
  for extension in root["extensions"].items:
    let id = textAt(extension, "id")
    var required = true
    if extension.hasKey("required") and extension["required"].kind == JBool:
      required = extension["required"].getBool
    let config =
      if extension.hasKey("config"): extension["config"] else: newJNull()
    if not bindings.extensionPlan.isNil:
      var plan: ExtensionPlan
      var planFailed = false
      try:
        plan = bindings.extensionPlan(id, config)
      except CatchableError:
        planFailed = true
      if planFailed:
        if required:
          fail(@[configDiag("semantics", "CONFIG_EXTENSION_UNSUPPORTED",
                            "extensions")])
        continue
      if plan.id != id:
        fail(@[configDiag("assembly", "CONFIG_EXTENSION_UNRESOLVED",
                          "extensions")])
      result.add(PendingExtension(id: id, config: config, hasPlan: true,
                                 plan: plan))
      continue
    if id notin bindings.extensions:
      if required:
        fail(@[configDiag("semantics", "CONFIG_EXTENSION_UNSUPPORTED",
                          "extensions")])
      continue
    result.add(PendingExtension(id: id, config: config))

proc cleanupExtensions(plans: seq[ExtensionPlan]; bindings: SharedBindings) =
  if bindings.extensionCleanup.isNil or plans.len == 0:
    return
  for index in countdown(plans.high, 0):
    discard bindings.extensionCleanup(plans[index])

proc runExtensions(pending: seq[PendingExtension]; bindings: SharedBindings) =
  var activated: seq[ExtensionPlan] = @[]
  for entry in pending:
    if entry.hasPlan:
      if bindings.extensionInstall.isNil or
          not bindings.extensionInstall(entry.plan):
        cleanupExtensions(activated, bindings)
        fail(@[configDiag("assembly", "CONFIG_EXTENSION_UNRESOLVED",
                          "extensions")])
      if bindings.extensionActivate.isNil or
          not bindings.extensionActivate(entry.plan):
        activated.add(entry.plan)
        cleanupExtensions(activated, bindings)
        fail(@[configDiag("assembly", "CONFIG_EXTENSION_UNRESOLVED",
                          "extensions")])
      activated.add(entry.plan)
    elif not bindings.extension.isNil and not bindings.extension(entry.id, entry.config):
      fail(@[configDiag("assembly", "CONFIG_EXTENSION_UNRESOLVED", "extensions")])

proc load*(text: string; bindings: SharedBindings;
           options: SharedLoadOptions = SharedLoadOptions()): AgentOptions =
  let parsed = parseText(text)
  if parsed.diagnostics.len > 0:
    fail(parsed.diagnostics)
  let root = parsed.root
  let validation = validateDocument(root, options.hostAllowNoPolicy)
  if validation.len > 0:
    fail(validation)
  if textAt(root, "contractVersion") != SharedContractVersion:
    fail(@[configDiag("assembly", "CONFIG_CONTRACT_UNSUPPORTED", "contractVersion")])

  let agent = root["agent"]
  var steps = SharedDefaultMaxSteps
  if agent.hasKey("limits") and agent["limits"].hasKey("maxSteps"):
    steps = int(intAt(agent["limits"], "maxSteps"))
  if options.maxStepsCeiling > 0 and steps > options.maxStepsCeiling:
    fail(@[configDiag("assembly", "CONFIG_MAX_STEPS_CEILING", "agent.limits.maxSteps")])

  if agent.hasKey("requirements"):
    var supported = initHashSet[string]()
    for capability in bindings.capabilities:
      supported.incl(capability)
    for requirement in agent["requirements"].items:
      if requirement.getStr notin supported:
        fail(@[configDiag("assembly", "CONFIG_CAPABILITY_UNSUPPORTED", "agent.requirements")])

  if root.hasKey("mcpServers"):
    for server in root["mcpServers"].items:
      let identifier = textAt(server, "id")
      let binding = textAt(server, "binding")
      var required = true
      if server.hasKey("required") and server["required"].kind == JBool:
        required = server["required"].getBool
      var instance: MCPServerBinding = nil
      if not bindings.mcpServer.isNil:
        instance = bindings.mcpServer(identifier, binding)
      if instance.isNil or instance.id != identifier or
          instance.binding != binding:
        if required:
          fail(@[configDiag("binding", "CONFIG_BINDING_UNRESOLVED", "mcpServers")])
        continue
      var missing = false
      if server.hasKey("capabilities"):
        for capability in server["capabilities"].items:
          if capability.kind != JString or
              capability.getStr notin instance.capabilities:
            missing = true
            break
      if missing:
        if required:
          fail(@[configDiag("binding", "CONFIG_BINDING_UNRESOLVED",
                            "mcpServers.capabilities")])
        continue

  let pendingExtensions = collectExtensions(root, bindings)

  let modelNode = agent["model"]
  var hints = ModelHints(baseUrl: textAt(modelNode, "baseUrl"))
  if modelNode.hasKey("credentials"):
    hints.credentialEnv = textAt(modelNode["credentials"], "apiKeyEnv")
  if modelNode.hasKey("timeoutMs"):
    hints.timeoutMs = int(intAt(modelNode, "timeoutMs"))
  var model: Model = nil
  if not bindings.modelWithHints.isNil:
    model = bindings.modelWithHints(textAt(modelNode, "adapter"),
                                    textAt(modelNode, "model"), hints)
  elif not bindings.model.isNil:
    model = bindings.model(textAt(modelNode, "adapter"), textAt(modelNode, "model"))
  if model.isNil:
    fail(@[configDiag("assembly", "CONFIG_BINDING_UNRESOLVED", "agent.model")])

  var bindingByName = initTable[string, string]()
  var declaredNames: seq[string] = @[]
  if agent.hasKey("tools"):
    for tool in agent["tools"].items:
      let name = textAt(tool, "name")
      declaredNames.add(name)
      bindingByName[name] = textAt(tool, "binding")

  let scope = agent["governance"]["toolScope"]
  let scopeMode = textAt(scope, "mode")
  var allowed: seq[string] = @[]
  case scopeMode
  of "none":
    discard
  of "named":
    for name in scope["names"].items:
      allowed.add(name.getStr)
  of "all-registered":
    allowed = declaredNames
  else:
    fail(@[configDiag("assembly", "CONFIG_SCHEMA_INVALID", "agent.governance.toolScope")])

  var tools: seq[Tool] = @[]
  for name in allowed:
    let binding = bindingByName.getOrDefault(name)
    var tool: Tool = nil
    if not bindings.tool.isNil:
      tool = bindings.tool(name, binding)
    if tool.isNil or tool.name != name:
      fail(@[configDiag("assembly", "CONFIG_BINDING_UNRESOLVED", "agent.tools")])
    tools.add(tool)

  let policyNode = agent["governance"]["policy"]
  let policyMode = textAt(policyNode, "mode")
  var policy: Policy = nil
  if policyMode == "required":
    if not bindings.policy.isNil:
      policy = bindings.policy(textAt(policyNode, "binding"))
    if policy.isNil:
      fail(@[configDiag("assembly", "CONFIG_BINDING_UNRESOLVED", "agent.governance.policy")])
  elif policyMode == "none":
    if not options.hostAllowNoPolicy:
      fail(@[configDiag("semantics", "CONFIG_POLICY_NOT_PERMITTED", "agent.governance.policy")])

  runExtensions(pendingExtensions, bindings)
  AgentOptions(
    model: model,
    tools: tools,
    maxSteps: steps,
    policy: policy,
    allowedTools: allowed,
    requirePolicy: policyMode == "required",
    requireToolScope: allowed.len > 0
  )
