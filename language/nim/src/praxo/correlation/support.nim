import std/[algorithm, json, strutils, tables]
import ../errors

const
  CORRELATION_SPEC_VERSION* = "0.5.0"
  CORRELATION_PROFILE_NAME* = "execution-correlation"
  CORRELATION_PROPAGATION_VERSION* = "0.5.0"
  CORRELATION_PROPAGATION_KIND* = "praxo/correlation"
  CORRELATION_MCP_META_KEY* = "praxo.correlation/0.5.0"
  CORRELATION_INVALID* = "AGENT_CORRELATION_INVALID"
  CORRELATION_CONFLICT* = "AGENT_CORRELATION_CONFLICT"
  MAX_SNAPSHOT_BYTES* = 4096
  MAX_ENVELOPE_BYTES* = 4096
  MAX_PROPAGATION_LINKS* = 16
  MAX_DOMAIN_REFS* = 32
  MAX_CAUSAL_LINKS* = 16
  MAX_REF_ID_LENGTH* = 256
  MAX_REF_SOURCE_LENGTH* = 64
  MAX_REF_TYPE_LENGTH* = 64
  MAX_REF_VERSION_LENGTH* = 64
  MAX_TRACESTATE_BYTES* = 512
  MAX_TRACESTATE_MEMBERS* = 32
  MAX_BAGGAGE_MEMBERS* = 4
  MAX_BAGGAGE_BYTES* = 1024
  MAX_PROPAGATION_CAUSAL_LINKS* = 8
  MAX_WORKER_ENVELOPE_DOMAIN_REFS* = 8
  MAX_ID_LENGTH* = 128
  MAX_SESSION_ID_LENGTH* = 128

  REF_TYPES* = @[
    "scope", "correlation", "session", "process", "checkpoint", "run",
    "event", "namespace", "registryAgent", "principal", "instance",
    "policyEvaluation", "policyDecision", "approval", "grant",
    "humanDecision", "effect", "receipt", "operation", "twin",
    "assertion", "snapshot", "sandbox", "external"
  ]
  CAUSAL_EDGES* = {
    "triggered-by": @["event", "operation", "process"],
    "retry-of": @["run", "operation"],
    "resume-of": @["run", "checkpoint"],
    "compensates": @["effect", "operation"],
    "authorized-by": @["policyDecision"],
    "approved-by": @["approval"],
    "human-decided-by": @["humanDecision"],
    "evaluated-by": @["policyEvaluation"],
    "observes": @["effect", "receipt", "assertion"],
    "links-run": @["run"]
  }.toTable
  EFFECT_CERTAINTIES* = @["not-started", "proven-no-effect", "committed", "unknown"]
  WORLD_STATE_KINDS* = @["observed", "reported", "derived", "inferred", "predicted", "simulated"]
  WORLD_BASIS_STATUSES* = @["ready", "stale", "unknown", "conflicted"]
  REAL_BASIS_ALLOWED_KINDS* = @["observed", "reported", "derived"]

proc failInvalid*(detail: string) {.noreturn.} =
  raisePraxo(CORRELATION_INVALID, detail)

proc failConflict*(detail: string) {.noreturn.} =
  raisePraxo(CORRELATION_CONFLICT, detail)

proc hasControl*(text: string): bool =
  for ch in text:
    let b = ord(ch)
    if b < 32 or b == 127:
      return true
  return false

proc cloneJson*(node: JsonNode): JsonNode =
  if node.isNil:
    return nil
  case node.kind
  of JObject:
    result = newJObject()
    for key, value in node.pairs:
      result[key] = cloneJson(value)
  of JArray:
    result = newJArray()
    for item in node.items:
      result.add(cloneJson(item))
  of JString:
    result = newJString(node.getStr())
  of JInt:
    result = newJInt(node.getInt())
  of JFloat:
    result = newJFloat(node.getFloat())
  of JBool:
    result = newJBool(node.getBool())
  of JNull:
    result = newJNull()

proc isObject*(node: JsonNode): bool =
  not node.isNil and node.kind == JObject

proc isString*(node: JsonNode): bool =
  not node.isNil and node.kind == JString

proc isBool*(node: JsonNode): bool =
  not node.isNil and node.kind == JBool

proc isArray*(node: JsonNode): bool =
  not node.isNil and node.kind == JArray

proc containsValue*(values: seq[string], target: string): bool =
  for value in values:
    if value == target:
      return true
  return false

proc isLowerAlpha(ch: char): bool = ch >= 'a' and ch <= 'z'
proc isDigitChar(ch: char): bool = ch >= '0' and ch <= '9'
proc isUpperAlpha(ch: char): bool = ch >= 'A' and ch <= 'Z'

