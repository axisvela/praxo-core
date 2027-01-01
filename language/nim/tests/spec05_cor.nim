import std/[json, strutils, tables]
import praxo/correlation/api
import praxo/jsonutil

proc opt(node: JsonNode, key: string): JsonNode =
  if node.isNil or node.kind != JObject or not node.hasKey(key):
    return nil
  return node[key]

proc optNonNull(node: JsonNode, key: string): JsonNode =
  result = opt(node, key)
  if not result.isNil and result.kind == JNull:
    return nil

proc codeOf(body: proc()) : string =
  try:
    body()
  except CatchableError as error:
    return correlationErrorCode(error)
  return "ok"

proc codeFor(fn: proc(): JsonNode): string =
  try:
    discard fn()
  except CatchableError as error:
    return correlationErrorCode(error)
  return "ok"

proc scenarioConcurrentRuns(data: JsonNode): JsonNode =
  var runs = newJArray()
  var actions = newJArray()
  var attempts = newJArray()
  var sessions = newJArray()
  var distinctFlag = true
  var seenRuns = initTable[string, bool]()
  var seenAttempts = initTable[string, bool]()
  for row in data["runs"].items:
    var snap = startRun(nil, row["id"], row["session"])
    snap = startAction(snap, row["action"])
    snap = startAttempt(snap, row["attempt"])
    let rid = snap["runId"].getStr()
    let aid = snap["actionId"].getStr()
    let tid = snap["attemptId"].getStr()
    let sid = snap["sessionId"].getStr()
    if seenRuns.hasKey(rid): distinctFlag = false
    if seenAttempts.hasKey(tid): distinctFlag = false
    seenRuns[rid] = true
    seenAttempts[tid] = true
    runs.add(%rid)
    actions.add(%aid)
    attempts.add(%tid)
    sessions.add(%sid)
  result = %*{
    "runIds": runs, "actionIds": actions, "attemptIds": attempts,
    "sessions": sessions, "distinct": distinctFlag
  }

proc scenarioSameAction(data: JsonNode): JsonNode =
  var snap = startRun(nil, %"run-1")
  snap = startAction(snap, %"action-1")
  var first = startAttempt(snap, %"att-1")
  first = addCausalLink(first, %*{"type": "evaluated-by", "target": %*{
    "source": "aegivela", "type": "policyEvaluation", "id": "eval-1"}})
  var second = startAttempt(first, %"att-2")
  second = addCausalLink(second, %*{"type": "evaluated-by", "target": %*{
    "source": "aegivela", "type": "policyEvaluation", "id": "eval-2"}})
  var evaluationIds = newJArray()
  for link in second["causalLinks"].items:
    evaluationIds.add(link["target"]["id"])
  result = %*{
    "actionId": second["actionId"],
    "attemptIds": %*[first["attemptId"], second["attemptId"]],
    "evaluationIds": evaluationIds
  }

proc scenarioDelegationFanIn(data: JsonNode): JsonNode =
  let root = startRun(nil, data["root"])
  var children = newJArray()
  var childRuns: seq[JsonNode] = @[]
  for child in data["children"].items:
    let value = startRun(root, child)
    childRuns.add(value)
    children.add(value)
  var joined = root
  for child in childRuns:
    joined = addCausalLink(joined, %*{"type": "links-run", "target": %*{
      "source": "praxo-core", "type": "run", "id": child["runId"]}})
  var parentRunIds = newJArray()
  var rootRunIds = newJArray()
  for child in childRuns:
    parentRunIds.add(child["parentRunId"])
    rootRunIds.add(child["rootRunId"])
  var joinTargets = newJArray()
  for link in joined["causalLinks"].items:
    joinTargets.add(link["target"]["id"])
  result = %*{
    "parentRunIds": parentRunIds, "rootRunIds": rootRunIds,
    "joinTargets": joinTargets
  }

