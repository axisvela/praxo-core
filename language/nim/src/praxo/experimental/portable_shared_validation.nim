import std/json
import std/sets
import std/strutils
import std/unicode

type
  Diagnostic* = object
    stage*: string
    code*: string
    path*: string

  ParsedDocument* = object
    root*: JsonNode
    diagnostics*: seq[Diagnostic]

const
  SharedApiVersion* = "praxo.config/v1"
  SharedContractVersion* = "0.3.0"
  SharedDefaultMaxSteps* = 8
  SharedMaxInputBytes* = 1_048_576
  SharedMaxDepth* = 64

proc diag(stage, code, path: string): Diagnostic =
  Diagnostic(stage: stage, code: code, path: path)

proc add(diagnostics: var seq[Diagnostic]; stage, code, path: string) =
  diagnostics.add(diag(stage, code, path))

proc onlyKeys(node: JsonNode; allowed: openArray[string]): bool =
  if node.kind != JObject:
    return false
  for key, value in node:
    if key notin allowed:
      return false
  true

proc textAt*(node: JsonNode; key: string): string =
  if node.kind == JObject and node.hasKey(key) and node[key].kind == JString:
    return node[key].getStr
  ""

proc intAt*(node: JsonNode; key: string): int64 =
  if node.kind == JObject and node.hasKey(key) and node[key].kind == JInt:
    return node[key].getInt
  -1

proc validEnvName(text: string): bool =
  if text.len == 0 or text[0] notin {'A'..'Z', 'a'..'z', '_'}:
    return false
  for ch in text:
    if ch notin {'A'..'Z', 'a'..'z', '0'..'9', '_'}:
      return false
  true

proc validRequirement(text: string): bool =
  if text.len == 0 or text[0] notin {'a'..'z', '0'..'9'}:
    return false
  for ch in text:
    if ch notin {'a'..'z', '0'..'9', '.', '-'}:
      return false
  true

proc hasAt(text, prefix: string; index: int): bool =
  if index < 0 or index + prefix.len > text.len:
    return false
  for offset in 0 ..< prefix.len:
    if text[index + offset] != prefix[offset]:
      return false
  true

proc isSemver(text: string): bool =
  let parts = text.split('.')
  if parts.len != 3:
    return false
  for part in parts:
    if part.len == 0:
      return false
    for ch in part:
      if ch notin {'0'..'9'}:
        return false
  true

proc isBindingText(text: string): bool =
  if text.len == 0:
    return false
  if text.contains("://") or text.startsWith("/") or text.startsWith("."):
    return false
  true

proc extensionId(text: string): bool =
  let parts = text.split('.')
  if parts.len < 2 or not text.endsWith(".v" & parts[^1][1..^1]):
    return false
  if parts[^1].len < 2 or parts[^1][0] != 'v':
    return false
  for ch in parts[^1][1..^1]:
    if ch notin {'0'..'9'}:
      return false
  for index in 0 ..< parts.len - 1:
    let part = parts[index]
    if part.len == 0:
      return false
    if index == 0 and part[0] notin {'a'..'z'}:
      return false
    for ch in part:
      if ch notin {'a'..'z', '0'..'9', '-'}:
        return false
  true

proc scanStringEnd(text: string; start: int): int =
  var index = start + 1
  while index < text.len:
    if text[index] == '\\':
      if index + 1 >= text.len:
        return -1
      index += 2
    elif text[index] == '"':
      return index + 1
    else:
      inc index
  -1

proc jsonEnd(text: string; start: int): int =
  var index = start
  while index < text.len and text[index] in {' ', '\t', '\n', '\r'}:
    inc index
  if index >= text.len:
    return -1
  if text[index] == '"':
    return scanStringEnd(text, index)
  if text[index] in {'{', '['}:
    var depth = 0
    while index < text.len:
      let ch = text[index]
      if ch == '"':
        index = scanStringEnd(text, index)
        if index < 0:
          return -1
        continue
      if ch in {'{', '['}:
        inc depth
      elif ch in {'}', ']'}:
        dec depth
        if depth == 0:
          return index + 1
      inc index
    return -1
  while index < text.len and text[index] notin {' ', '\t', '\n', '\r', ',', ']', '}'}:
    inc index
  index

