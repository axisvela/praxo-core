import std/[json, os, tables]

import praxo/errors
import praxo/jsonutil
import praxo/correlation/api
import ./spec05_cor

proc opt(node: JsonNode, key: string): JsonNode =
  if node.isNil or node.kind != JObject or not node.hasKey(key):
    return nil
  return node[key]

proc optNonNull(node: JsonNode, key: string): JsonNode =
  result = opt(node, key)
  if not result.isNil and result.kind == JNull:
    return nil

proc boolField(node: JsonNode, key: string, fallback: bool = false): bool =
  let value = opt(node, key)
  if value.isNil or value.kind != JBool:
    return fallback
  return value.getBool()

proc dispatch(op: string, data: JsonNode): JsonNode =
  case op
  of "validate":
    return validateSnapshot(opt(data, "snapshot"), boolField(data, "untrusted"))
  of "start_run":
    return startRun(opt(data, "parent"), opt(data, "run_id"),
      optNonNull(data, "session_id"), optNonNull(data, "host"))
  of "start_action":
    return startAction(opt(data, "snapshot"), opt(data, "action_id"))
  of "start_attempt":
    return startAttempt(opt(data, "snapshot"), opt(data, "attempt_id"))
  of "authorize_retry":
    return authorizeRetry(data)
  of "resume_run":
    let relation = if data.hasKey("relation"): data["relation"] else: nil
    return resumeRun(opt(data, "previous"), opt(data, "new_run_id"),
      optNonNull(data, "checkpoint_ref"), relation, optNonNull(data, "host_scope_ref"))
  of "add_causal_link":
    return addCausalLink(opt(data, "snapshot"), opt(data, "link"),
      boolField(data, "untrusted"))
  of "add_domain_ref":
    return addDomainRef(opt(data, "snapshot"), opt(data, "ref"),
      boolField(data, "untrusted"))
  of "resolve_context":
    return resolveContext(opt(data, "explicit"), opt(data, "ambient"),
      boolField(data, "untrusted_explicit"))
  of "project":
    return project(opt(data, "snapshot"), boolField(data, "include_scope_ref"),
      boolField(data, "include_domain_refs"))
  of "validate_traceparent":
    return validateTraceParent(data)
  of "format_traceparent":
    let flags = if data.hasKey("flags"): data["flags"] else: %"01"
    return %formatTraceParent(opt(data, "trace_id"), opt(data, "span_id"), flags)
  of "validate_tracestate":
    return %*parseTraceState(data)
  of "encode_observation":
    let flags = if data.hasKey("flags"): data["flags"] else: %"01"
    return encodeObservation(opt(data, "trace_id"), opt(data, "span_id"),
      flags, opt(data, "tracestate"), opt(data, "traceparent"))
  of "decode_observation":
    return decodeObservation(data)
  of "encode_envelope":
    return encodeEnvelope(opt(data, "snapshot"))
  of "decode_envelope":
    return decodeEnvelopeNode(data)
  of "encode_worker":
    return %encodeWorker(opt(data, "snapshot"))
  of "decode_worker":
    return decodeWorker(opt(data, "payload"))
  of "encode_mcp_meta":
    return encodeMcpMeta(opt(data, "snapshot"))
  of "decode_mcp_meta":
    return decodeMcpMeta(data)
  of "adopt_worker_context":
    return adoptWorkerContext(opt(data, "payload"), opt(data, "local_run_id"),
      optNonNull(data, "session_id"), optNonNull(data, "host_scope_ref"))
  of "adopt_mcp_context":
    return adoptMcpContext(opt(data, "meta"), opt(data, "local_run_id"),
      optNonNull(data, "session_id"), optNonNull(data, "host_scope_ref"))
  of "map_ref":
    return mapRef(opt(data, "product"), opt(data, "kind"), opt(data, "record"),
      boolField(data, "trusted"))
  of "map_nomivela_evidence":
    return mapNomivelaEvidence(opt(data, "record"))
  of "map_eidovela_context":
    return mapEidovelaContext(opt(data, "record"), opt(data, "profile"))
  of "map_symbivela_record":
    return mapSymbivelaRecord(opt(data, "record"))
  of "map_rheovela_record":
    return mapRheovelaRecord(opt(data, "record"))
  of "map_aegivela_record":
    return mapAegivelaRecord(opt(data, "record"))
  of "map_harmovela_envelope":
    return mapHarmovelaEnvelope(opt(data, "record"))
  of "map_ontovela_assertion":
    return mapOntovelaAssertion(opt(data, "record"))
  of "map_ontovela_effect":
    return mapOntovelaEffect(opt(data, "record"))
  of "map_kelivela_record":
    return mapKelivelaRecord(opt(data, "record"))
  else:
    raise newException(ValueError, "unknown vector op: " & op)