proc scenarioWorkerRetryResume(data: JsonNode): JsonNode =
  let parent = validateSnapshot(%*{
    "runId": "run-parent", "rootRunId": "run-parent", "sessionId": "sess-1",
    "scopeRef": {"source": "host", "type": "scope", "id": "scope-1", "verified": true},
    "attemptId": "attempt-old"
  })
  let encoded = encodeWorker(parent)
  let adopted = adoptWorkerContext(%encoded, %"run-worker")
  let attempt = startAttempt(startAction(adopted, %"action-worker"), %"att-worker")
  let resumed = resumeRun(attempt, %"run-worker-resumed", %*{
    "source": "store", "type": "checkpoint", "id": "ckpt-w"})
  var linkTypes = newJArray()
  for link in adopted["causalLinks"].items:
    linkTypes.add(link["type"])
  var resumedTypes = newJArray()
  for link in resumed["causalLinks"].items:
    resumedTypes.add(link["type"])
  result = %*{
    "localRun": adopted["runId"],
    "localRoot": adopted["rootRunId"],
    "attemptIdPreserved": adopted.hasKey("attemptId"),
    "linkTypes": linkTypes,
    "resumedRun": resumed["runId"],
    "resumedTypes": resumedTypes,
    "oldAttemptVisible": resumed.hasKey("attemptId")
  }

proc scenarioHumanVsPolicy(data: JsonNode): JsonNode =
  var snap = startRun(nil, %"run-1")
  let links = [
    %*{"type": "authorized-by", "target": {"source": "aegivela", "type": "policyDecision", "id": "dec-1"}},
    %*{"type": "approved-by", "target": {"source": "symbivela", "type": "approval", "id": "appr-1"}},
    %*{"type": "human-decided-by", "target": {"source": "symbivela", "type": "humanDecision", "id": "hd-1"}}
  ]
  for link in links:
    snap = addCausalLink(snap, link)
  var linkTypes = newJArray()
  var targetTypes = newJArray()
  for link in snap["causalLinks"].items:
    linkTypes.add(link["type"])
    targetTypes.add(link["target"]["type"])
  result = %*{"linkTypes": linkTypes, "targetTypes": targetTypes}

proc scenarioEffectUnknown(data: JsonNode): JsonNode =
  let unknown = authorizeRetry(%*{"effectCertainty": "unknown"})
  let reconciled = authorizeRetry(%*{
    "effectCertainty": "unknown", "reconciled": true, "effectConfirmedAbsent": true})
  let committed = authorizeRetry(%*{"effectCertainty": "committed"})
  result = %*{"unknown": unknown, "reconciled": reconciled, "committed": committed}

proc scenarioOtelOff(data: JsonNode): JsonNode =
  let missing = codeFor(proc(): JsonNode =
    decodeObservation(%*{"baggage": "tenant=secret"}))
  var snap = startRun(nil, %"run-1")
  snap = addCausalLink(snap, %*{"type": "observes", "target": %*{
    "source": "kelivela", "type": "receipt", "id": "r-1"}})
  result = %*{
    "missingTrace": missing,
    "linkCount": snap["causalLinks"].len,
    "observationRequired": false
  }

proc scenarioForgedIdentity(data: JsonNode): JsonNode =
  let unknown = codeFor(proc(): JsonNode =
    validateSnapshot(%*{"runId": "run-1", "tenantId": "forged"}))
  let missing = codeFor(proc(): JsonNode =
    decodeObservation(%*{"traceparent": "00-" & "0".repeat(32) & "-" & "1".repeat(16) & "-01"}))
  let refNode = validateRef(%*{"source": "host", "type": "scope", "id": "scope-1", "verified": true},
    @[], true)
  let decoded = decodeObservation(%*{
    "traceparent": "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
    "baggage": "tenant=forged"})
  result = %*{
    "unknownField": unknown,
    "forgedTrace": missing,
    "verified": refNode["verified"],
    "baggageDropped": not decoded.hasKey("baggage")
  }