proc preScan(text: string): Diagnostic =
  if text.len > SharedMaxInputBytes:
    return diag("parse", "CONFIG_INPUT_TOO_LARGE", "config")
  if validateUtf8(text) != -1:
    return diag("parse", "CONFIG_JSON_INVALID_UTF8", "config")
  let endIndex = jsonEnd(text, 0)
  if endIndex >= 0:
    var rest = endIndex
    while rest < text.len and text[rest] in {' ', '\t', '\n', '\r'}:
      inc rest
    if rest < text.len:
      return diag("parse", "CONFIG_JSON_TRAILING", "config")
  var objects: seq[HashSet[string]] = @[]
  var depth = 0
  var index = 0
  while index < text.len:
    let ch = text[index]
    if ch == '"':
      let next = scanStringEnd(text, index)
      if next < 0:
        return diag("parse", "CONFIG_JSON_INVALID", "config")
      if objects.len > 0:
        var after = next
        while after < text.len and text[after] in {' ', '\t', '\n', '\r'}:
          inc after
        if after < text.len and text[after] == ':':
          let key = text[index + 1 ..< next - 1]
          if objects[^1].contains(key):
            return diag("parse", "CONFIG_JSON_DUPLICATE_KEY", "config")
          objects[^1].incl(key)
      index = next
      continue
    case ch
    of '{':
      inc depth
      if depth > SharedMaxDepth:
        return diag("parse", "CONFIG_INPUT_TOO_DEEP", "config")
      objects.add(initHashSet[string]())
    of '[':
      inc depth
      if depth > SharedMaxDepth:
        return diag("parse", "CONFIG_INPUT_TOO_DEEP", "config")
    of '}', ']':
      if depth > 0:
        dec depth
      if ch == '}' and objects.len > 0:
        discard objects.pop()
    of 'N', 'I':
      if hasAt(text, "NaN", index) or hasAt(text, "Infinity", index):
        return diag("parse", "CONFIG_JSON_INVALID", "config")
    of '-':
      if hasAt(text, "-Infinity", index):
        return diag("parse", "CONFIG_JSON_INVALID", "config")
    else:
      discard
    inc index
  diag("", "", "")

proc parseText*(text: string): ParsedDocument =
  let pre = preScan(text)
  if pre.code.len > 0:
    return ParsedDocument(diagnostics: @[pre])
  try:
    let root = parseJson(text)
    if root.kind != JObject:
      return ParsedDocument(diagnostics: @[diag("parse", "CONFIG_JSON_NOT_OBJECT", "config")])
    ParsedDocument(root: root)
  except JsonParsingError:
    ParsedDocument(diagnostics: @[diag("parse", "CONFIG_JSON_INVALID", "config")])

proc schemaInvalid(diagnostics: var seq[Diagnostic]; path: string) =
  diagnostics.add("schema", "CONFIG_SCHEMA_INVALID", path)

proc checkModel(model: JsonNode; diagnostics: var seq[Diagnostic]) =
  if not onlyKeys(model, ["adapter", "model", "baseUrl", "credentials", "timeoutMs"]):
    schemaInvalid(diagnostics, "agent.model")
    return
  if textAt(model, "adapter").len == 0 or textAt(model, "model").len == 0:
    schemaInvalid(diagnostics, "agent.model")
  if model.hasKey("baseUrl"):
    let url = textAt(model, "baseUrl")
    if not (url.startsWith("http://") or url.startsWith("https://")):
      schemaInvalid(diagnostics, "agent.model.baseUrl")
  if model.hasKey("credentials"):
    let credentials = model["credentials"]
    if credentials.kind != JObject or not onlyKeys(credentials, ["apiKeyEnv"]):
      schemaInvalid(diagnostics, "agent.model.credentials")
    elif not validEnvName(textAt(credentials, "apiKeyEnv")):
      schemaInvalid(diagnostics, "agent.model.credentials.apiKeyEnv")
  if model.hasKey("timeoutMs"):
    let timeout = intAt(model, "timeoutMs")
    if timeout < 1 or timeout > 2_147_483_647:
      schemaInvalid(diagnostics, "agent.model.timeoutMs")

