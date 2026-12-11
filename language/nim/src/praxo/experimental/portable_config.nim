import std/json
import std/sets
import std/strutils

type
  PortableStatus* = enum
    psOk, psInvalidJson, psInvalidSchema, psInvalidSemantics
  PortableReport* = object
    code*: string
    path*: string
  PortableConfig* = object
    root*: JsonNode
    localId*: string
    appName*: string
    appDescription*: string
    modelId*: string
    logLevel*: string
    profileMode*: string
    profileEffort*: string
  ExtensionKnown* = proc(identifier: string): bool {.closure.}

type
  Scanner = object
    text: string
    pos: int
    objects: seq[HashSet[string]]

proc newScanner(text: string): Scanner =
  Scanner(text: text, pos: 0, objects: @[])

proc isSpaceAscii(ch: char): bool =
  ch in {' ', '\t', '\n', '\r'}

proc isAsciiAlnum(ch: char): bool =
  (ch >= '0' and ch <= '9') or (ch >= 'a' and ch <= 'z') or
    (ch >= 'A' and ch <= 'Z')

proc isAsciiDigit(ch: char): bool =
  ch >= '0' and ch <= '9'

proc isHexDigit(ch: char): bool =
  isAsciiDigit(ch) or (ch >= 'a' and ch <= 'f') or (ch >= 'A' and ch <= 'F')

proc ws(s: var Scanner) =
  while s.pos < s.text.len and isSpaceAscii(s.text[s.pos]):
    inc s.pos

proc scanString(s: var Scanner; outStr: var string): bool =
  if s.pos >= s.text.len or s.text[s.pos] != '"':
    return false
  inc s.pos
  outStr = ""
  while s.pos < s.text.len:
    let ch = s.text[s.pos]
    inc s.pos
    if ch == '"':
      return true
    if ch != '\\':
      outStr.add(ch)
      continue
    if s.pos >= s.text.len:
      return false
    let esc = s.text[s.pos]
    inc s.pos
    case esc
    of 'u':
      if s.pos + 4 > s.text.len:
        return false
      for index in 0 ..< 4:
        if not isHexDigit(s.text[s.pos + index]):
          return false
      outStr.add(s.text[s.pos ..< s.pos + 4])
      s.pos += 4
    of '"', '\\', '/', 'b', 'f', 'n', 'r', 't':
      outStr.add(esc)
    else:
      return false
  false

proc scanObject(s: var Scanner): bool
proc scanArray(s: var Scanner): bool
proc scanValue(s: var Scanner): bool

proc scanObject(s: var Scanner): bool =
  inc s.pos
  s.objects.add(initHashSet[string]())
  s.ws()
  if s.pos < s.text.len and s.text[s.pos] == '}':
    inc s.pos
    discard s.objects.pop()
    return true
  while true:
    s.ws()
    var key = ""
    if not s.scanString(key):
      return false
    if key in s.objects[^1]:
      return false
    s.objects[^1].incl(key)
    s.ws()
    if s.pos >= s.text.len or s.text[s.pos] != ':':
      return false
    inc s.pos
    if not s.scanValue():
      return false
    s.ws()
    if s.pos >= s.text.len:
      return false
    if s.text[s.pos] == ',':
      inc s.pos
      continue
    if s.text[s.pos] == '}':
      inc s.pos
      discard s.objects.pop()
      return true
    return false

proc scanArray(s: var Scanner): bool =
  inc s.pos
  s.ws()
  if s.pos < s.text.len and s.text[s.pos] == ']':
    inc s.pos
    return true
  while true:
    if not s.scanValue():
      return false
    s.ws()
    if s.pos >= s.text.len:
      return false
    if s.text[s.pos] == ',':
      inc s.pos
      continue
    if s.text[s.pos] == ']':
      inc s.pos
      return true
    return false

