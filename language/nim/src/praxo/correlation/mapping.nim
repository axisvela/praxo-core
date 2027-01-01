import std/[json, strutils, tables]
import ./support
import ./types

const PRODUCT_TYPES* = {
  "nomivela": {
    "registryAgent": "registryAgent", "namespace": "namespace",
    "instance": "instance", "evidence": "external"
  }.toTable,
  "eidovela": {"verifiedContext": "principal"}.toTable,
  "symbivela": {"approval": "approval", "humanDecision": "humanDecision"}.toTable,
  "rheovela": {"process": "process", "event": "event"}.toTable,
  "aegivela": {
    "policyEvaluation": "policyEvaluation", "policyDecision": "policyDecision",
    "approval": "approval", "grant": "grant", "evidence": "external"
  }.toTable,
  "harmovela": {"envelope": "correlation", "event": "event"}.toTable,
  "kelivela": {"sandbox": "sandbox", "operation": "operation"}.toTable,
  "ontovela": {
    "twin": "twin", "assertion": "assertion", "snapshot": "snapshot",
    "effect": "effect", "receipt": "receipt"
  }.toTable
}.toTable

proc recordObject(node: JsonNode, label: string): JsonNode =
  if not isObject(node):
    failInvalid(label & " must be an object")
  return node

proc textField(record: JsonNode, key: string, label: string = ""): string =
  if not record.hasKey(key) or not isString(record[key]):
    failInvalid((if label.len > 0: label else: key) &
      " must be a non-empty trimmed string")
  let value = record[key].getStr()
  if value.len == 0 or value != value.strip() or hasControl(value):
    failInvalid((if label.len > 0: label else: key) &
      " must be a non-empty trimmed string")
  return value

proc truthy(node: JsonNode): bool =
  if node.isNil:
    return false
  case node.kind
  of JNull: false
  of JBool: node.getBool()
  of JInt: node.getInt() != 0
  of JFloat: node.getFloat() != 0.0
  of JString: node.getStr().len > 0
  of JArray: node.len > 0
  of JObject: node.len > 0

proc mapRef*(productNode, kindNode, recordNode: JsonNode,
             trusted: bool = false): JsonNode =
  if not isString(productNode):
    failInvalid("unknown product: ")
  let product = productNode.getStr()
  if not PRODUCT_TYPES.hasKey(product):
    failInvalid("unknown product: " & product)
  if not isString(kindNode):
    failInvalid("unknown " & product & " mapping kind: ")
  let kind = kindNode.getStr()
  let mapping = PRODUCT_TYPES[product]
  if not mapping.hasKey(kind):
    failInvalid("unknown " & product & " mapping kind: " & kind)
  let coreType = mapping[kind]
  let record = recordObject(recordNode, "product record")
  var refNode = newJObject()
  refNode["source"] = %product
  refNode["type"] = %coreType
  refNode["id"] = %textField(record, "id")
  if record.hasKey("version"):
    refNode["version"] = %textField(record, "version")
  if record.hasKey("verified") and not isBool(record["verified"]):
    failInvalid("verified must be boolean")
  let verified = if record.hasKey("verified"): record["verified"].getBool() else: false
  refNode["verified"] = %(if trusted: verified else: false)
  return validateRefNode(refNode, @[coreType], not trusted)

proc mapNomivelaEvidence*(recordNode: JsonNode): JsonNode =
  let record = recordObject(recordNode, "NOMIVELA evidence")
  let source = textField(record, "source", "evidence source")
  let correlationId = textField(record, "correlationId", "evidence correlationId")
  var idNode: JsonNode
  if record.hasKey("id") and truthy(record["id"]):
    idNode = cloneJson(record["id"])
  else:
    idNode = %(source & ":" & correlationId)
  var mapped = newJObject()
  mapped["id"] = idNode
  if record.hasKey("version"):
    mapped["version"] = cloneJson(record["version"])
  return mapRef(%"nomivela", %"evidence", mapped, false)

