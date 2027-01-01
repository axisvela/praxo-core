import std/[json, strutils, tables]
import ./support

const
  REF_FIELD_TYPES* = {
    "scopeRef": @["scope"],
    "correlationRef": @["correlation"],
    "sessionRef": @["session"],
    "processRef": @["process"],
    "checkpointRef": @["checkpoint"]
  }.toTable
  SNAPSHOT_FIELDS* = @[
    "runId", "rootRunId", "parentRunId", "actionId", "attemptId",
    "sessionId", "scopeRef", "correlationRef", "sessionRef", "processRef",
    "checkpointRef", "domainRefs", "causalLinks"
  ]
  STRING_FIELDS* = @[
    "runId", "rootRunId", "parentRunId", "actionId", "attemptId", "sessionId"
  ]

proc validateSessionId(value: JsonNode): string =
  if not isString(value):
    failInvalid("sessionId invalid")
  let text = value.getStr()
  if text.len == 0 or text.len > MAX_SESSION_ID_LENGTH or
      text != text.strip() or hasControl(text):
    failInvalid("sessionId invalid")
  return text

proc validateRefNode*(value: JsonNode, expectedTypes: seq[string] = @[],
                      untrusted: bool = false): JsonNode =
  if not isObject(value):
    failInvalid("ref must be an object")
  for key in value.keys:
    if key notin ["source", "type", "id", "version", "verified"]:
      failInvalid("ref contains unknown fields")
  if not hasField(value, "source") or not isString(value["source"]):
    failInvalid("ref source invalid")
  let source = value["source"].getStr()
  if not matchesSource(source):
    failInvalid("ref source invalid")
  if not hasField(value, "type") or not isString(value["type"]):
    failInvalid("ref type not in frozen enum")
  let typ = value["type"].getStr()
  if not containsValue(REF_TYPES, typ) or not matchesRefType(typ):
    failInvalid("ref type not in frozen enum")
  if expectedTypes.len > 0 and not containsValue(expectedTypes, typ):
    failInvalid("ref type not allowed for this field or edge")
  if not hasField(value, "id") or not isString(value["id"]):
    failInvalid("ref id invalid")
  let id = value["id"].getStr()
  if id.len == 0 or id != id.strip() or id.len > MAX_REF_ID_LENGTH or hasControl(id):
    failInvalid("ref id invalid")
  result = newJObject()
  result["source"] = %source
  result["type"] = %typ
  result["id"] = %id
  if hasField(value, "version"):
    if not isString(value["version"]):
      failInvalid("ref version invalid")
    let version = value["version"].getStr()
    if version.len == 0 or version.len > MAX_REF_VERSION_LENGTH or hasControl(version):
      failInvalid("ref version invalid")
    result["version"] = %version
  var verified = false
  if hasField(value, "verified"):
    if not isBool(value["verified"]):
      failInvalid("ref verified must be a boolean")
    verified = value["verified"].getBool()
  result["verified"] = %(if untrusted: false else: verified)

proc validateLinkNode*(value: JsonNode, untrusted: bool = false): JsonNode =
  if not isObject(value) or value.len != 2 or not value.hasKey("type") or
      not value.hasKey("target"):
    failInvalid("causal link must have exactly type and target")
  if not isString(value["type"]):
    failInvalid("causal edge type not in frozen enum")
  let ltype = value["type"].getStr()
  if not CAUSAL_EDGES.hasKey(ltype):
    failInvalid("causal edge type not in frozen enum")
  let allowed = CAUSAL_EDGES[ltype]
  result = newJObject()
  result["type"] = %ltype
  result["target"] = validateRefNode(value["target"], allowed, untrusted)

