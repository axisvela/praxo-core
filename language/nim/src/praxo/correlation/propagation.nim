import std/[json, strutils, tables]
import ./support
import ./types

const ENVELOPE_KEYS = @[
  "kind", "version", "runId", "rootRunId", "sessionId",
  "correlationRef", "sessionRef", "processRef", "checkpointRef",
  "domainRefs", "causalLinks"
]

proc zeroHex(value: string): bool =
  if value.len == 0:
    return false
  for ch in value:
    if ch != '0':
      return false
  return true

proc isLowerHex(ch: char): bool =
  (ch >= '0' and ch <= '9') or (ch >= 'a' and ch <= 'f')

proc validateTraceParent*(value: JsonNode): JsonNode =
  if not isString(value):
    failInvalid("traceparent must be a string of at most 55 characters")
  let text = value.getStr()
  if text.len > 55:
    failInvalid("traceparent must be a string of at most 55 characters")
  if text.len != 55 or text[2] != '-' or text[35] != '-' or text[52] != '-':
    failInvalid("traceparent must be strict lowercase version 00")
  if text[0] != '0' or text[1] != '0':
    failInvalid("traceparent must be strict lowercase version 00")
  let traceId = text[3 ..< 35]
  let spanId = text[36 ..< 52]
  let flags = text[53 ..< 55]
  for ch in traceId:
    if not isLowerHex(ch):
      failInvalid("traceparent must be strict lowercase version 00")
  for ch in spanId:
    if not isLowerHex(ch):
      failInvalid("traceparent must be strict lowercase version 00")
  for ch in flags:
    if not isLowerHex(ch):
      failInvalid("traceparent must be strict lowercase version 00")
  if zeroHex(traceId):
    failInvalid("traceparent trace-id must not be all zero")
  if zeroHex(spanId):
    failInvalid("traceparent parent-id must not be all zero")
  var flagValue = 0
  for ch in flags:
    flagValue = flagValue shl 4
    if ch >= '0' and ch <= '9':
      flagValue += ord(ch) - ord('0')
    else:
      flagValue += ord(ch) - ord('a') + 10
  result = newJObject()
  result["version"] = %"00"
  result["traceId"] = %traceId
  result["spanId"] = %spanId
  result["flags"] = %flags
  result["sampled"] = %((flagValue and 1) == 1)

proc formatTraceParent*(traceIdNode, spanIdNode, flagsNode: JsonNode): string =
  if not isString(traceIdNode):
    failInvalid("trace-id must be 32 lowercase hex characters")
  let traceId = traceIdNode.getStr()
  if traceId.len != 32 or zeroHex(traceId):
    failInvalid("trace-id must be 32 lowercase hex characters")
  for ch in traceId:
    if not isLowerHex(ch):
      failInvalid("trace-id must be 32 lowercase hex characters")
  if not isString(spanIdNode):
    failInvalid("span-id must be 16 lowercase hex characters")
  let spanId = spanIdNode.getStr()
  if spanId.len != 16 or zeroHex(spanId):
    failInvalid("span-id must be 16 lowercase hex characters")
  for ch in spanId:
    if not isLowerHex(ch):
      failInvalid("span-id must be 16 lowercase hex characters")
  if flagsNode.isNil or flagsNode.kind == JNull:
    failInvalid("trace flags must be 2 lowercase hex characters")
  if not isString(flagsNode):
    failInvalid("trace flags must be 2 lowercase hex characters")
  let flags = flagsNode.getStr()
  if flags.len != 2:
    failInvalid("trace flags must be 2 lowercase hex characters")
  for ch in flags:
    if not isLowerHex(ch):
      failInvalid("trace flags must be 2 lowercase hex characters")
  result = "00-" & traceId & "-" & spanId & "-" & flags
  discard validateTraceParent(%result)