proc scanValue(s: var Scanner): bool =
  s.ws()
  if s.pos >= s.text.len:
    return false
  let ch = s.text[s.pos]
  if ch == '"':
    var ignored = ""
    return s.scanString(ignored)
  if ch == '{':
    return s.scanObject()
  if ch == '[':
    return s.scanArray()
  if ch == 't':
    if s.text.len - s.pos < 4 or s.text[s.pos ..< s.pos + 4] != "true":
      return false
    s.pos += 4
    return true
  if ch == 'f':
    if s.text.len - s.pos < 5 or s.text[s.pos ..< s.pos + 5] != "false":
      return false
    s.pos += 5
    return true
  if ch == 'n':
    if s.text.len - s.pos < 4 or s.text[s.pos ..< s.pos + 4] != "null":
      return false
    s.pos += 4
    return true
  let start = s.pos
  if ch == '-':
    inc s.pos
  while s.pos < s.text.len and isAsciiDigit(s.text[s.pos]):
    inc s.pos
  if s.pos < s.text.len and s.text[s.pos] == '.':
    inc s.pos
    while s.pos < s.text.len and isAsciiDigit(s.text[s.pos]):
      inc s.pos
  if s.pos < s.text.len and (s.text[s.pos] == 'e' or s.text[s.pos] == 'E'):
    inc s.pos
    if s.pos < s.text.len and (s.text[s.pos] == '+' or s.text[s.pos] == '-'):
      inc s.pos
    while s.pos < s.text.len and isAsciiDigit(s.text[s.pos]):
      inc s.pos
  s.pos > start