proc validateSnapshotNode*(value: JsonNode, untrusted: bool = false): JsonNode =
  if not isObject(value):
    failInvalid("snapshot must be an object")
  for key in value.keys:
    if not containsValue(SNAPSHOT_FIELDS, key):
      failInvalid("snapshot contains unknown fields")
  result = newJObject()
  for key in STRING_FIELDS:
    if not value.hasKey(key):
      continue
    if key == "sessionId":
      result[key] = %validateSessionId(value[key])
    else:
      result[key] = %validId(value[key])
  if result.hasKey("runId") and result.hasKey("parentRunId") and
      result["runId"].getStr() == result["parentRunId"].getStr():
    failInvalid("run cannot be its own parent")
  for key in ["scopeRef", "correlationRef", "sessionRef", "processRef", "checkpointRef"]:
    if not value.hasKey(key):
      continue
    if value[key].isNil or value[key].kind == JNull:
      failInvalid(key & " must be omitted when absent, not null")
    result[key] = validateRefNode(value[key], REF_FIELD_TYPES[key], untrusted)
  if value.hasKey("domainRefs"):
    let raw = value["domainRefs"]
    if not isArray(raw) or raw.len > MAX_DOMAIN_REFS:
      failInvalid("domainRefs exceeds limit")
    var merged = newJObject()
    var order: seq[string] = @[]
    for item in raw.items:
      let refNode = validateRefNode(item, @[], untrusted)
      let key = refKey(refNode)
      if not merged.hasKey(key):
        merged[key] = refNode
        order.add(key)
    if order.len > 0:
      var items = newJArray()
      for key in order:
        items.add(merged[key])
      result["domainRefs"] = items
  if value.hasKey("causalLinks"):
    let raw = value["causalLinks"]
    if not isArray(raw) or raw.len > MAX_CAUSAL_LINKS:
      failInvalid("causalLinks exceeds limit")
    var merged = newJObject()
    var order: seq[string] = @[]
    for item in raw.items:
      let link = validateLinkNode(item, untrusted)
      let key = linkKey(link)
      if not merged.hasKey(key):
        merged[key] = link
        order.add(key)
    if order.len > 0:
      var items = newJArray()
      for key in order:
        items.add(merged[key])
      result["causalLinks"] = items
  if byteLen(result) > MAX_SNAPSHOT_BYTES:
    failInvalid("snapshot exceeds byte budget")

proc copyValid*(value: JsonNode): JsonNode =
  return validateSnapshotNode(value)

proc hostRef(value: JsonNode, allowed: seq[string]): JsonNode =
  return validateRefNode(value, allowed, false)

proc startRun*(parent: JsonNode, runIdNode: JsonNode, sessionId: JsonNode = nil,
               host: JsonNode = nil): JsonNode =
  let runId = validId(runIdNode)
  let hostNode = if host.isNil: newJObject() else: host
  if not isObject(hostNode):
    failInvalid("host context contains non-host keys")
  for key in hostNode.keys:
    if key notin ["scopeRef", "correlationRef", "sessionRef", "processRef"]:
      failInvalid("host context contains non-host keys")
  var hostRefs = newJObject()
  for key in ["scopeRef", "correlationRef", "sessionRef", "processRef"]:
    if hostNode.hasKey(key):
      hostRefs[key] = hostRef(hostNode[key], REF_FIELD_TYPES[key])
  if parent.isNil or parent.kind == JNull:
    result = newJObject()
    result["runId"] = %runId
    result["rootRunId"] = %runId
    if not sessionId.isNil and sessionId.kind != JNull:
      result["sessionId"] = cloneJson(sessionId)
  else:
    let p = copyValid(parent)
    if not p.hasKey("runId"):
      failInvalid("parent run has no runId")
    if p["runId"].getStr() == runId:
      failInvalid("spawn runId must differ from parent runId")
    result = newJObject()
    result["runId"] = %runId
    let rootRunId = if p.hasKey("rootRunId") and p["rootRunId"].getStr().len > 0:
        p["rootRunId"].getStr() else: p["runId"].getStr()
    result["rootRunId"] = %rootRunId
    result["parentRunId"] = p["runId"]
    for key in ["scopeRef", "correlationRef", "processRef", "sessionRef"]:
      if p.hasKey(key):
        result[key] = cloneJson(p[key])
    if sessionId.isNil or sessionId.kind == JNull:
      if p.hasKey("sessionId"):
        result["sessionId"] = cloneJson(p["sessionId"])
    else:
      result["sessionId"] = cloneJson(sessionId)
  for key in ["scopeRef", "correlationRef", "sessionRef", "processRef"]:
    if hostRefs.hasKey(key):
      result[key] = hostRefs[key]
  return validateSnapshotNode(result)

proc startAction*(snapshot: JsonNode, actionIdNode: JsonNode): JsonNode =
  result = copyValid(snapshot)
  result["actionId"] = %validId(actionIdNode)
  if result.hasKey("attemptId"):
    result.delete("attemptId")
  return validateSnapshotNode(result)

proc startAttempt*(snapshot: JsonNode, attemptIdNode: JsonNode): JsonNode =
  result = copyValid(snapshot)
  if not result.hasKey("actionId"):
    failInvalid("attempt requires actionId")
  let attemptId = validId(attemptIdNode)
  if result.hasKey("attemptId") and result["attemptId"].getStr() == attemptId:
    failInvalid("attemptId must be fresh per dispatch")
  result["attemptId"] = %attemptId
  return validateSnapshotNode(result)