proc matchesSource*(value: string): bool =
  if value.len < 1 or value.len > MAX_REF_SOURCE_LENGTH:
    return false
  let first = value[0]
  if not (isLowerAlpha(first) or isDigitChar(first)):
    return false
  for i in 1 ..< value.len:
    let ch = value[i]
    if not (isLowerAlpha(ch) or isDigitChar(ch) or ch == '.' or ch == '_' or ch == '-'):
      return false
  return true

proc matchesRefType*(value: string): bool =
  if value.len < 1 or value.len > MAX_REF_TYPE_LENGTH:
    return false
  if not isLowerAlpha(value[0]):
    return false
  for i in 1 ..< value.len:
    let ch = value[i]
    if not (isLowerAlpha(ch) or isUpperAlpha(ch) or isDigitChar(ch)):
      return false
  return true

proc matchesId*(value: string): bool =
  if value.len < 1 or value.len > MAX_ID_LENGTH:
    return false
  for ch in value:
    if not (isLowerAlpha(ch) or isUpperAlpha(ch) or isDigitChar(ch) or
        ch == '.' or ch == '_' or ch == ':' or ch == '-'):
      return false
  return true

proc validId*(value: JsonNode): string =
  if not isString(value):
    failInvalid("id must be a non-empty trimmed string")
  let text = value.getStr()
  if text.len == 0 or text != text.strip():
    failInvalid("id must be a non-empty trimmed string")
  if text.len > MAX_ID_LENGTH or hasControl(text):
    failInvalid("id exceeds length or contains control characters")
  if not matchesId(text):
    failInvalid("id format rejected")
  return text

proc validIdText*(text: string): string =
  if text.len == 0 or text != text.strip():
    failInvalid("id must be a non-empty trimmed string")
  if text.len > MAX_ID_LENGTH or hasControl(text):
    failInvalid("id exceeds length or contains control characters")
  if not matchesId(text):
    failInvalid("id format rejected")
  return text

proc escapeJsonString*(outText: var string, text: string) =
  outText.add('"')
  for ch in text:
    let b = ord(ch)
    case ch
    of '"': outText.add("\\\"")
    of '\\': outText.add("\\\\")
    of '\b': outText.add("\\b")
    of '\f': outText.add("\\f")
    of '\n': outText.add("\\n")
    of '\r': outText.add("\\r")
    of '\t': outText.add("\\t")
    else:
      if b < 0x20:
        outText.add("\\u")
        outText.add(toHex(b, 4).toLowerAscii())
      else:
        outText.add(ch)
  outText.add('"')

proc canonicalAppend(node: JsonNode, outText: var string) =
  if node.isNil or node.kind == JNull:
    outText.add("null")
    return
  case node.kind
  of JNull: outText.add("null")
  of JBool:
    outText.add(if node.getBool(): "true" else: "false")
  of JInt:
    outText.add($node.getInt())
  of JFloat:
    outText.add($node.getFloat())
  of JString:
    escapeJsonString(outText, node.getStr())
  of JArray:
    outText.add('[')
    var first = true
    for item in node.items:
      if not first: outText.add(',')
      first = false
      canonicalAppend(item, outText)
    outText.add(']')
  of JObject:
    outText.add('{')
    var keys: seq[string] = @[]
    for key in node.keys:
      keys.add(key)
    keys.sort()
    var first = true
    for key in keys:
      if not first: outText.add(',')
      first = false
      escapeJsonString(outText, key)
      outText.add(':')
      canonicalAppend(node[key], outText)
    outText.add('}')

proc canonicalJson*(node: JsonNode): string =
  result = ""
  canonicalAppend(node, result)

proc byteLen*(node: JsonNode): int =
  canonicalJson(node).len

proc stringField*(node: JsonNode, key: string): string =
  if node.isNil or node.kind != JObject or not node.hasKey(key):
    return ""
  let value = node[key]
  if value.kind == JString:
    return value.getStr()
  return ""

proc hasField*(node: JsonNode, key: string): bool =
  not node.isNil and node.kind == JObject and node.hasKey(key)

proc refKey*(refNode: JsonNode): string =
  let source = stringField(refNode, "source")
  let typ = stringField(refNode, "type")
  let id = stringField(refNode, "id")
  let version = if hasField(refNode, "version"): stringField(refNode, "version") else: "\x00"
  return source & "\x1f" & typ & "\x1f" & id & "\x1f" & version

proc linkKey*(link: JsonNode): string =
  let typ = stringField(link, "type")
  let target = link["target"]
  return typ & "\x1e" & refKey(target)

proc projectRef*(refNode: JsonNode): JsonNode =
  result = newJObject()
  result["source"] = %stringField(refNode, "source")
  result["type"] = %stringField(refNode, "type")
  result["id"] = %stringField(refNode, "id")
  if hasField(refNode, "version"):
    result["version"] = %stringField(refNode, "version")