proc validTraceStateKey*(key: string): bool =
  if key.len == 0:
    return false
  let at = key.find('@')
  if at >= 0:
    if at == 0 or at == key.len - 1:
      return false
    let tenant = key[0 ..< at]
    let system = key[at + 1 ..< key.len]
    if system.len > 256 or system.len < 1:
      return false
    for i, ch in tenant:
      if i == 0:
        if not ((ch >= 'a' and ch <= 'z') or (ch >= '0' and ch <= '9')):
          return false
      elif not ((ch >= 'a' and ch <= 'z') or (ch >= '0' and ch <= '9') or ch == '_' or ch == '-'):
        return false
    if not (system[0] >= 'a' and system[0] <= 'z'):
      return false
    for i in 1 ..< system.len:
      let ch = system[i]
      if not ((ch >= 'a' and ch <= 'z') or (ch >= '0' and ch <= '9') or
          ch == '_' or ch == '*' or ch == '-'):
        return false
    return true
  if key.len > 256:
    return false
  if not (key[0] >= 'a' and key[0] <= 'z'):
    return false
  for i in 1 ..< key.len:
    let ch = key[i]
    if not ((ch >= 'a' and ch <= 'z') or (ch >= '0' and ch <= '9') or
        ch == '_' or ch == '*' or ch == '/' or ch == ':' or ch == '-'):
      return false
  return true

proc validTraceStateValue(value: string): bool =
  if value.len == 0:
    return false
  if value[0] == ' ' or value[^1] == ' ':
    return false
  for ch in value:
    let b = ord(ch)
    if not ((b >= 0x20 and b <= 0x2b) or (b >= 0x2d and b <= 0x3c) or
        (b >= 0x3e and b <= 0x7e)):
      return false
  return true

proc parseTraceState*(value: JsonNode): seq[JsonNode] =
  result = @[]
  if value.isNil or value.kind == JNull:
    return result
  if not isString(value):
    failInvalid("tracestate must be a string")
  let text = value.getStr()
  if hasControl(text):
    failInvalid("tracestate contains control characters")
  if text.len > MAX_TRACESTATE_BYTES:
    failInvalid("tracestate exceeds byte limit")
  if text.strip().len == 0:
    failInvalid("tracestate must not be empty when present")
  let members = text.split(',')
  if members.len > MAX_TRACESTATE_MEMBERS:
    failInvalid("tracestate exceeds member limit")
  var seen = initTable[string, bool]()
  for member in members:
    let item = member.strip()
    let eq = item.find('=')
    if eq < 0:
      failInvalid("tracestate member missing '='")
    let key = item[0 ..< eq]
    let val = item[eq + 1 ..< item.len]
    if not validTraceStateKey(key):
      failInvalid("tracestate key invalid")
    if seen.hasKey(key):
      failInvalid("duplicate tracestate key")
    if not validTraceStateValue(val):
      failInvalid("tracestate value invalid")
    seen[key] = true
    var parsed = newJObject()
    parsed["key"] = %key
    parsed["value"] = %val
    result.add(parsed)

proc formatTraceState(parsed: seq[JsonNode]): string =
  result = ""
  for i, item in parsed:
    if i > 0:
      result.add(',')
    result.add(item["key"].getStr() & "=" & item["value"].getStr())

proc encodeObservation*(traceIdNode, spanIdNode, flagsNode, traceStateNode,
                        traceParentNode: JsonNode): JsonNode =
  var traceId = traceIdNode
  var spanId = spanIdNode
  var flags = flagsNode
  if not traceParentNode.isNil and traceParentNode.kind != JNull:
    let parsed = validateTraceParent(traceParentNode)
    if (not traceId.isNil and traceId.kind != JNull) or
        (not spanId.isNil and spanId.kind != JNull):
      failInvalid("provide traceparent or trace_id/span_id, not both")
    traceId = parsed["traceId"]
    spanId = parsed["spanId"]
    flags = parsed["flags"]
  if flags.isNil or flags.kind == JNull:
    flags = %"01"
  let traceParent = formatTraceParent(traceId, spanId, flags)
  result = newJObject()
  result["traceparent"] = %traceParent
  if not traceStateNode.isNil and traceStateNode.kind != JNull:
    let parsed = parseTraceState(traceStateNode)
    if parsed.len > 0:
      result["tracestate"] = %formatTraceState(parsed)

proc decodeObservation*(headers: JsonNode): JsonNode =
  if not isObject(headers):
    failInvalid("headers must be an object")
  var lowered = newJObject()
  for key, value in headers.pairs:
    if not isString(value):
      failInvalid("header names and values must be strings")
    let text = value.getStr()
    if hasControl(text):
      failInvalid("header value contains control characters")
    lowered[key.toLowerAscii()] = %text
  if not lowered.hasKey("traceparent"):
    failInvalid("traceparent header is required")
  let parsed = validateTraceParent(lowered["traceparent"])
  var normalizedState: JsonNode = newJNull()
  if lowered.hasKey("tracestate"):
    let parsedState = parseTraceState(lowered["tracestate"])
    if parsedState.len > 0:
      normalizedState = %formatTraceState(parsedState)
  result = newJObject()
  result["traceId"] = parsed["traceId"]
  result["spanId"] = parsed["spanId"]
  result["flags"] = parsed["flags"]
  result["sampled"] = parsed["sampled"]
  result["tracestate"] = normalizedState