proc authorizeRetry*(data: JsonNode): JsonNode =
  if not isObject(data):
    failInvalid("retry input must be an object")
  if not data.hasKey("effectCertainty") or not isString(data["effectCertainty"]):
    failInvalid("unknown effectCertainty")
  let certainty = data["effectCertainty"].getStr()
  if not containsValue(EFFECT_CERTAINTIES, certainty):
    failInvalid("unknown effectCertainty")
  for key in ["idempotent", "hasIdempotencyKey", "reconciled", "effectConfirmedAbsent"]:
    if data.hasKey(key) and not isBool(data[key]):
      failInvalid(key & " must be boolean")
  let idempotent = data.hasKey("idempotent") and data["idempotent"].getBool()
  let hasKey = data.hasKey("hasIdempotencyKey") and data["hasIdempotencyKey"].getBool()
  let reconciled = data.hasKey("reconciled") and data["reconciled"].getBool()
  let absent = data.hasKey("effectConfirmedAbsent") and data["effectConfirmedAbsent"].getBool()
  result = newJObject()
  var allow = false
  var reason = ""
  if certainty == "committed":
    reason = "committed-effect"
  elif certainty == "not-started" or certainty == "proven-no-effect":
    allow = true
    reason = "no-effect-evidence"
  elif reconciled and absent:
    allow = true
    reason = "reconciled-absent"
  elif idempotent and hasKey:
    allow = true
    reason = "idempotency-key"
  else:
    reason = "unknown-effect-no-idempotency"
  result["allowRetry"] = %allow
  result["reason"] = %reason

proc resumeRun*(previous: JsonNode, newRunIdNode: JsonNode,
                checkpointRef: JsonNode = nil, relationNode: JsonNode = nil,
                hostScopeRef: JsonNode = nil): JsonNode =
  let p = copyValid(previous)
  if not p.hasKey("runId"):
    failInvalid("previous run has no runId")
  let newRunId = validId(newRunIdNode)
  if newRunId == p["runId"].getStr():
    failInvalid("resume must mint a new runId")
  var relation = "resume-of"
  if not relationNode.isNil:
    if not isString(relationNode):
      failInvalid("resume relation must be resume-of or retry-of")
    relation = relationNode.getStr()
  if relation != "resume-of" and relation != "retry-of":
    failInvalid("resume relation must be resume-of or retry-of")
  result = newJObject()
  result["runId"] = %newRunId
  result["rootRunId"] = %newRunId
  var links = newJArray()
  var runLink = newJObject()
  runLink["type"] = %relation
  var runTarget = newJObject()
  runTarget["source"] = %"praxo-core"
  runTarget["type"] = %"run"
  runTarget["id"] = p["runId"]
  runTarget["verified"] = %true
  runLink["target"] = runTarget
  links.add(runLink)
  if not checkpointRef.isNil and checkpointRef.kind != JNull:
    let cref = validateRefNode(checkpointRef, @["checkpoint"], false)
    result["checkpointRef"] = cref
    var link = newJObject()
    link["type"] = %relation
    link["target"] = cloneJson(cref)
    links.add(link)
  for key in ["sessionId", "correlationRef", "processRef"]:
    if p.hasKey(key):
      result[key] = cloneJson(p[key])
  if not hostScopeRef.isNil and hostScopeRef.kind != JNull:
    result["scopeRef"] = validateRefNode(hostScopeRef, @["scope"], false)
  result["causalLinks"] = links
  return validateSnapshotNode(result)

proc addCausalLink*(snapshot: JsonNode, link: JsonNode, untrusted: bool = false): JsonNode =
  result = copyValid(snapshot)
  let item = validateLinkNode(link, untrusted)
  var links: seq[JsonNode] = @[]
  if result.hasKey("causalLinks"):
    for existing in result["causalLinks"].items:
      if linkKey(existing) == linkKey(item):
        return validateSnapshotNode(result)
      links.add(existing)
  if links.len >= MAX_CAUSAL_LINKS:
    failInvalid("causalLinks limit reached")
  links.add(item)
  var outLinks = newJArray()
  for existing in links:
    outLinks.add(existing)
  result["causalLinks"] = outLinks
  return validateSnapshotNode(result)

proc addDomainRef*(snapshot: JsonNode, refNode: JsonNode, untrusted: bool = false): JsonNode =
  result = copyValid(snapshot)
  let item = validateRefNode(refNode, @[], untrusted)
  var refs: seq[JsonNode] = @[]
  if result.hasKey("domainRefs"):
    var replaced = false
    for existing in result["domainRefs"].items:
      var copyExisting = cloneJson(existing)
      if refKey(existing) == refKey(item):
        copyExisting["verified"] = %(existing["verified"].getBool() and item["verified"].getBool())
        replaced = true
      refs.add(copyExisting)
    if replaced:
      var outRefs = newJArray()
      for existing in refs:
        outRefs.add(existing)
      result["domainRefs"] = outRefs
      return validateSnapshotNode(result)
  if refs.len >= MAX_DOMAIN_REFS:
    failInvalid("domainRefs limit reached")
  refs.add(item)
  var outRefs = newJArray()
  for existing in refs:
    outRefs.add(existing)
  result["domainRefs"] = outRefs
  return validateSnapshotNode(result)