proc scenarioDuplicateEvents(data: JsonNode): JsonNode =
  var snap = startRun(nil, %"run-1")
  let link = %*{"type": "observes", "target": %*{
    "source": "kelivela", "type": "receipt", "id": "r-1"}}
  let refNode = %*{"source": "ontovela", "type": "assertion", "id": "a-1"}
  snap = addCausalLink(snap, link)
  snap = addCausalLink(snap, link)
  snap = addDomainRef(snap, refNode)
  snap = addDomainRef(snap, refNode)
  let duplicateLinks = snap["causalLinks"].len
  let duplicateRefs = snap["domainRefs"].len
  snap = addCausalLink(snap, %*{"type": "observes", "target": %*{
    "source": "ontovela", "type": "assertion", "id": "a-late"}})
  result = %*{
    "duplicateLinks": duplicateLinks, "duplicateRefs": duplicateRefs,
    "afterLateLink": snap["causalLinks"].len
  }

proc scenarioKelivelaCancel(data: JsonNode): JsonNode =
  let mapped = mapOntovelaEffect(%*{
    "effectId": "effect-1", "stateKind": "inferred",
    "effectCertainty": "unknown",
    "evidenceRef": {"source": "kelivela", "type": "receipt", "id": "rcpt-1"},
    "cancelRequested": true, "cleanupConfirmed": false
  })
  result = %*{
    "stateKind": mapped["stateKind"],
    "effectType": mapped["effectRef"]["type"],
    "reportedStopped": mapped.hasKey("cleanupConfirmed") and mapped["cleanupConfirmed"].getBool()
  }

proc scenarioCrossLanguageModel(data: JsonNode): JsonNode =
  let first = %*{"runId": "run-1", "rootRunId": "run-1", "sessionId": "s-1"}
  let second = %*{"sessionId": "s-1", "rootRunId": "run-1", "runId": "run-1"}
  let canonicalSame = canonicalJson(validateSnapshot(first)) ==
    canonicalJson(validateSnapshot(second))
  let projectionSame = jsonEquals(project(first), project(second))
  result = %*{
    "canonicalStable": canonicalSame, "projectionStable": projectionSame,
    "nativeParityClaimed": false
  }

proc scenarioSamplingUnknown(data: JsonNode): JsonNode =
  let unsampled = decodeObservation(%*{
    "traceparent": "00-0123456789abcdef0123456789abcdef-0123456789abcdef-00"})
  let sampled = decodeObservation(%*{
    "traceparent": "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"})
  let retry = authorizeRetry(%*{"effectCertainty": "unknown"})
  result = %*{
    "unsampledTraceValid": unsampled["traceId"].getStr() ==
      "0123456789abcdef0123456789abcdef",
    "sampled": %*[unsampled["sampled"], sampled["sampled"]],
    "unknownRetryAllow": retry["allowRetry"]
  }

proc scenarioOtlpPayload(data: JsonNode): JsonNode =
  result = %*{
    "status": "not-run-in-core-model",
    "requires": "adapter lifecycle OTLP collector harness"
  }

proc scenarioMissingContext(data: JsonNode): JsonNode =
  let observation = codeFor(proc(): JsonNode = decodeObservation(newJObject()))
  let worker = codeFor(proc(): JsonNode = decodeWorker(
    %"{\"kind\":\"praxo/correlation\",\"version\":\"0.5.0\",\"runId\":\"run-1\"}"))
  result = %*{"observation": observation, "worker": worker}

proc scenarioIdentitySeparation(data: JsonNode): JsonNode =
  let first = mapEidovelaContext(%*{
    "issuer": "https://idp-a.example", "namespace": "ns-a",
    "subjectRef": {"id": "agent-1"}}, %"v3")
  let second = mapEidovelaContext(%*{
    "issuer": "https://idp-b.example", "namespace": "ns-b",
    "subjectRef": {"id": "agent-1"}}, %"v3")
  result = %*{
    "distinct": first["principalRef"]["id"].getStr() != second["principalRef"]["id"].getStr(),
    "issuers": %*[first["issuer"], second["issuer"]]
  }

