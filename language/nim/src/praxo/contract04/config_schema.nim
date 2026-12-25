import std/[json, sets, strutils]

type
  Diagnostic04* = object
    stage*: string
    code*: string
    path*: string
    message*: string

  Config04Error* = object of CatchableError
    diagnostics*: seq[Diagnostic04]
    cleanupDiagnostics*: seq[Diagnostic04]

const
  SupportedContract04* = "0.4.0"
  LegacyContract04* = "0.3.0"
  MaxPortableInt04* = 2147483647

proc raiseConfig04*(diagnostics: seq[Diagnostic04]) {.noreturn.} =
  var err = newException(Config04Error, "portable config 0.4.0 rejected")
  err.diagnostics = diagnostics
  if diagnostics.len > 0:
    err.msg = diagnostics[0].stage & "/" & diagnostics[0].code & " " &
      diagnostics[0].path
  raise err

proc primaryCode04*(error: ref Config04Error): string =
  if error.isNil or error.diagnostics.len == 0:
    return ""
  return error.diagnostics[0].code

proc diag04*(stage, code, path, message: string): Diagnostic04 =
  Diagnostic04(stage: stage, code: code, path: path, message: message)

proc fieldAt04*(node: JsonNode, key: string): JsonNode =
  if not node.isNil and node.kind == JObject and node.hasKey(key):
    return node[key]
  return nil

proc strAt04*(node: JsonNode, key: string): string =
  let value = fieldAt04(node, key)
  if not value.isNil and value.kind == JString:
    return value.getStr()
  return ""

proc isNonEmptyStr(value: JsonNode): bool =
  not value.isNil and value.kind == JString and value.getStr().len > 0

proc isPortableInt(value: JsonNode, minimum: int): bool =
  if value.isNil or value.kind != JInt:
    return false
  let v = value.getInt()
  return v >= minimum and v <= MaxPortableInt04

proc isSemverText(text: string): bool =
  let parts = text.split('.')
  if parts.len != 3:
    return false
  for part in parts:
    if part.len == 0:
      return false
    for ch in part:
      if ch < '0' or ch > '9':
        return false
  true

proc validSegments(text: string, minDots: int, firstLower: bool): bool =
  let parts = text.split('.')
  if parts.len < minDots + 1 or parts.len < 2:
    return false
  for index, part in parts:
    if part.len == 0:
      return false
    if index < parts.len - 1:
      if firstLower and index == 0:
        if part[0] < 'a' or part[0] > 'z':
          return false
      elif part[0] notin {'a'..'z', '0'..'9'}:
        return false
      for ch in part:
        if ch notin {'a'..'z', '0'..'9', '-'}:
          return false
  let last = parts[^1]
  if last.len < 2 or last[0] != 'v':
    return false
  for i in 1 ..< last.len:
    if last[i] < '0' or last[i] > '9':
      return false
  true

proc isMcpIdText(text: string): bool =
  validSegments(text, 0, true)

proc isExtensionIdText(text: string): bool =
  validSegments(text, 1, true)

proc isEnvNameText(text: string): bool =
  if text.len == 0 or text[0] notin {'A'..'Z', 'a'..'z', '_'}:
    return false
  for ch in text:
    if ch notin {'A'..'Z', 'a'..'z', '0'..'9', '_'}:
      return false
  true

proc isRequirementText(text: string): bool =
  if text.len == 0 or text[0] notin {'a'..'z', '0'..'9'}:
    return false
  for ch in text:
    if ch notin {'a'..'z', '0'..'9', '.', '-'}:
      return false
  true

proc isHttpUriText(text: string): bool =
  var rest = ""
  if text.startsWith("https://"):
    rest = text[8 .. ^1]
  elif text.startsWith("http://"):
    rest = text[7 .. ^1]
  else:
    return false
  if rest.len == 0:
    return false
  for ch in rest:
    if ord(ch) <= 32 or ch == '\\':
      return false
  var hostPart = rest
  let slash = hostPart.find('/')
  if slash >= 0:
    hostPart = hostPart[0 ..< slash]
  hostPart.len > 0

proc onlyAllowed04(node: JsonNode, allowed, required: openArray[string],
                   path: string, outDiags: var seq[Diagnostic04]) =
  if node.isNil or node.kind != JObject:
    return
  for key in required:
    if not node.hasKey(key):
      outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", path, "missing " & key))
  for key, _ in node.pairs:
    if key notin allowed:
      outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", path, "unknown field " & key))