proc mapEidovelaContext*(recordNode, profileNode: JsonNode): JsonNode =
  let record = recordObject(recordNode, "EIDOVELA verified context")
  if not isString(profileNode):
    failInvalid("EIDOVELA profile must be v2 or v3")
  let profile = profileNode.getStr()
  if profile != "v2" and profile != "v3":
    failInvalid("EIDOVELA profile must be v2 or v3")
  let issuer = textField(record, "issuer", "EIDOVELA issuer")
  var subjectId = ""
  if record.hasKey("subjectRef") and isObject(record["subjectRef"]):
    subjectId = textField(record["subjectRef"], "id", "EIDOVELA subjectRef.id")
  elif record.hasKey("subjectRef") and isString(record["subjectRef"]):
    subjectId = textField(record, "subjectRef", "EIDOVELA subjectRef")
  else:
    failInvalid("EIDOVELA verified context requires subjectRef")
  var namespace: JsonNode = newJNull()
  if profile == "v3":
    if record.hasKey("tenant_id"):
      failInvalid("EIDOVELA v3 uses namespace, not legacy tenant_id")
    let space = textField(record, "namespace", "EIDOVELA v3 namespace")
    namespace = %space
  let namespaceText = if namespace.kind == JString: namespace.getStr() else: "-"
  let composite = issuer & ":" & namespaceText & ":" & subjectId
  var refRecord = newJObject()
  refRecord["id"] = %composite
  refRecord["version"] = %profile
  refRecord["verified"] = if record.hasKey("verified"): cloneJson(record["verified"]) else: %false
  let principalRef = mapRef(%"eidovela", %"verifiedContext", refRecord, false)
  result = newJObject()
  result["profile"] = %profile
  result["issuer"] = %issuer
  result["principalRef"] = principalRef
  result["namespace"] = namespace
  if profile == "v2" and record.hasKey("tenant_id"):
    if not isString(record["tenant_id"]) or record["tenant_id"].getStr().strip().len == 0:
      failInvalid("EIDOVELA raw tenant_id invalid")
    result["rawTenantClaim"] = cloneJson(record["tenant_id"])

proc mapSymbivelaRecord*(recordNode: JsonNode): JsonNode =
  let record = recordObject(recordNode, "SYMBIVELA record")
  if not record.hasKey("kind") or not isString(record["kind"]):
    failInvalid("unknown SYMBIVELA mapping kind")
  let kind = record["kind"].getStr()
  var idNode: JsonNode
  var typeName = ""
  if kind == "approval":
    if record.hasKey("approval_id") and truthy(record["approval_id"]):
      idNode = cloneJson(record["approval_id"])
    elif record.hasKey("id"):
      idNode = cloneJson(record["id"])
    else:
      idNode = newJNull()
    typeName = "approval"
  elif kind == "humanDecision":
    if record.hasKey("decision_id") and truthy(record["decision_id"]):
      idNode = cloneJson(record["decision_id"])
    elif record.hasKey("id"):
      idNode = cloneJson(record["id"])
    else:
      idNode = newJNull()
    typeName = "humanDecision"
  else:
    failInvalid("unknown SYMBIVELA mapping kind")
  var mapped = newJObject()
  mapped["id"] = idNode
  if record.hasKey("version"):
    mapped["version"] = cloneJson(record["version"])
  return mapRef(%"symbivela", %typeName, mapped, false)

proc mapRheovelaRecord*(recordNode: JsonNode): JsonNode =
  let record = recordObject(recordNode, "RHEOVELA record")
  var kind = ""
  if record.hasKey("kind") and isString(record["kind"]):
    kind = record["kind"].getStr()
  var refNode: JsonNode
  var mapped = newJObject()
  if kind == "process":
    if record.hasKey("stream_id") and truthy(record["stream_id"]):
      mapped["id"] = cloneJson(record["stream_id"])
    elif record.hasKey("id"):
      mapped["id"] = cloneJson(record["id"])
    else:
      mapped["id"] = newJNull()
    refNode = mapRef(%"rheovela", %"process", mapped, false)
  elif kind == "event":
    mapped["id"] = %textField(record, "id")
    refNode = mapRef(%"rheovela", %"event", mapped, false)
  else:
    failInvalid("unknown RHEOVELA mapping kind")
  result = newJObject()
  result["ref"] = refNode
  result["orderingAuthority"] = %"rheovela"

proc mapAegivelaRecord*(recordNode: JsonNode): JsonNode =
  let record = recordObject(recordNode, "AEGIVELA record")
  let kind = textField(record, "kind")
  if kind notin ["policyEvaluation", "policyDecision", "approval", "grant", "evidence"]:
    failInvalid("unknown AEGIVELA mapping kind")
  var mapped = newJObject()
  if record.hasKey("id"):
    mapped["id"] = cloneJson(record["id"])
  else:
    mapped["id"] = newJNull()
  if record.hasKey("version"):
    mapped["version"] = cloneJson(record["version"])
  result = newJObject()
  result["ref"] = mapRef(%"aegivela", %kind, mapped, false)

proc mapHarmovelaEnvelope*(recordNode: JsonNode): JsonNode =
  let record = recordObject(recordNode, "Harmovela envelope")
  let envelopeId = textField(record, "id")
  discard textField(record, "source")
  var eventRecord = newJObject()
  eventRecord["id"] = %envelopeId
  let eventRef = mapRef(%"harmovela", %"event", eventRecord, false)
  result = newJObject()
  result["eventRef"] = eventRef
  result["causalLinks"] = newJArray()
  if record.hasKey("correlation_id"):
    var correlation = newJObject()
    correlation["source"] = %"harmovela"
    correlation["type"] = %"correlation"
    correlation["id"] = %textField(record, "correlation_id")
    correlation["verified"] = %false
    result["correlationRef"] = correlation
  if record.hasKey("causation_id"):
    var target = newJObject()
    target["source"] = %"harmovela"
    target["type"] = %"event"
    target["id"] = %textField(record, "causation_id")
    target["verified"] = %false
    var link = newJObject()
    link["type"] = %"triggered-by"
    link["target"] = target
    result["causalLinks"].add(link)

