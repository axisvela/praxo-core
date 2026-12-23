import std/json
import std/os
import std/strutils

import praxo/agent
import praxo/errors
import praxo/models
import praxo/experimental/portable_shared_config
import praxo/experimental/portable_shared_validation

proc proposalRoot(): string =
  var directory = currentSourcePath().parentDir
  while true:
    let candidate = directory / "spec" / "proposals" / "portable-config"
    if dirExists(candidate):
      return candidate
    let parent = directory.parentDir
    if parent == directory:
      break
    directory = parent
  currentSourcePath().parentDir.parentDir.parentDir.parentDir /
    "spec" / "proposals" / "portable-config"

proc expectLoadError(text: string; bindings: SharedBindings; code: string) =
  try:
    discard load(text, bindings)
    assert false, "expected " & code
  except PortableSharedError as error:
    var found = false
    for diagnostic in error.diagnostics:
      if diagnostic.code == code:
        found = true
    assert found, "expected " & code & " got " & error.diagnostics[0].code

proc testFixtureManifest() =
  let root = proposalRoot()
  for manifestName in ["manifest.json", "mcp-manifest.json"]:
    let manifest = parseFile(root / "fixtures" / manifestName)
    for entry in manifest["cases"].items:
      let file = entry["file"].getStr
      let text = readFile(root / file)
      let allowNoPolicy = entry.hasKey("hostAllowNoPolicy") and
        entry["hostAllowNoPolicy"].getBool
      let diagnostics = validateText(text, allowNoPolicy)
      if entry["valid"].getBool:
        assert diagnostics.len == 0,
          file & " should be valid, got " & diagnostics[0].code
      else:
        assert diagnostics.len > 0, file & " should be invalid"
        for expected in entry["expect"].items:
          let stage = expected["stage"].getStr
          let code = expected["code"].getStr
          var found = false
          for diagnostic in diagnostics:
            if diagnostic.stage == stage and diagnostic.code == code:
              found = true
          assert found, file & " missing " & stage & "/" & code &
            ", got " & diagnostics[0].stage & "/" & diagnostics[0].code

proc testLoadAndRun() =
  let text = readFile(proposalRoot() / "example.catalog-read.json")
  var calls = 0
  let toolCall = newToolCall("call-1", "catalog.lookup", %*{"id": "x"})
  let model = scriptedModel(@[
    newResponse(newMessageAssistant("", @[toolCall])),
    newResponse(newMessageAssistant("done"))
  ])
  let allowPolicy: Policy = proc(action: Action): Decision = newDecision(true)
  let bindings = SharedBindings(
    model: proc(adapter, name: string): Model = model,
    tool: proc(name, binding: string): Tool =
      newTool(name, "lookup", proc(arguments: JsonNode): JsonNode =
        inc calls
        %*{"ok": true}),
    policy: proc(binding: string): Policy = allowPolicy,
    capabilities: @["final-tool-reauthorization"]
  )
  let options = load(text, bindings)
  assert options.maxSteps == 8
  assert options.allowedTools == @["catalog.lookup"]
  let result = runAgent(options, newSession("s"), "go")
  assert result.output == "done"
  assert calls == 1

proc testPolicyDenialDoesNotCallTool() =
  let text = readFile(proposalRoot() / "example.catalog-read.json")
  var calls = 0
  let toolCall = newToolCall("call-1", "catalog.lookup", %*{"id": "x"})
  let model = scriptedModel(@[newResponse(newMessageAssistant("", @[toolCall]))])
  let denyPolicy: Policy = proc(action: Action): Decision = newDecision(false, "denied")
  let bindings = SharedBindings(
    model: proc(adapter, name: string): Model = model,
    tool: proc(name, binding: string): Tool =
      newTool(name, "lookup", proc(arguments: JsonNode): JsonNode =
        inc calls
        %*{"ok": true}),
    policy: proc(binding: string): Policy = denyPolicy,
    capabilities: @["final-tool-reauthorization"]
  )
  let options = load(text, bindings)
  try:
    discard runAgent(options, newSession("s"), "go")
    assert false, "expected policy denial"
  except PraxoError as error:
    assert errorCode(error) == "AGENT_POLICY_DENIED"
  assert calls == 0