proc validUtf8(text: string): bool =
  var index = 0
  while index < text.len:
    let first = uint8(text[index])
    if first < 0x80'u8:
      inc index
      continue
    var extra: int
    var code: uint32
    if (first and 0xE0'u8) == 0xC0'u8:
      extra = 1
      code = uint32(first and 0x1F'u8)
    elif (first and 0xF0'u8) == 0xE0'u8:
      extra = 2
      code = uint32(first and 0x0F'u8)
    elif (first and 0xF8'u8) == 0xF0'u8:
      extra = 3
      code = uint32(first and 0x07'u8)
    else:
      return false
    inc index
    for _ in 0 ..< extra:
      if index >= text.len or (uint8(text[index]) and 0xC0'u8) != 0x80'u8:
        return false
      code = (code shl 6) or uint32(uint8(text[index]) and 0x3F'u8)
      inc index
    if extra == 1 and code < 0x80'u32:
      return false
    if extra == 2 and (code < 0x800'u32 or (code >= 0xD800'u32 and code <= 0xDFFF'u32)):
      return false
    if extra == 3 and (code < 0x10000'u32 or code > 0x10FFFF'u32):
      return false
  true

proc onlyKeys(node: JsonNode; allowed: openArray[string]): bool =
  if node.kind != JObject:
    return false
  for key, _ in node.pairs:
    if key notin allowed:
      return false
  true

proc textAt(node: JsonNode; key: string): string =
  if node.kind != JObject or not node.hasKey(key):
    return ""
  let value = node[key]
  if value.kind != JString:
    return ""
  value.getStr

proc tokenText(text: string): bool =
  text.len > 0 and not isSpaceAscii(text[0]) and not isSpaceAscii(text[^1])

proc identSegment(text: string; start, length: int): bool =
  if length <= 0:
    return false
  for index in 0 ..< length:
    let ch = text[start + index]
    if not isAsciiAlnum(ch) and ch != '_':
      return false
  true

proc idText(text: string): bool =
  var version = -1
  for index in 0 ..< text.len - 2:
    if text[index] == '.' and text[index + 1] == 'v' and
        isAsciiDigit(text[index + 2]):
      version = index
  if version <= 0:
    return false
  let dot = text.find('.')
  if dot < 0 or dot >= version:
    return false
  for index in version + 2 ..< text.len:
    if not isAsciiDigit(text[index]):
      return false
  var start = 0
  for index in 0 .. version:
    if index == version or text[index] == '.':
      if not identSegment(text, start, index - start):
        return false
      start = index + 1
  true

proc modelText(text: string): bool =
  if text.len == 0 or not isAsciiAlnum(text[0]):
    return false
  for index in 1 ..< text.len:
    let ch = text[index]
    if not isAsciiAlnum(ch) and ch notin {'.', '_', ':', '/', '-'}:
      return false
  true

proc toolText(text: string): bool =
  if text.len == 0:
    return false
  for ch in text:
    if not isAsciiAlnum(ch) and ch notin {'_', '.', ':', '-'}:
      return false
  true

proc enumText(text: string; values: openArray[string]): bool =
  text in values

proc setReport(report: var PortableReport; code, path: string) =
  report.code = code
  report.path = path

proc schemaFail(report: var PortableReport; path: string): bool =
  setReport(report, "INVALID_SCHEMA", path)
  false

proc schemaApp(root: JsonNode; report: var PortableReport): bool =
  if root.kind != JObject or not root.hasKey("app"):
    return schemaFail(report, "app")
  let app = root["app"]
  if not onlyKeys(app, ["name", "description"]):
    return schemaFail(report, "app")
  if not tokenText(textAt(app, "name")):
    return schemaFail(report, "app.name")
  if app.hasKey("description") and app["description"].kind != JString:
    return schemaFail(report, "app.description")
  true

proc schemaModel(root: JsonNode; report: var PortableReport): bool =
  if not root.hasKey("model"):
    return schemaFail(report, "model")
  let model = root["model"]
  if not onlyKeys(model, ["id", "params"]):
    return schemaFail(report, "model")
  if not modelText(textAt(model, "id")):
    return schemaFail(report, "model.id")
  if model.hasKey("params"):
    let params = model["params"]
    if params.kind != JObject:
      return schemaFail(report, "model.params")
    for _, value in params.pairs:
      if value.kind notin {JInt, JFloat, JBool, JString}:
        return schemaFail(report, "model.params")
  true

proc schemaTools(root: JsonNode; report: var PortableReport): bool =
  if not root.hasKey("tools"):
    return true
  let tools = root["tools"]
  if tools.kind != JArray:
    return schemaFail(report, "tools")
  for tool in tools.items:
    if tool.kind != JObject or not onlyKeys(tool, ["name", "description", "inputSchema", "approval"]):
      return schemaFail(report, "tools")
    if not toolText(textAt(tool, "name")):
      return schemaFail(report, "tools[].name")
    if tool.hasKey("description") and tool["description"].kind != JString:
      return schemaFail(report, "tools[].description")
    if tool.hasKey("inputSchema"):
      let schema = tool["inputSchema"]
      if schema.kind notin {JObject, JArray, JBool}:
        return schemaFail(report, "tools[].inputSchema")
    if tool.hasKey("approval") and tool["approval"].kind != JObject:
      return schemaFail(report, "tools[].approval")
  true

proc schemaMcp(root: JsonNode; report: var PortableReport): bool =
  if not root.hasKey("mcp_servers"):
    return true
  let servers = root["mcp_servers"]
  if servers.kind != JObject:
    return schemaFail(report, "mcp_servers")
  for _, entry in servers.pairs:
    if entry.kind != JObject or not onlyKeys(entry, ["ref", "transport"]):
      return schemaFail(report, "mcp_servers")
    if not tokenText(textAt(entry, "ref")):
      return schemaFail(report, "mcp_servers[].ref")
    if entry.hasKey("transport"):
      let transport = entry["transport"]
      if transport.kind != JString or not enumText(transport.getStr, ["stdio", "http", "sse"]):
        return schemaFail(report, "mcp_servers[].transport")
  true

proc schemaPolicy(root: JsonNode; report: var PortableReport): bool =
  if not root.hasKey("policy"):
    return true
  let policy = root["policy"]
  if not onlyKeys(policy, ["file"]):
    return schemaFail(report, "policy")
  if policy.hasKey("file") and policy["file"].kind != JString:
    return schemaFail(report, "policy.file")
  true

proc schemaObservability(root: JsonNode; report: var PortableReport): bool =
  if not root.hasKey("observability"):
    return true
  let observability = root["observability"]
  if not onlyKeys(observability, ["log_level"]):
    return schemaFail(report, "observability")
  if observability.hasKey("log_level"):
    let level = observability["log_level"]
    if level.kind != JString or not enumText(level.getStr, ["debug", "info", "warn", "error"]):
      return schemaFail(report, "observability.log_level")
  true

proc schemaProfile(root: JsonNode; report: var PortableReport): bool =
  if not root.hasKey("profile"):
    return true
  let profile = root["profile"]
  if not onlyKeys(profile, ["mode", "effort"]):
    return schemaFail(report, "profile")
  if profile.hasKey("mode"):
    let mode = profile["mode"]
    if mode.kind != JString or not enumText(mode.getStr, ["neutral", "react", "reflexion"]):
      return schemaFail(report, "profile.mode")
  if profile.hasKey("effort"):
    let effort = profile["effort"]
    if effort.kind != JString or not enumText(effort.getStr, ["low", "medium", "high"]):
      return schemaFail(report, "profile.effort")
  true

proc schemaExtensions(root: JsonNode; report: var PortableReport): bool =
  if not root.hasKey("extensions"):
    return true
  let extensions = root["extensions"]
  if extensions.kind != JArray:
    return schemaFail(report, "extensions")
  for extension in extensions.items:
    if extension.kind != JObject or not onlyKeys(extension, ["id", "required", "config"]):
      return schemaFail(report, "extensions")
    if not idText(textAt(extension, "id")):
      return schemaFail(report, "extensions[].id")
    if extension.hasKey("required") and extension["required"].kind != JBool:
      return schemaFail(report, "extensions[].required")
  true

proc schemaRoot(root: JsonNode; report: var PortableReport): bool =
  if root.kind != JObject or not onlyKeys(root, [
      "localId", "core_config_version", "app", "model", "tools", "policy",
      "mcp_servers", "observability", "extensions", "profile"]):
    return schemaFail(report, "config")
  if not tokenText(textAt(root, "localId")):
    return schemaFail(report, "localId")
  if textAt(root, "core_config_version") != "1.0":
    return schemaFail(report, "core_config_version")
  if not schemaApp(root, report):
    return false
  if not schemaModel(root, report):
    return false
  if not schemaTools(root, report):
    return false
  if not schemaMcp(root, report):
    return false
  if not schemaPolicy(root, report):
    return false
  if not schemaObservability(root, report):
    return false
  if not schemaProfile(root, report):
    return false
  schemaExtensions(root, report)

proc semanticsTools(root: JsonNode; report: var PortableReport): bool =
  if not root.hasKey("tools"):
    return true
  var names = initHashSet[string]()
  for tool in root["tools"].items:
    let name = textAt(tool, "name")
    if name in names:
      return schemaFail(report, "tools[].name")
    names.incl(name)
  true

proc semanticsIdentity(root: JsonNode; report: var PortableReport): bool =
  if root.hasKey("app") and textAt(root["app"], "name") == textAt(root, "localId"):
    setReport(report, "INVALID_SEMANTICS", "app.name")
    return false
  true

proc semanticsExtensions(root: JsonNode; known: ExtensionKnown;
                         report: var PortableReport): bool =
  if not root.hasKey("extensions"):
    return true
  var identifiers = initHashSet[string]()
  for extension in root["extensions"].items:
    let identifier = textAt(extension, "id")
    if identifier in identifiers:
      setReport(report, "INVALID_SEMANTICS", "extensions[].id")
      return false
    identifiers.incl(identifier)
    let required = not extension.hasKey("required") or extension["required"].getBool
    if required and (known == nil or not known(identifier)):
      setReport(report, "INVALID_SEMANTICS", "extensions[].id")
      return false
  true

proc validateNode(root: JsonNode; known: ExtensionKnown;
                  report: var PortableReport): PortableStatus =
  if not schemaRoot(root, report):
    return psInvalidSchema
  if not semanticsTools(root, report):
    return psInvalidSchema
  if not semanticsIdentity(root, report) or not semanticsExtensions(root, known, report):
    return psInvalidSemantics
  psOk

proc validate*(text: string; known: ExtensionKnown = nil): tuple[status: PortableStatus, report: PortableReport] =
  result.report = PortableReport()
  if not validUtf8(text):
    result.report = PortableReport(code: "INVALID_JSON", path: "config")
    return (psInvalidJson, result.report)
  var scanner = newScanner(text)
  if not scanner.scanValue():
    result.report = PortableReport(code: "INVALID_JSON", path: "config")
    return (psInvalidJson, result.report)
  var root: JsonNode
  try:
    root = parseJson(text)
  except JsonParsingError:
    result.report = PortableReport(code: "INVALID_JSON", path: "config")
    return (psInvalidJson, result.report)
  result.status = validateNode(root, known, result.report)
  (result.status, result.report)

proc load*(text: string; known: ExtensionKnown = nil): tuple[status: PortableStatus, config: PortableConfig, report: PortableReport] =
  let checked = validate(text, known)
  result.status = checked.status
  result.report = checked.report
  if checked.status != psOk:
    return
  var config = PortableConfig()
  try:
    config.root = parseJson(text)
  except JsonParsingError:
    result.status = psInvalidJson
    return
  config.localId = textAt(config.root, "localId")
  config.appName = textAt(config.root["app"], "name")
  config.appDescription = textAt(config.root["app"], "description")
  config.modelId = textAt(config.root["model"], "id")
  config.logLevel = textAt(config.root["observability"], "log_level")
  config.profileMode = textAt(config.root["profile"], "mode")
  config.profileEffort = textAt(config.root["profile"], "effort")
  result.config = config
  result.status = psOk

proc allowsTool*(config: PortableConfig; name: string): bool =
  if config.root.kind != JObject or not config.root.hasKey("tools"):
    return false
  for tool in config.root["tools"].items:
    if textAt(tool, "name") == name:
      return true
  false