proc checkPolicy(policy: JsonNode; diagnostics: var seq[Diagnostic]) =
  if not onlyKeys(policy, ["mode", "binding"]):
    schemaInvalid(diagnostics, "agent.governance.policy")
    return
  let mode = textAt(policy, "mode")
  if mode notin ["required", "none"]:
    schemaInvalid(diagnostics, "agent.governance.policy.mode")
  elif mode == "required" and textAt(policy, "binding").len == 0:
    schemaInvalid(diagnostics, "agent.governance.policy.binding")
  elif mode == "none" and policy.hasKey("binding"):
    schemaInvalid(diagnostics, "agent.governance.policy.binding")

proc checkToolScope(scope: JsonNode; diagnostics: var seq[Diagnostic]) =
  if not onlyKeys(scope, ["mode", "names"]):
    schemaInvalid(diagnostics, "agent.governance.toolScope")
    return
  let mode = textAt(scope, "mode")
  if mode notin ["none", "named", "all-registered"]:
    schemaInvalid(diagnostics, "agent.governance.toolScope.mode")
    return
  if mode == "named":
    if not scope.hasKey("names") or scope["names"].kind != JArray or scope["names"].len == 0:
      schemaInvalid(diagnostics, "agent.governance.toolScope.names")
      return
    var names = initHashSet[string]()
    for name in scope["names"].items:
      if name.kind != JString or name.getStr.len == 0 or names.contains(name.getStr):
        schemaInvalid(diagnostics, "agent.governance.toolScope.names")
        return
      names.incl(name.getStr)
  elif scope.hasKey("names"):
    schemaInvalid(diagnostics, "agent.governance.toolScope.names")

proc checkTools(tools: JsonNode; diagnostics: var seq[Diagnostic]) =
  if tools.kind != JArray:
    schemaInvalid(diagnostics, "agent.tools")
    return
  for tool in tools.items:
    if tool.kind != JObject or not onlyKeys(tool, ["name", "binding"]):
      schemaInvalid(diagnostics, "agent.tools")
      return
    if textAt(tool, "name").len == 0 or textAt(tool, "binding").len == 0:
      schemaInvalid(diagnostics, "agent.tools")
      return

proc checkLimits(limits: JsonNode; diagnostics: var seq[Diagnostic]) =
  if not onlyKeys(limits, ["maxSteps"]):
    schemaInvalid(diagnostics, "agent.limits")
    return
  if limits.hasKey("maxSteps"):
    let steps = intAt(limits, "maxSteps")
    if steps < 1 or steps > 2_147_483_647:
      schemaInvalid(diagnostics, "agent.limits.maxSteps")

proc checkExtensions(extensions: JsonNode; diagnostics: var seq[Diagnostic]) =
  if extensions.kind != JArray:
    schemaInvalid(diagnostics, "extensions")
    return
  for extension in extensions.items:
    if extension.kind != JObject or not onlyKeys(extension, ["id", "required", "config"]):
      schemaInvalid(diagnostics, "extensions")
      return
    if not extensionId(textAt(extension, "id")):
      schemaInvalid(diagnostics, "extensions[].id")
      return
    if extension.hasKey("required") and extension["required"].kind != JBool:
      schemaInvalid(diagnostics, "extensions[].required")
    if extension.hasKey("config") and extension["config"].kind != JObject:
      schemaInvalid(diagnostics, "extensions[].config")