proc testInvalidDoesNotBind() =
  let text = readFile(proposalRoot() / "semantics" / "named-undeclared-tool.json")
  var modelCalls = 0
  let bindings = SharedBindings(
    model: proc(adapter, name: string): Model =
      inc modelCalls
      staticModel("unused"),
    policy: proc(binding: string): Policy =
      proc(action: Action): Decision = newDecision(true)
  )
  expectLoadError(text, bindings, "CONFIG_SCOPE_UNKNOWN_TOOL")
  assert modelCalls == 0

proc testContractAndCeiling() =
  let text = readFile(proposalRoot() / "example.catalog-read.json")
  let unsupported = text.replace("0.3.0", "9.9.9")
  expectLoadError(unsupported, SharedBindings(), "CONFIG_CONTRACT_UNSUPPORTED")
  let noLimits = readFile(proposalRoot() / "valid" / "all-registered.json")
  try:
    discard load(noLimits, SharedBindings(),
      SharedLoadOptions(maxStepsCeiling: 4))
    assert false, "expected ceiling rejection"
  except PortableSharedError as error:
    assert error.diagnostics[0].code == "CONFIG_MAX_STEPS_CEILING"

proc testInputBounds() =
  let oversized = repeat(" ", SharedMaxInputBytes + 1)
  let large = validateText(oversized)
  assert large.len == 1 and large[0].code == "CONFIG_INPUT_TOO_LARGE"
  let deep = repeat("[", SharedMaxDepth + 1) & repeat("]", SharedMaxDepth + 1)
  let nested = validateText(deep)
  assert nested.len == 1 and nested[0].code == "CONFIG_INPUT_TOO_DEEP"

proc testModelHintsForwarded() =
  let text = readFile(proposalRoot() / "example.catalog-read.json")
  let model = staticModel("unused")
  var captured = ModelHints()
  var used = false
  let bindings = SharedBindings(
    model: proc(adapter, name: string): Model = model,
    modelWithHints: proc(adapter, name: string; hints: ModelHints): Model =
      captured = hints
      used = true
      model,
    tool: proc(name, binding: string): Tool =
      newTool(name, "lookup", proc(arguments: JsonNode): JsonNode = %*{"ok": true}),
    policy: proc(binding: string): Policy =
      proc(action: Action): Decision = newDecision(true),
    capabilities: @["final-tool-reauthorization"]
  )
  discard load(text, bindings)
  assert used, "modelWithHints should be used"
  assert captured.baseUrl == "https://models.example.com/v1"
  assert captured.credentialEnv == "PRAXO_API_KEY"
  assert captured.timeoutMs == 30000

proc testExtensionInstallerOrder() =
  let text = readFile(proposalRoot() / "valid" / "with-extensions.json")
  let model = staticModel("unused")
  var events: seq[string] = @[]
  let bindings = SharedBindings(
    model: proc(adapter, name: string): Model = model,
    policy: proc(binding: string): Policy =
      proc(action: Action): Decision = newDecision(true),
    extensionPlan: proc(id: string; config: JsonNode): ExtensionPlan =
      events.add("plan:" & id)
      ExtensionPlan(id: id, version: "1.0.0", digest: "sha256:test"),
    extensionInstall: proc(plan: ExtensionPlan): bool =
      events.add("install:" & plan.id)
      true,
    extensionActivate: proc(plan: ExtensionPlan): bool =
      events.add("activate:" & plan.id)
      true
  )
  discard load(text, bindings)
  assert events == @[
    "plan:middleware.pii-redaction.v1",
    "plan:memory.vector.v1",
    "install:middleware.pii-redaction.v1",
    "activate:middleware.pii-redaction.v1",
    "install:memory.vector.v1",
    "activate:memory.vector.v1"
  ]