proc mergeRefPair(a, b: JsonNode): JsonNode =
  result = cloneJson(b)
  result["verified"] = %(a["verified"].getBool() and b["verified"].getBool())

proc resolveContext*(explicit: JsonNode, ambient: JsonNode,
                     untrustedExplicit: bool = false): JsonNode =
  if explicit.isNil and ambient.isNil:
    failInvalid("no context provided")
  var a: JsonNode = nil
  var e: JsonNode = nil
  if not ambient.isNil and ambient.kind != JNull:
    a = copyValid(ambient)
  if not explicit.isNil and explicit.kind != JNull:
    e = validateSnapshotNode(explicit, untrustedExplicit)
  if e.isNil:
    if a.isNil:
      failInvalid("no context provided")
    return cloneJson(a)
  if a.isNil:
    return cloneJson(e)
  for key in ["runId", "rootRunId", "sessionId", "parentRunId"]:
    if a.hasKey(key) and e.hasKey(key) and a[key].getStr() != e[key].getStr():
      failConflict("explicit and ambient disagree on " & key)
  for key in ["scopeRef", "correlationRef", "sessionRef", "processRef", "checkpointRef"]:
    if a.hasKey(key) and e.hasKey(key) and refKey(a[key]) != refKey(e[key]):
      failConflict("explicit and ambient disagree on " & key)
  result = cloneJson(a)
  for key in ["runId", "rootRunId", "sessionId", "parentRunId"]:
    if not result.hasKey(key) and e.hasKey(key):
      result[key] = cloneJson(e[key])
  for key in ["actionId", "attemptId"]:
    if e.hasKey(key):
      result[key] = cloneJson(e[key])
  for key in ["scopeRef", "correlationRef", "sessionRef", "processRef", "checkpointRef"]:
    if a.hasKey(key) and e.hasKey(key):
      result[key] = mergeRefPair(a[key], e[key])
    elif e.hasKey(key):
      result[key] = cloneJson(e[key])
  var domain = newJObject()
  var domainOrder: seq[string] = @[]
  if a.hasKey("domainRefs"):
    for refNode in a["domainRefs"].items:
      let key = refKey(refNode)
      if not domain.hasKey(key):
        domainOrder.add(key)
      domain[key] = cloneJson(refNode)
  if e.hasKey("domainRefs"):
    for refNode in e["domainRefs"].items:
      let key = refKey(refNode)
      if domain.hasKey(key):
        domain[key]["verified"] = %(domain[key]["verified"].getBool() or refNode["verified"].getBool())
      else:
        domainOrder.add(key)
        domain[key] = cloneJson(refNode)
  if domainOrder.len > 0:
    var outDomain = newJArray()
    for key in domainOrder:
      outDomain.add(domain[key])
    result["domainRefs"] = outDomain
  var links = newJObject()
  var linkOrder: seq[string] = @[]
  for source in [a, e]:
    if source.isNil or not source.hasKey("causalLinks"):
      continue
    for link in source["causalLinks"].items:
      let key = linkKey(link)
      if not links.hasKey(key):
        linkOrder.add(key)
      links[key] = cloneJson(link)
  if linkOrder.len > 0:
    var outLinks = newJArray()
    for key in linkOrder:
      outLinks.add(links[key])
    result["causalLinks"] = outLinks
  return validateSnapshotNode(result)

proc project*(snapshot: JsonNode, includeScopeRef: bool = false,
              includeDomainRefs: bool = false): JsonNode =
  let snap = copyValid(snapshot)
  result = newJObject()
  result["specVersion"] = %CORRELATION_SPEC_VERSION
  for key in STRING_FIELDS:
    if snap.hasKey(key):
      result[key] = cloneJson(snap[key])
  for key in ["correlationRef", "sessionRef", "processRef", "checkpointRef"]:
    if snap.hasKey(key):
      result[key] = projectRef(snap[key])
  if includeScopeRef and snap.hasKey("scopeRef"):
    result["scopeRef"] = projectRef(snap["scopeRef"])
  if includeDomainRefs and snap.hasKey("domainRefs"):
    var refs = newJArray()
    for refNode in snap["domainRefs"].items:
      refs.add(projectRef(refNode))
    result["domainRefs"] = refs
  if snap.hasKey("causalLinks"):
    var links = newJArray()
    for link in snap["causalLinks"].items:
      var item = newJObject()
      item["type"] = link["type"]
      item["target"] = projectRef(link["target"])
      links.add(item)
    result["causalLinks"] = links