proc uniqueStrings04(node: JsonNode): bool =
  if node.isNil or node.kind != JArray:
    return false
  var seen = initHashSet[string]()
  for item in node.items:
    if item.kind != JString:
      return false
    let s = item.getStr()
    if s in seen:
      return false
    seen.incl(s)
  true

proc checkCredentials04(node: JsonNode, outDiags: var seq[Diagnostic04]) =
  if node.isNil or node.kind != JObject:
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.model.credentials", "credentials must be an object"))
    return
  onlyAllowed04(node, ["apiKeyEnv"], ["apiKeyEnv"], "agent.model.credentials", outDiags)
  if not isEnvNameText(strAt04(node, "apiKeyEnv")):
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.model.credentials.apiKeyEnv", "invalid apiKeyEnv"))

proc checkModel04(node: JsonNode, outDiags: var seq[Diagnostic04]) =
  if node.isNil or node.kind != JObject:
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.model", "model must be an object"))
    return
  onlyAllowed04(node, ["adapter", "model", "baseUrl", "credentials", "timeoutMs"],
    ["adapter", "model"], "agent.model", outDiags)
  if not isNonEmptyStr(fieldAt04(node, "adapter")):
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.model.adapter", "adapter required"))
  if not isNonEmptyStr(fieldAt04(node, "model")):
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.model.model", "model required"))
  if node.hasKey("baseUrl") and not isHttpUriText(strAt04(node, "baseUrl")):
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.model.baseUrl", "baseUrl must be HTTP(S) URI"))
  if node.hasKey("credentials"):
    checkCredentials04(node["credentials"], outDiags)
  if node.hasKey("timeoutMs") and not isPortableInt(node["timeoutMs"], 1):
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.model.timeoutMs", "timeoutMs out of range"))

proc checkPolicy04(node: JsonNode, outDiags: var seq[Diagnostic04]) =
  if node.isNil or node.kind != JObject:
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.governance.policy", "policy must be an object"))
    return
  onlyAllowed04(node, ["mode", "binding"], ["mode"], "agent.governance.policy", outDiags)
  let mode = strAt04(node, "mode")
  if mode notin ["required", "none"]:
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.governance.policy.mode", "unsupported policy mode"))
  if node.hasKey("binding") and not isNonEmptyStr(node["binding"]):
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.governance.policy.binding", "binding must be non-empty"))
  if mode == "required" and not node.hasKey("binding"):
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.governance.policy.binding", "required policy needs binding"))
  if mode == "none" and node.hasKey("binding"):
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.governance.policy.binding", "binding not permitted for none"))

proc checkToolScope04(node: JsonNode, outDiags: var seq[Diagnostic04]) =
  if node.isNil or node.kind != JObject:
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.governance.toolScope", "toolScope must be an object"))
    return
  onlyAllowed04(node, ["mode", "names"], ["mode"], "agent.governance.toolScope", outDiags)
  let mode = strAt04(node, "mode")
  if mode notin ["none", "named", "all-registered"]:
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.governance.toolScope.mode", "unsupported tool scope mode"))
  if node.hasKey("names"):
    let names = node["names"]
    if not uniqueStrings04(names) or names.len == 0:
      outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.governance.toolScope.names", "names invalid"))
    else:
      for item in names.items:
        if not isNonEmptyStr(item):
          outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.governance.toolScope.names", "name must be non-empty"))
          break
  if mode == "named" and not node.hasKey("names"):
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.governance.toolScope.names", "named scope requires names"))
  if mode != "named" and node.hasKey("names"):
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.governance.toolScope.names", "names not permitted"))

proc checkGovernance04(node: JsonNode, outDiags: var seq[Diagnostic04]) =
  if node.isNil or node.kind != JObject:
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.governance", "governance must be an object"))
    return
  onlyAllowed04(node, ["policy", "toolScope"], ["toolScope"], "agent.governance", outDiags)
  if node.hasKey("policy"):
    checkPolicy04(node["policy"], outDiags)
  if node.hasKey("toolScope"):
    checkToolScope04(node["toolScope"], outDiags)

proc checkTools04(node: JsonNode, outDiags: var seq[Diagnostic04]) =
  if node.isNil or node.kind != JArray:
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.tools", "tools must be an array"))
    return
  for item in node.items:
    if item.kind != JObject:
      outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.tools", "tool entry must be object"))
      continue
    onlyAllowed04(item, ["name", "binding"], ["name", "binding"], "agent.tools", outDiags)
    if not isNonEmptyStr(fieldAt04(item, "name")) or
        not isNonEmptyStr(fieldAt04(item, "binding")):
      outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.tools", "tool name/binding must be non-empty"))