proc executeCase(item: JsonNode): JsonNode =
  let op = item["op"].getStr()
  let data = item["input"]
  try:
    let outcome = dispatch(op, data)
    result = %*{"ok": true, "result": outcome}
  except CatchableError as error:
    let code = errorCode(error)
    result = %*{"ok": false, "code": code}

proc runVectorFixture(path: string): int =
  let fixture = parseJsonText(readFile(path))
  if fixture.kind != JObject or fixture["specVersion"].getStr() != CORRELATION_SPEC_VERSION:
    raise newException(ValueError, path & ": invalid fixture root")
  let cases = fixture["cases"]
  if cases.kind != JArray or cases.len == 0:
    raise newException(ValueError, path & ": cases must not be empty")
  var seen = initTable[string, bool]()
  for item in cases.items:
    let id = item["id"].getStr()
    if seen.hasKey(id):
      raise newException(ValueError, path & ": duplicate case id " & id)
    seen[id] = true
    let actual = executeCase(item)
    let expected = item["expect"]
    if not jsonEquals(actual, expected):
      raise newException(ValueError, path & ": case " & id & " expected " &
        encodeJson(expected) & " got " & encodeJson(actual))
  return cases.len

proc runCorFixture(path: string): int =
  let fixture = parseJsonText(readFile(path))
  if fixture.kind != JObject or fixture["specVersion"].getStr() != CORRELATION_SPEC_VERSION:
    raise newException(ValueError, path & ": invalid cor fixture")
  let cases = fixture["cases"]
  if cases.kind != JArray or cases.len == 0:
    raise newException(ValueError, path & ": cor cases must not be empty")
  for item in cases.items:
    let id = item["id"].getStr()
    let input = if item.hasKey("input"): item["input"] else: newJObject()
    let actual = runCorScenario(item["scenario"].getStr(), input)
    let expected = item["expect"]
    if not jsonEquals(actual, expected):
      raise newException(ValueError, path & ": cor case " & id & " expected " &
        encodeJson(expected) & " got " & encodeJson(actual))
  return cases.len

proc findSpecRoot05(): string =
  let envRoot = getEnv("PRAXO_SPEC_ROOT")
  if envRoot.len > 0:
    if dirExists(envRoot / "contract-0.5.0"): return envRoot
    if dirExists(envRoot / "spec" / "contract-0.5.0"): return envRoot / "spec"
    raise newException(ValueError, "PRAXO_SPEC_ROOT missing contract-0.5.0: " & envRoot)
  var cur = getCurrentDir()
  for _ in 0 ..< 10:
    if dirExists(cur / "spec" / "contract-0.5.0"): return cur / "spec"
    if dirExists(cur / "contract-0.5.0"): return cur
    let parent = parentDir(cur)
    if parent == cur: break
    cur = parent
  raise newException(ValueError, "contract-0.5.0 fixtures not found from cwd " & getCurrentDir())

proc runSpec05All*(specRoot: string = ""): int =
  let root = if specRoot.len > 0: specRoot else: findSpecRoot05()
  let contract = if dirExists(root / "contract-0.5.0"): root / "contract-0.5.0" else: root
  var vectorTotal = 0
  for name in ["correlation.json", "propagation.json", "mapping.json"]:
    vectorTotal += runVectorFixture(contract / name)
  let corTotal = runCorFixture(contract / "cor.json")
  if vectorTotal != 56 or corTotal != 24:
    raise newException(ValueError, "unexpected fixture counts: vectors=" &
      $vectorTotal & " cor=" & $corTotal)
  echo "SPEC05-NIM-PASS vectors=", vectorTotal, " cor=", corTotal
  return 0

when isMainModule:
  discard runSpec05All()