proc checkMcpServers(servers: JsonNode; diagnostics: var seq[Diagnostic]) =
  if servers.kind != JArray:
    schemaInvalid(diagnostics, "mcpServers")
    return
  for server in servers.items:
    if server.kind != JObject or
        not onlyKeys(server, ["id", "transport", "required", "capabilities", "binding"]):
      schemaInvalid(diagnostics, "mcpServers")
      return
    if not extensionId(textAt(server, "id")):
      schemaInvalid(diagnostics, "mcpServers[].id")
      return
    if textAt(server, "transport") != "host-bound":
      schemaInvalid(diagnostics, "mcpServers[].transport")
    if server.hasKey("required") and server["required"].kind != JBool:
      schemaInvalid(diagnostics, "mcpServers[].required")
    if textAt(server, "binding").len == 0:
      schemaInvalid(diagnostics, "mcpServers[].binding")
    if server.hasKey("capabilities"):
      let capabilities = server["capabilities"]
      if capabilities.kind != JArray:
        schemaInvalid(diagnostics, "mcpServers[].capabilities")
      else:
        var seen = initHashSet[string]()
        for capability in capabilities.items:
          if capability.kind != JString or
              (capability.getStr != "tools.list" and
               capability.getStr != "tools.call" and
               capability.getStr != "tools.read") or
              seen.contains(capability.getStr):
            schemaInvalid(diagnostics, "mcpServers[].capabilities")
          else:
            seen.incl(capability.getStr)

proc schemaDocument(root: JsonNode; diagnostics: var seq[Diagnostic]) =
  if root.kind != JObject or not onlyKeys(root, ["apiVersion", "contractVersion", "agent", "extensions", "mcpServers"]):
    schemaInvalid(diagnostics, "config")
    return
  if textAt(root, "apiVersion") != SharedApiVersion:
    schemaInvalid(diagnostics, "apiVersion")
  if not isSemver(textAt(root, "contractVersion")):
    schemaInvalid(diagnostics, "contractVersion")
  if not root.hasKey("agent") or root["agent"].kind != JObject:
    schemaInvalid(diagnostics, "agent")
    return
  let agent = root["agent"]
  if not onlyKeys(agent, ["model", "governance", "tools", "limits", "requirements"]):
    schemaInvalid(diagnostics, "agent")
    return
  if not agent.hasKey("model") or agent["model"].kind != JObject:
    schemaInvalid(diagnostics, "agent.model")
  else:
    checkModel(agent["model"], diagnostics)
  if not agent.hasKey("governance") or agent["governance"].kind != JObject:
    schemaInvalid(diagnostics, "agent.governance")
  else:
    let governance = agent["governance"]
    if not onlyKeys(governance, ["policy", "toolScope"]):
      schemaInvalid(diagnostics, "agent.governance")
    else:
      if governance.hasKey("policy"):
        if governance["policy"].kind != JObject:
          schemaInvalid(diagnostics, "agent.governance.policy")
        else:
          checkPolicy(governance["policy"], diagnostics)
      if not governance.hasKey("toolScope") or governance["toolScope"].kind != JObject:
        schemaInvalid(diagnostics, "agent.governance.toolScope")
      else:
        checkToolScope(governance["toolScope"], diagnostics)
  if agent.hasKey("tools"):
    checkTools(agent["tools"], diagnostics)
  if agent.hasKey("limits"):
    if agent["limits"].kind != JObject:
      schemaInvalid(diagnostics, "agent.limits")
    else:
      checkLimits(agent["limits"], diagnostics)
  if agent.hasKey("requirements"):
    let requirements = agent["requirements"]
    if requirements.kind != JArray:
      schemaInvalid(diagnostics, "agent.requirements")
    else:
      var seen = initHashSet[string]()
      for requirement in requirements.items:
        if requirement.kind != JString or
            not validRequirement(requirement.getStr) or
            seen.contains(requirement.getStr):
          schemaInvalid(diagnostics, "agent.requirements")
        else:
          seen.incl(requirement.getStr)
  if root.hasKey("extensions"):
    checkExtensions(root["extensions"], diagnostics)
  if root.hasKey("mcpServers"):
    checkMcpServers(root["mcpServers"], diagnostics)