proc testExtensionRequiredOptional() =
  let text = readFile(proposalRoot() / "valid" / "with-extensions.json")
  let model = staticModel("unused")
  var requiredEvents: seq[string] = @[]
  let failRequired = SharedBindings(
    model: proc(adapter, name: string): Model = model,
    policy: proc(binding: string): Policy =
      proc(action: Action): Decision = newDecision(true),
    extensionPlan: proc(id: string; config: JsonNode): ExtensionPlan =
      if id == "middleware.pii-redaction.v1":
        raise newException(CatchableError, "plan failed")
      requiredEvents.add("plan:" & id)
      ExtensionPlan(id: id),
    extensionInstall: proc(plan: ExtensionPlan): bool = true,
    extensionActivate: proc(plan: ExtensionPlan): bool = true
  )
  expectLoadError(text, failRequired, "CONFIG_EXTENSION_UNSUPPORTED")

  var optionalEvents: seq[string] = @[]
  let failOptional = SharedBindings(
    model: proc(adapter, name: string): Model = model,
    policy: proc(binding: string): Policy =
      proc(action: Action): Decision = newDecision(true),
    extensionPlan: proc(id: string; config: JsonNode): ExtensionPlan =
      if id == "memory.vector.v1":
        raise newException(CatchableError, "plan failed")
      ExtensionPlan(id: id),
    extensionInstall: proc(plan: ExtensionPlan): bool =
      optionalEvents.add("install:" & plan.id)
      true,
    extensionActivate: proc(plan: ExtensionPlan): bool =
      optionalEvents.add("activate:" & plan.id)
      true
  )
  discard load(text, failOptional)
  assert optionalEvents == @[
    "install:middleware.pii-redaction.v1",
    "activate:middleware.pii-redaction.v1"
  ]

  var cleanupEvents: seq[string] = @[]
  let failing = SharedBindings(
    model: proc(adapter, name: string): Model = model,
    policy: proc(binding: string): Policy =
      proc(action: Action): Decision = newDecision(true),
    extensionPlan: proc(id: string; config: JsonNode): ExtensionPlan =
      ExtensionPlan(id: id, version: "1.0.0", digest: "sha256:test"),
    extensionInstall: proc(plan: ExtensionPlan): bool =
      plan.id != "memory.vector.v1",
    extensionActivate: proc(plan: ExtensionPlan): bool = true,
    extensionCleanup: proc(plan: ExtensionPlan): bool =
      cleanupEvents.add("cleanup:" & plan.id)
      true
  )
  expectLoadError(text, failing, "CONFIG_EXTENSION_UNRESOLVED")
  assert "cleanup:middleware.pii-redaction.v1" in cleanupEvents

  var resolved: seq[string] = @[]
  let fallback = SharedBindings(
    model: proc(adapter, name: string): Model = model,
    policy: proc(binding: string): Policy =
      proc(action: Action): Decision = newDecision(true),
    extensions: @["middleware.pii-redaction.v1", "memory.vector.v1"],
    extension: proc(id: string; config: JsonNode): bool =
      resolved.add(id)
      true
  )
  discard load(text, fallback)
  assert resolved == @["middleware.pii-redaction.v1", "memory.vector.v1"]

proc testMcpBinding() =
  let text = readFile(proposalRoot() / "valid" / "with-mcp-servers.json")
  let model = staticModel("unused")
  let allowPolicy: Policy = proc(action: Action): Decision = newDecision(true)
  let missing = SharedBindings(
    model: proc(adapter, name: string): Model = model,
    tool: proc(name, binding: string): Tool =
      newTool(name, "lookup", proc(arguments: JsonNode): JsonNode = %*{"ok": true}),
    policy: proc(binding: string): Policy = allowPolicy,
    capabilities: @["final-tool-reauthorization"]
  )
  expectLoadError(text, missing, "CONFIG_BINDING_UNRESOLVED")
  var matched = false
  let resolved = SharedBindings(
    model: proc(adapter, name: string): Model = model,
    tool: proc(name, binding: string): Tool =
      newTool(name, "lookup", proc(arguments: JsonNode): JsonNode = %*{"ok": true}),
    policy: proc(binding: string): Policy = allowPolicy,
    capabilities: @["final-tool-reauthorization"],
    mcpServer: proc(id, binding: string): MCPServerBinding =
      if id == "calendar.calendar-read.v1" and binding == "calendar.remote.v1":
        matched = true
        MCPServerBinding(id: id, binding: binding,
          capabilities: @["tools.list", "tools.call"])
      else:
        nil
  )
  discard load(text, resolved)
  assert matched, "MCP binding factory should be called"

proc testPortableSharedConfig*() =
  testFixtureManifest()
  testMcpBinding()
  testLoadAndRun()
  testPolicyDenialDoesNotCallTool()
  testInvalidDoesNotBind()
  testContractAndCeiling()
  testInputBounds()
  testModelHintsForwarded()
  testExtensionInstallerOrder()
  testExtensionRequiredOptional()