proc scenarioEpochChange(data: JsonNode): JsonNode =
  let first = mapRef(%"nomivela", %"registryAgent", %*{
    "id": "agent-1", "version": "epoch-1"})
  let second = mapRef(%"nomivela", %"registryAgent", %*{
    "id": "agent-1", "version": "epoch-2"})
  var snap = startRun(nil, %"run-1")
  let action = startAction(snap, %"action-1")
  let att1 = startAttempt(startAttempt(action, %"att-1"), %"att-2")
  let attempts = %*[
    startAttempt(action, %"att-1")["attemptId"],
    att1["attemptId"]
  ]
  result = %*{
    "distinctEpochRefs": (if refKey(first) != refKey(second): 1 else: 0),
    "attempts": attempts
  }

proc scenarioNomivelaEvidence(data: JsonNode): JsonNode =
  var snap = startRun(nil, %"run-1")
  let one = mapNomivelaEvidence(%*{"source": "registry-a", "correlationId": "c-1"})
  let two = mapNomivelaEvidence(%*{"source": "registry-b", "correlationId": "c-1"})
  snap = addDomainRef(addDomainRef(snap, one), two)
  let distinctFacts = snap["domainRefs"].len
  snap = addDomainRef(snap, one)
  result = %*{
    "distinctFacts": distinctFacts,
    "redeliveryCount": snap["domainRefs"].len - 1
  }

proc scenarioEidovelaProfiles(data: JsonNode): JsonNode =
  let v3 = mapEidovelaContext(%*{
    "issuer": "idp", "namespace": "ns-1", "subjectRef": {"id": "user-1"}}, %"v3")
  let v2 = mapEidovelaContext(%*{
    "issuer": "idp", "subjectRef": {"id": "user-1"}, "tenant_id": "legacy"}, %"v2")
  let rejected = codeFor(proc(): JsonNode = mapEidovelaContext(%*{
    "issuer": "idp", "namespace": "ns-1", "tenant_id": "legacy",
    "subjectRef": {"id": "user-1"}}, %"v3"))
  result = %*{
    "v3Namespace": v3["namespace"],
    "v2Namespace": v2["namespace"],
    "v2RawTenant": v2["rawTenantClaim"],
    "v3LegacyRejected": rejected
  }

proc scenarioOntovelaTwinAgent(data: JsonNode): JsonNode =
  let twin = mapRef(%"ontovela", %"twin", %*{"id": "agent-1"})
  let agent = mapRef(%"nomivela", %"registryAgent", %*{"id": "agent-1"})
  let observed = codeFor(proc(): JsonNode = mapOntovelaAssertion(%*{
    "id": "assert-1", "source": "unverified", "stateKind": "observed",
    "sourceVerified": false, "sourceClass": "independent-observer",
    "evidenceRef": {"source": "kelivela", "type": "receipt", "id": "r-1"}}))
  result = %*{
    "refsDistinct": refKey(twin) != refKey(agent),
    "unauthorizedObserved": observed
  }

proc scenarioBitemporalVersions(data: JsonNode): JsonNode =
  var snap = startRun(nil, %"run-1")
  let one = %*{"source": "aegivela", "type": "policyDecision", "id": "dec-1", "version": "1"}
  let two = %*{"source": "aegivela", "type": "policyDecision", "id": "dec-1", "version": "2"}
  snap = addDomainRef(addDomainRef(snap, one), two)
  var versions = newJArray()
  for refNode in snap["domainRefs"].items:
    versions.add(refNode["version"])
  result = %*{"distinctVersions": snap["domainRefs"].len, "versions": versions}

proc scenarioApprovalStateChange(data: JsonNode): JsonNode =
  var snap = startRun(nil, %"run-1")
  snap = addCausalLink(snap, %*{"type": "approved-by", "target": %*{
    "source": "symbivela", "type": "approval", "id": "appr-1"}})
  let stale = mapOntovelaAssertion(%*{
    "id": "assert-1", "source": "sensor", "stateKind": "observed",
    "basisStatus": "stale", "sourceVerified": true,
    "sourceClass": "independent-observer",
    "evidenceRef": {"source": "kelivela", "type": "receipt", "id": "r-1"}})
  snap = addCausalLink(snap, %*{"type": "evaluated-by", "target": %*{
    "source": "aegivela", "type": "policyEvaluation", "id": "eval-2"}})
  var linkTypes = newJArray()
  for link in snap["causalLinks"].items:
    linkTypes.add(link["type"])
  result = %*{"basisStatus": stale["basisStatus"], "linkTypes": linkTypes}