proc semanticsDocument(root: JsonNode; hostAllowNoPolicy: bool;
                       diagnostics: var seq[Diagnostic]) =
  if root.kind != JObject or not root.hasKey("agent") or root["agent"].kind != JObject:
    return
  let agent = root["agent"]
  if not agent.hasKey("governance") or agent["governance"].kind != JObject:
    return
  let governance = agent["governance"]
  if not governance.hasKey("policy"):
    diagnostics.add("semantics", "CONFIG_POLICY_REQUIRED", "agent.governance.policy")
  elif textAt(governance["policy"], "mode") == "none" and not hostAllowNoPolicy:
    diagnostics.add("semantics", "CONFIG_POLICY_NOT_PERMITTED", "agent.governance.policy")
  var names = initHashSet[string]()
  if agent.hasKey("tools") and agent["tools"].kind == JArray:
    for tool in agent["tools"].items:
      let name = textAt(tool, "name")
      if names.contains(name):
        diagnostics.add("semantics", "CONFIG_DUPLICATE_TOOL", "agent.tools")
      names.incl(name)
  if governance.hasKey("toolScope") and
      textAt(governance["toolScope"], "mode") == "named":
    for name in governance["toolScope"]["names"].items:
      if name.getStr notin names:
        diagnostics.add("semantics", "CONFIG_SCOPE_UNKNOWN_TOOL", "agent.governance.toolScope.names")
  var bindings: seq[string] = @[]
  if governance.hasKey("policy"):
    bindings.add(textAt(governance["policy"], "binding"))
  if agent.hasKey("tools") and agent["tools"].kind == JArray:
    for tool in agent["tools"].items:
      bindings.add(textAt(tool, "binding"))
  for binding in bindings:
    if binding.len > 0 and not isBindingText(binding):
      diagnostics.add("semantics", "CONFIG_BINDING_INVALID", "binding")
  if root.hasKey("extensions") and root["extensions"].kind == JArray:
    var identifiers = initHashSet[string]()
    for extension in root["extensions"].items:
      let identifier = textAt(extension, "id")
      if identifiers.contains(identifier):
        diagnostics.add("semantics", "CONFIG_DUPLICATE_EXTENSION", "extensions")
      identifiers.incl(identifier)
  if root.hasKey("mcpServers") and root["mcpServers"].kind == JArray:
    var identifiers = initHashSet[string]()
    var duplicate = false
    for server in root["mcpServers"].items:
      let identifier = textAt(server, "id")
      if identifiers.contains(identifier):
        duplicate = true
      else:
        identifiers.incl(identifier)
      let binding = textAt(server, "binding")
      if binding.len > 0 and not isBindingText(binding):
        diagnostics.add("semantics", "CONFIG_BINDING_INVALID", "mcpServers")
    if duplicate:
      diagnostics.add("semantics", "CONFIG_DUPLICATE_MCP_SERVER", "mcpServers")

proc validateDocument*(root: JsonNode; hostAllowNoPolicy: bool = false): seq[Diagnostic] =
  schemaDocument(root, result)
  if result.len == 0:
    semanticsDocument(root, hostAllowNoPolicy, result)

proc validateText*(text: string; hostAllowNoPolicy: bool = false): seq[Diagnostic] =
  let parsed = parseText(text)
  if parsed.diagnostics.len > 0:
    return parsed.diagnostics
  validateDocument(parsed.root, hostAllowNoPolicy)
