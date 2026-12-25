import std/[json, tables]

import ../agent
import ../models
import ./config_schema
import ./lifecycle

type
  McpAbsentError04* = object of Exception

  ModelHints04* = object
    baseUrl*: string
    credentialEnv*: string
    timeoutMs*: int
    hasTimeoutMs*: bool

  McpServerBinding04* = ref object
    id*: string
    binding*: string
    capabilities*: seq[string]

  McpPlan04* = ref object
    binding*: McpServerBinding04
    open*: OpenProc04
    close*: CloseProc04

  ExtensionPlan04* = ref object
    id*: string
    version*: string
    digest*: string

  ExtensionInstaller04* = ref object
    plan*: proc(id: string, config: JsonNode): ExtensionPlan04 {.closure.}
    verify*: proc(plan: ExtensionPlan04): bool {.closure.}
    install*: proc(plan: ExtensionPlan04): string {.closure.}
    activate*: proc(installed: string) {.closure.}
    cleanup*: proc(installed: string) {.closure.}

  Bindings04* = ref object
    model*: proc(adapter, model: string, hints: ModelHints04): Model {.closure.}
    tool*: proc(name, binding: string): Tool {.closure.}
    policy*: proc(binding: string): Policy {.closure.}
    supportsCapability*: proc(id: string): bool {.closure.}
    capabilities*: seq[string]
    mcpPlanner*: proc(id, binding: string): McpPlan04 {.closure.}
    mcpServers*: Table[string, McpPlan04]
    supportsExtension*: proc(id: string): bool {.closure.}
    extensionInstaller*: ExtensionInstaller04

  AssemblyReport04* = ref object
    extensions*: seq[string]
    skippedExtensions*: seq[string]
    mcpServers*: seq[string]
    skippedMcpServers*: seq[string]
    revision*: string

  AssembleOptions04* = object
    hostAllowNoPolicy*: bool
    allowNoPolicy*: bool
    installedContract*: string
    maxStepsCeiling*: int
    openTimeoutMs*: int
    cleanupTimeoutMs*: int
    cancel*: proc(): bool {.closure.}

  AssemblyHandle04* = ref object
    agentOptions*: AgentOptions
    report*: AssemblyReport04
    revision*: string
    definitionDigest*: string
    mcpResources*: Table[string, string]
    lifetime*: OwnedLifetime04
    closed*: bool
    closeDone*: bool
    closeDiagnostics*: seq[Diagnostic04]

proc newMcpServerBinding04*(id, binding: string,
                           capabilities: seq[string] = @[]): McpServerBinding04 =
  McpServerBinding04(id: id, binding: binding, capabilities: capabilities)

proc borrowedMcp04*(binding: McpServerBinding04): McpPlan04 =
  McpPlan04(binding: binding, open: nil, close: nil)

proc ownedMcp04*(binding: McpServerBinding04, open: OpenProc04,
                 close: CloseProc04): McpPlan04 =
  McpPlan04(binding: binding, open: open, close: close)

proc newExtensionPlan04*(id, version: string = "1.0.0",
                         digest: string = ""): ExtensionPlan04 =
  ExtensionPlan04(id: id, version: version, digest: digest)

proc isComplete04*(installer: ExtensionInstaller04): bool =
  not installer.isNil and not installer.plan.isNil and not installer.verify.isNil and
    not installer.install.isNil and not installer.activate.isNil and
    not installer.cleanup.isNil

proc raiseMcpAbsent04*(message: string = "MCP binding is absent") {.noreturn.} =
  raise newException(McpAbsentError04, message)