proc encodeEnvelope*(snapshot: JsonNode): JsonNode =
  let validated = validateSnapshotNode(snapshot, false)
  if not validated.hasKey("runId") or not validated.hasKey("rootRunId"):
    failInvalid("propagated snapshot requires runId and rootRunId")
  result = newJObject()
  result["kind"] = %CORRELATION_PROPAGATION_KIND
  result["version"] = %CORRELATION_PROPAGATION_VERSION
  result["runId"] = validated["runId"]
  result["rootRunId"] = validated["rootRunId"]
  if validated.hasKey("sessionId"):
    result["sessionId"] = validated["sessionId"]
  for key in ["correlationRef", "sessionRef", "processRef", "checkpointRef"]:
    if validated.hasKey(key):
      result[key] = projectRef(validated[key])
  if validated.hasKey("domainRefs"):
    if validated["domainRefs"].len > MAX_WORKER_ENVELOPE_DOMAIN_REFS:
      failInvalid("domainRefs exceeds propagation limit")
    var refs = newJArray()
    for refNode in validated["domainRefs"].items:
      refs.add(projectRef(refNode))
    result["domainRefs"] = refs
  if validated.hasKey("causalLinks"):
    if validated["causalLinks"].len > MAX_PROPAGATION_CAUSAL_LINKS:
      failInvalid("causalLinks exceeds propagation limit")
    var links = newJArray()
    for link in validated["causalLinks"].items:
      var item = newJObject()
      item["type"] = link["type"]
      item["target"] = projectRef(link["target"])
      links.add(item)
    result["causalLinks"] = links
  if byteLen(result) > MAX_ENVELOPE_BYTES:
    failInvalid("envelope exceeds byte budget")

proc decodeEnvelopeNode*(value: JsonNode): JsonNode =
  if not isObject(value):
    failInvalid("envelope must be an object")
  for key in value.keys:
    if not containsValue(ENVELOPE_KEYS, key):
      failInvalid("envelope contains unknown fields")
  if stringField(value, "kind") != CORRELATION_PROPAGATION_KIND or
      stringField(value, "version") != CORRELATION_PROPAGATION_VERSION:
    failInvalid("envelope kind or version mismatch")
  if byteLen(value) > MAX_ENVELOPE_BYTES:
    failInvalid("envelope exceeds byte budget")
  var snapshot = newJObject()
  for key in ["runId", "rootRunId", "sessionId"]:
    if value.hasKey(key):
      snapshot[key] = cloneJson(value[key])
  if not snapshot.hasKey("runId") or not snapshot.hasKey("rootRunId"):
    failInvalid("envelope requires runId and rootRunId")
  for key in ["correlationRef", "sessionRef", "processRef", "checkpointRef"]:
    if value.hasKey(key):
      snapshot[key] = cloneJson(value[key])
  if value.hasKey("domainRefs"):
    if not isArray(value["domainRefs"]) or
        value["domainRefs"].len > MAX_WORKER_ENVELOPE_DOMAIN_REFS:
      failInvalid("envelope domainRefs exceeds propagation limit")
    snapshot["domainRefs"] = cloneJson(value["domainRefs"])
  if value.hasKey("causalLinks"):
    if not isArray(value["causalLinks"]) or
        value["causalLinks"].len > MAX_PROPAGATION_CAUSAL_LINKS:
      failInvalid("envelope causalLinks exceeds propagation limit")
    snapshot["causalLinks"] = cloneJson(value["causalLinks"])
  result = validateSnapshotNode(snapshot, true)
  for key in ["correlationRef", "sessionRef", "processRef", "checkpointRef"]:
    if result.hasKey(key):
      result[key]["verified"] = %false
  if result.hasKey("domainRefs"):
    for refNode in result["domainRefs"].items:
      refNode["verified"] = %false
  if result.hasKey("causalLinks"):
    for link in result["causalLinks"].items:
      link["target"]["verified"] = %false

proc encodeWorker*(snapshot: JsonNode): string =
  let envelope = encodeEnvelope(snapshot)
  result = canonicalJson(envelope)
  if result.len > MAX_ENVELOPE_BYTES:
    failInvalid("worker envelope exceeds byte budget")