proc checkLimits04(node: JsonNode, outDiags: var seq[Diagnostic04]) =
  if node.isNil or node.kind != JObject:
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.limits", "limits must be an object"))
    return
  onlyAllowed04(node, ["maxSteps"], [], "agent.limits", outDiags)
  if node.hasKey("maxSteps") and not isPortableInt(node["maxSteps"], 1):
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.limits.maxSteps", "maxSteps out of range"))

proc checkRequirements04(node: JsonNode, outDiags: var seq[Diagnostic04]) =
  if node.isNil or node.kind != JArray:
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.requirements", "requirements must be an array"))
    return
  if not uniqueStrings04(node):
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.requirements", "requirements must be unique strings"))
  for item in node.items:
    if item.kind != JString or not isRequirementText(item.getStr()):
      outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent.requirements", "invalid capability identifier"))
      break

proc checkAgent04(node: JsonNode, outDiags: var seq[Diagnostic04]) =
  if node.isNil or node.kind != JObject:
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "agent", "agent must be an object"))
    return
  onlyAllowed04(node, ["model", "governance", "tools", "limits", "requirements"],
    ["model", "governance"], "agent", outDiags)
  if node.hasKey("model"):
    checkModel04(node["model"], outDiags)
  if node.hasKey("governance"):
    checkGovernance04(node["governance"], outDiags)
  if node.hasKey("tools"):
    checkTools04(node["tools"], outDiags)
  if node.hasKey("limits"):
    checkLimits04(node["limits"], outDiags)
  if node.hasKey("requirements"):
    checkRequirements04(node["requirements"], outDiags)

proc checkExtensions04(node: JsonNode, outDiags: var seq[Diagnostic04]) =
  if node.isNil or node.kind != JArray:
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "extensions", "extensions must be an array"))
    return
  for item in node.items:
    if item.kind != JObject:
      outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "extensions", "extension entry must be object"))
      continue
    onlyAllowed04(item, ["id", "required", "config"], ["id"], "extensions", outDiags)
    if not isExtensionIdText(strAt04(item, "id")):
      outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "extensions.id", "invalid extension id"))
    if item.hasKey("required") and item["required"].kind != JBool:
      outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "extensions.required", "required must be boolean"))
    if item.hasKey("config") and item["config"].kind != JObject:
      outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "extensions.config", "config must be object"))

proc checkMcpServers04(node: JsonNode, outDiags: var seq[Diagnostic04]) =
  if node.isNil or node.kind != JArray:
    outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "mcpServers", "mcpServers must be an array"))
    return
  for item in node.items:
    if item.kind != JObject:
      outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "mcpServers", "mcp entry must be object"))
      continue
    onlyAllowed04(item, ["id", "transport", "required", "capabilities", "binding"],
      ["id", "transport", "binding"], "mcpServers", outDiags)
    if not isMcpIdText(strAt04(item, "id")):
      outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "mcpServers.id", "invalid mcp id"))
    if strAt04(item, "transport") != "host-bound":
      outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "mcpServers.transport", "transport must be host-bound"))
    if item.hasKey("required") and item["required"].kind != JBool:
      outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "mcpServers.required", "required must be boolean"))
    if not isNonEmptyStr(fieldAt04(item, "binding")):
      outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "mcpServers.binding", "binding must be non-empty"))
    if item.hasKey("capabilities"):
      let caps = item["capabilities"]
      var valid = uniqueStrings04(caps)
      if valid:
        for cap in caps.items:
          if cap.getStr() notin ["tools.list", "tools.call", "tools.read"]:
            valid = false
            break
      if not valid:
        outDiags.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "mcpServers.capabilities", "invalid capabilities"))

proc schemaDiagnostics04*(document: JsonNode): seq[Diagnostic04] =
  result = @[]
  if document.isNil or document.kind != JObject:
    result.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "", "document must be object"))
    return
  onlyAllowed04(document, ["apiVersion", "contractVersion", "agent", "extensions", "mcpServers"],
    ["apiVersion", "contractVersion", "agent"], "", result)
  if strAt04(document, "apiVersion") != "praxo.config/v1":
    result.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "apiVersion", "unsupported apiVersion"))
  if not isSemverText(strAt04(document, "contractVersion")):
    result.add(diag04("schema", "CONFIG_SCHEMA_INVALID", "contractVersion", "contractVersion must be semver"))
  if document.hasKey("agent"):
    checkAgent04(document["agent"], result)
  if document.hasKey("extensions"):
    checkExtensions04(document["extensions"], result)
  if document.hasKey("mcpServers"):
    checkMcpServers04(document["mcpServers"], result)