proc validateObserved(record: JsonNode, label: string) =
  if not record.hasKey("sourceVerified") or not isBool(record["sourceVerified"]) or
      not record["sourceVerified"].getBool():
    failInvalid(label & ": observed state requires sourceVerified")
  if not record.hasKey("sourceClass") or not isString(record["sourceClass"]) or
      record["sourceClass"].getStr() != "independent-observer":
    failInvalid(label & ": observed state requires independent-observer")
  if not record.hasKey("evidenceRef") or not isObject(record["evidenceRef"]) or
      record["evidenceRef"].len == 0:
    failInvalid(label & ": observed state requires evidenceRef")
  discard validateRefNode(record["evidenceRef"])

proc mapOntovelaAssertion*(recordNode: JsonNode): JsonNode =
  let record = recordObject(recordNode, "ONTOVELA StateAssertion")
  let assertionId = textField(record, "id")
  discard textField(record, "source")
  let stateKind = textField(record, "stateKind")
  if not containsValue(WORLD_STATE_KINDS, stateKind):
    failInvalid("ONTOVELA stateKind not in frozen enum")
  var basisStatus = "ready"
  if record.hasKey("basisStatus"):
    if not isString(record["basisStatus"]):
      failInvalid("ONTOVELA basisStatus not in frozen enum")
    basisStatus = record["basisStatus"].getStr()
  if not containsValue(WORLD_BASIS_STATUSES, basisStatus):
    failInvalid("ONTOVELA basisStatus not in frozen enum")
  if basisStatus == "ready" and not containsValue(REAL_BASIS_ALLOWED_KINDS, stateKind):
    failInvalid("ONTOVELA ready basis requires observed, reported or derived state")
  if stateKind == "observed":
    validateObserved(record, "ONTOVELA assertion")
  var refRecord = newJObject()
  refRecord["id"] = %assertionId
  let assertionRef = mapRef(%"ontovela", %"assertion", refRecord, false)
  result = newJObject()
  result["assertionRef"] = assertionRef
  result["stateKind"] = %stateKind
  result["basisStatus"] = %basisStatus
  if record.hasKey("evidenceRef"):
    result["evidenceRef"] = validateRefNode(record["evidenceRef"], @[], true)

proc mapOntovelaEffect*(recordNode: JsonNode): JsonNode =
  let record = recordObject(recordNode, "ONTOVELA effect")
  let effectId = textField(record, "effectId")
  let stateKind = textField(record, "stateKind")
  if not containsValue(WORLD_STATE_KINDS, stateKind):
    failInvalid("ONTOVELA effect stateKind is required and must be in frozen enum")
  if stateKind == "observed":
    validateObserved(record, "ONTOVELA effect")
  if not record.hasKey("evidenceRef") or not isObject(record["evidenceRef"]):
    failInvalid("ONTOVELA effect requires evidenceRef")
  let evidenceRef = validateRefNode(record["evidenceRef"], @[], true)
  var effectRecord = newJObject()
  effectRecord["id"] = %effectId
  let effectRef = mapRef(%"ontovela", %"effect", effectRecord, false)
  var assertionId = "effect:" & effectId
  if record.hasKey("assertionId") and truthy(record["assertionId"]):
    if not isString(record["assertionId"]):
      failInvalid("ONTOVELA assertionId must be a string")
    assertionId = record["assertionId"].getStr()
  var assertionRecord = newJObject()
  assertionRecord["id"] = %assertionId
  let assertionRef = mapRef(%"ontovela", %"assertion", assertionRecord, false)
  result = newJObject()
  result["effectRef"] = effectRef
  result["assertionRef"] = assertionRef
  result["stateKind"] = %stateKind
  result["evidenceRef"] = evidenceRef

proc mapKelivelaRecord*(recordNode: JsonNode): JsonNode =
  let record = recordObject(recordNode, "Kelivela record")
  var kind = ""
  if record.hasKey("kind") and isString(record["kind"]):
    kind = record["kind"].getStr()
  var kindName = ""
  if kind == "sandbox" or kind == "operation":
    kindName = kind
  else:
    failInvalid("unknown Kelivela mapping kind")
  var mapped = newJObject()
  mapped["id"] = %textField(record, "id")
  let refNode = mapRef(%"kelivela", %kindName, mapped, false)
  result = newJObject()
  result["ref"] = refNode