proc decodeWorker*(payload: JsonNode): JsonNode =
  if not isString(payload):
    failInvalid("worker payload must be a JSON string")
  let text = payload.getStr()
  if text.len > MAX_ENVELOPE_BYTES:
    failInvalid("worker envelope exceeds byte budget")
  var parsed: JsonNode
  try:
    parsed = parseJson(text)
  except CatchableError:
    failInvalid("worker payload is not valid JSON")
  return decodeEnvelopeNode(parsed)

proc encodeMcpMeta*(snapshot: JsonNode): JsonNode =
  result = newJObject()
  result[CORRELATION_MCP_META_KEY] = encodeEnvelope(snapshot)

proc decodeMcpMeta*(meta: JsonNode): JsonNode =
  if not isObject(meta):
    failInvalid("MCP _meta must be an object")
  if not meta.hasKey(CORRELATION_MCP_META_KEY):
    failInvalid("MCP _meta missing correlation entry")
  return decodeEnvelopeNode(meta[CORRELATION_MCP_META_KEY])

proc adoptContext*(incoming: JsonNode, localRunIdNode: JsonNode,
                   sessionIdNode: JsonNode = nil,
                   hostScopeRef: JsonNode = nil): JsonNode =
  let validatedIncoming = validateSnapshotNode(incoming, true)
  if not validatedIncoming.hasKey("runId"):
    failInvalid("propagated context has no runId")
  let localRunId = validId(localRunIdNode)
  if localRunId == validatedIncoming["runId"].getStr():
    failInvalid("adopted runId must differ from propagated runId")
  result = newJObject()
  result["runId"] = %localRunId
  result["rootRunId"] = %localRunId
  if not sessionIdNode.isNil and sessionIdNode.kind != JNull:
    result["sessionId"] = cloneJson(sessionIdNode)
  elif validatedIncoming.hasKey("sessionId"):
    result["sessionId"] = cloneJson(validatedIncoming["sessionId"])
  for key in ["correlationRef", "sessionRef", "processRef", "checkpointRef"]:
    if validatedIncoming.hasKey(key):
      var refNode = projectRef(validatedIncoming[key])
      refNode["verified"] = %false
      result[key] = refNode
  if not hostScopeRef.isNil and hostScopeRef.kind != JNull:
    result["scopeRef"] = validateRefNode(hostScopeRef, @["scope"], false)
  if validatedIncoming.hasKey("domainRefs"):
    var refs = newJArray()
    var count = 0
    for refNode in validatedIncoming["domainRefs"].items:
      if count >= MAX_WORKER_ENVELOPE_DOMAIN_REFS:
        break
      var projected = projectRef(refNode)
      projected["verified"] = %false
      refs.add(projected)
      count += 1
    result["domainRefs"] = refs
  var links = newJArray()
  if validatedIncoming.hasKey("causalLinks"):
    for link in validatedIncoming["causalLinks"].items:
      var item = newJObject()
      item["type"] = link["type"]
      var target = projectRef(link["target"])
      target["verified"] = %false
      item["target"] = target
      links.add(item)
  var newLink = newJObject()
  newLink["type"] = %"links-run"
  var newTarget = newJObject()
  newTarget["source"] = %"praxo-core"
  newTarget["type"] = %"run"
  newTarget["id"] = validatedIncoming["runId"]
  newTarget["verified"] = %false
  newLink["target"] = newTarget
  var duplicate = false
  for item in links.items:
    if linkKey(item) == linkKey(newLink):
      duplicate = true
      break
  if not duplicate:
    links.add(newLink)
  if links.len > 0:
    if links.len > MAX_CAUSAL_LINKS:
      failInvalid("adopted causalLinks exceed snapshot limit")
    result["causalLinks"] = links
  return validateSnapshotNode(result, false)

proc adoptWorkerContext*(payloadNode, localRunIdNode: JsonNode,
                         sessionIdNode: JsonNode = nil,
                         hostScopeRef: JsonNode = nil): JsonNode =
  return adoptContext(decodeWorker(payloadNode), localRunIdNode,
    sessionIdNode, hostScopeRef)

proc adoptMcpContext*(metaNode, localRunIdNode: JsonNode,
                      sessionIdNode: JsonNode = nil,
                      hostScopeRef: JsonNode = nil): JsonNode =
  return adoptContext(decodeMcpMeta(metaNode), localRunIdNode,
    sessionIdNode, hostScopeRef)