proc scenarioStateKindEffect(data: JsonNode): JsonNode =
  let mapped = mapOntovelaEffect(%*{
    "effectId": "effect-1", "stateKind": "simulated",
    "evidenceRef": {"source": "kelivela", "type": "receipt", "id": "r-1"}})
  let retry = authorizeRetry(%*{"effectCertainty": "unknown"})
  result = %*{
    "stateKind": mapped["stateKind"],
    "effectType": mapped["effectRef"]["type"],
    "unknownRetryAllow": retry["allowRetry"]
  }

proc scenarioWorldIngest(data: JsonNode): JsonNode =
  let mapped = mapOntovelaEffect(%*{
    "effectId": "effect-1", "stateKind": "reported",
    "evidenceRef": {"source": "kelivela", "type": "receipt", "id": "r-1"}})
  var snap = startRun(nil, %"run-1")
  snap = addDomainRef(snap, mapped["effectRef"])
  snap = addDomainRef(snap, mapped["effectRef"])
  let effects = snap["domainRefs"].len
  snap = addDomainRef(snap, %*{
    "source": "ontovela", "type": "assertion", "id": "effect:effect-1"})
  snap = addDomainRef(snap, %*{
    "source": "ontovela", "type": "assertion", "id": "effect:effect-1:alt"})
  result = %*{
    "sameEffectCount": effects,
    "assertionCount": snap["domainRefs"].len - effects
  }

proc scenarioTraceVsWorld(data: JsonNode): JsonNode =
  let decoded = decodeObservation(%*{
    "traceparent": "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"})
  let envelope = mapHarmovelaEnvelope(%*{
    "id": "env-1", "source": "symbivela",
    "causation_id": "env-0", "correlation_id": "corr-1"})
  let traceLinks = if decoded.hasKey("causalLinks"): decoded["causalLinks"].len else: 0
  let causationLinks = envelope["causalLinks"].len
  result = %*{
    "traceLinks": traceLinks,
    "causationLinks": causationLinks,
    "causationType": envelope["causalLinks"][0]["type"]
  }

proc runCorScenario*(scenario: string, input: JsonNode): JsonNode =
  case scenario
  of "concurrent_runs": return scenarioConcurrentRuns(input)
  of "same_action": return scenarioSameAction(input)
  of "delegation_fan_in": return scenarioDelegationFanIn(input)
  of "worker_retry_resume": return scenarioWorkerRetryResume(input)
  of "human_vs_policy": return scenarioHumanVsPolicy(input)
  of "effect_unknown": return scenarioEffectUnknown(input)
  of "otel_off": return scenarioOtelOff(input)
  of "forged_identity": return scenarioForgedIdentity(input)
  of "duplicate_events": return scenarioDuplicateEvents(input)
  of "kelivela_cancel": return scenarioKelivelaCancel(input)
  of "cross_language_model": return scenarioCrossLanguageModel(input)
  of "sampling_unknown": return scenarioSamplingUnknown(input)
  of "otlp_payload": return scenarioOtlpPayload(input)
  of "missing_context": return scenarioMissingContext(input)
  of "identity_separation": return scenarioIdentitySeparation(input)
  of "epoch_change": return scenarioEpochChange(input)
  of "nomivela_evidence": return scenarioNomivelaEvidence(input)
  of "eidovela_profiles": return scenarioEidovelaProfiles(input)
  of "ontovela_twin_agent": return scenarioOntovelaTwinAgent(input)
  of "bitemporal_versions": return scenarioBitemporalVersions(input)
  of "approval_state_change": return scenarioApprovalStateChange(input)
  of "state_kind_effect": return scenarioStateKindEffect(input)
  of "world_ingest": return scenarioWorldIngest(input)
  of "trace_vs_world": return scenarioTraceVsWorld(input)
  else: raise newException(ValueError, "unknown cor scenario " & scenario)



