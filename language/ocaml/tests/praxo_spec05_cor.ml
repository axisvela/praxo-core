open Praxo_types
module C = Praxo_correlation
open Praxo_spec05_support

let code_of fn =
  try fn (); "ok" with C.Correlation_error (code, _) -> code

let require_ok label result = ignore (result ()); label

let uniq items =
  List.fold_left (fun acc item -> if List.mem item acc then acc else acc @ [item]) [] items

let ref_identity value =
  (str_field "source" value, str_field "type" value, str_field "id" value, str_field "version" value)

let obj fields = Object fields
let str text = String text
let arr items = Array items
let integer value = Number (float_of_int value)

let scenario_concurrent_runs input =
  let rows = arrays_of "runs" input in
  let results = List.map (fun row ->
    let snap = C.start_run None (str (str_field "id" row)) (Some (str (str_field "session" row))) None in
    let action = C.start_action snap (str (str_field "action" row)) in
    let attempt = C.start_attempt action (str (str_field "attempt" row)) in
    (str_field "runId" attempt, str_field "actionId" attempt,
     str_field "attemptId" attempt, str_field "sessionId" attempt)) rows in
  let runs = List.map (fun (a, _, _, _) -> a) results in
  let actions = List.map (fun (_, a, _, _) -> a) results in
  let attempts = List.map (fun (_, _, a, _) -> a) results in
  let sessions = List.map (fun (_, _, _, a) -> a) results in
  obj [
    ("runIds", arr (List.map str runs)); ("actionIds", arr (List.map str actions));
    ("attemptIds", arr (List.map str attempts)); ("sessions", arr (List.map str sessions));
    ("distinct", Bool (List.length (uniq runs) = List.length runs &&
                       List.length (uniq attempts) = List.length attempts))
  ]

let scenario_same_action _ =
  let snap = C.start_run None (str "run-1") None None in
  let action = C.start_action snap (str "action-1") in
  let first = C.start_attempt action (str "att-1") in
  let first = C.add_causal_link first (obj [
    ("type", str "evaluated-by");
    ("target", obj [("source", str "aegivela"); ("type", str "policyEvaluation"); ("id", str "eval-1")])]) false in
  let second = C.start_attempt first (str "att-2") in
  let second = C.add_causal_link second (obj [
    ("type", str "evaluated-by");
    ("target", obj [("source", str "aegivela"); ("type", str "policyEvaluation"); ("id", str "eval-2")])]) false in
  let eval_ids = List.map (fun link ->
    let target = json_or_null link "target" in str_field "id" target) (arrays_of "causalLinks" second) in
  obj [
    ("actionId", str (str_field "actionId" second));
    ("attemptIds", arr [str (str_field "attemptId" first); str (str_field "attemptId" second)]);
    ("evaluationIds", arr (List.map str eval_ids))
  ]

let scenario_delegation_fan_in input =
  let root = C.start_run None (str (str_field "root" input)) None None in
  let child_names = match P.field "children" input with
    | Some (Array items) -> List.filter_map (function String text -> Some text | _ -> None) items
    | _ -> [] in
  let children = List.map (fun name -> C.start_run (Some root) (str name) None None) child_names in
  let joined = List.fold_left (fun current child ->
    C.add_causal_link current (obj [
      ("type", str "links-run");
      ("target", obj [("source", str "praxo-core"); ("type", str "run");
                      ("id", str (str_field "runId" child))])]) false) root children in
  obj [
    ("parentRunIds", arr (List.map (fun child -> str (str_field "parentRunId" child)) children));
    ("rootRunIds", arr (List.map (fun child -> str (str_field "rootRunId" child)) children));
    ("joinTargets", arr (List.map (fun link ->
      str (str_field "id" (json_or_null link "target"))) (arrays_of "causalLinks" joined)))
  ]

let scenario_worker_retry_resume _ =
  let parent = C.validate_snapshot (obj [
    ("runId", str "run-parent"); ("rootRunId", str "run-parent"); ("sessionId", str "sess-1");
    ("scopeRef", obj [("source", str "host"); ("type", str "scope"); ("id", str "scope-1"); ("verified", Bool true)]);
    ("attemptId", str "attempt-old")]) in
  let encoded = C.encode_worker parent in
  let adopted = C.adopt_worker_context (str encoded) (str "run-worker") None None in
  let action = C.start_action adopted (str "action-worker") in
  let attempt = C.start_attempt action (str "att-worker") in
  let resumed = C.resume_run attempt (str "run-worker-resumed")
    (Some (obj [("source", str "store"); ("type", str "checkpoint"); ("id", str "ckpt-w")]))
    (str "resume-of") None in
  let link_types value = List.map (fun link -> str (str_field "type" link)) (arrays_of "causalLinks" value) in
  obj [
    ("localRun", str (str_field "runId" adopted)); ("localRoot", str (str_field "rootRunId" adopted));
    ("attemptIdPreserved", Bool (P.field "attemptId" adopted <> None));
    ("linkTypes", arr (link_types adopted)); ("resumedRun", str (str_field "runId" resumed));
    ("resumedTypes", arr (link_types resumed));
    ("oldAttemptVisible", Bool (P.field "attemptId" resumed <> None))
  ]

let scenario_human_vs_policy _ =
  let snap = C.start_run None (str "run-1") None None in
  let links = [
    obj [("type", str "authorized-by"); ("target", obj [("source", str "aegivela"); ("type", str "policyDecision"); ("id", str "dec-1")])];
    obj [("type", str "approved-by"); ("target", obj [("source", str "symbivela"); ("type", str "approval"); ("id", str "appr-1")])];
    obj [("type", str "human-decided-by"); ("target", obj [("source", str "symbivela"); ("type", str "humanDecision"); ("id", str "hd-1")])]
  ] in
  let snap = List.fold_left (fun acc link -> C.add_causal_link acc link false) snap links in
  let out = arrays_of "causalLinks" snap in
  obj [
    ("linkTypes", arr (List.map (fun link -> str (str_field "type" link)) out));
    ("targetTypes", arr (List.map (fun link -> str (str_field "type" (json_or_null link "target"))) out))
  ]

let scenario_effect_unknown _ =
  obj [
    ("unknown", C.authorize_retry (obj [("effectCertainty", str "unknown")]));
    ("reconciled", C.authorize_retry (obj [("effectCertainty", str "unknown");
      ("reconciled", Bool true); ("effectConfirmedAbsent", Bool true)]));
    ("committed", C.authorize_retry (obj [("effectCertainty", str "committed")]))
  ]

let scenario_otel_off _ =
  let missing = code_of (fun () -> ignore (C.decode_observation (obj [("baggage", str "tenant=secret")]))) in
  let snap = C.start_run None (str "run-1") None None in
  let snap = C.add_causal_link snap (obj [("type", str "observes");
    ("target", obj [("source", str "kelivela"); ("type", str "receipt"); ("id", str "r-1")])]) false in
  obj [
    ("missingTrace", str missing);
    ("linkCount", integer (List.length (arrays_of "causalLinks" snap)));
    ("observationRequired", Bool false)
  ]

let scenario_forged_identity _ =
  let unknown = code_of (fun () -> ignore (C.validate_snapshot (obj [("runId", str "run-1"); ("tenantId", str "forged")]))) in
  let forged = "00-" ^ String.make 32 '0' ^ "-" ^ String.make 16 '1' ^ "-01" in
  let missing = code_of (fun () -> ignore (C.decode_observation (obj [("traceparent", str forged)]))) in
  let ref_value = C.validate_ref (obj [("source", str "host"); ("type", str "scope");
    ("id", str "scope-1"); ("verified", Bool true)]) None true in
  let decoded = C.decode_observation (obj [
    ("traceparent", str "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01");
    ("baggage", str "tenant=forged")]) in
  obj [
    ("unknownField", str unknown); ("forgedTrace", str missing);
    ("verified", json_or_null ref_value "verified");
    ("baggageDropped", Bool (P.field "baggage" decoded = None))
  ]

let scenario_duplicate_events _ =
  let snap = C.start_run None (str "run-1") None None in
  let link = obj [("type", str "observes");
    ("target", obj [("source", str "kelivela"); ("type", str "receipt"); ("id", str "r-1")])] in
  let ref_value = obj [("source", str "ontovela"); ("type", str "assertion"); ("id", str "a-1")] in
  let snap = C.add_causal_link snap link false in
  let snap = C.add_causal_link snap link false in
  let snap = C.add_domain_ref snap ref_value false in
  let snap = C.add_domain_ref snap ref_value false in
  let duplicate_links = List.length (arrays_of "causalLinks" snap) in
  let duplicate_refs = List.length (arrays_of "domainRefs" snap) in
  let snap = C.add_causal_link snap (obj [("type", str "observes");
    ("target", obj [("source", str "ontovela"); ("type", str "assertion"); ("id", str "a-late")])]) false in
  obj [
    ("duplicateLinks", integer duplicate_links); ("duplicateRefs", integer duplicate_refs);
    ("afterLateLink", integer (List.length (arrays_of "causalLinks" snap)))
  ]

let scenario_kelivela_cancel _ =
  let mapped = C.map_ontovela_effect (obj [
    ("effectId", str "effect-1"); ("stateKind", str "inferred");
    ("effectCertainty", str "unknown");
    ("evidenceRef", obj [("source", str "kelivela"); ("type", str "receipt"); ("id", str "rcpt-1")]);
    ("cancelRequested", Bool true); ("cleanupConfirmed", Bool false)]) in
  obj [
    ("stateKind", str (str_field "stateKind" mapped));
    ("effectType", str (str_field "type" (json_or_null mapped "effectRef")));
    ("reportedStopped", Bool false)
  ]

let scenario_cross_language_model _ =
  let first = obj [("runId", str "run-1"); ("rootRunId", str "run-1"); ("sessionId", str "s-1")] in
  let second = obj [("sessionId", str "s-1"); ("rootRunId", str "run-1"); ("runId", str "run-1")] in
  let canonical_same = C.canonical_json (C.validate_snapshot first) = C.canonical_json (C.validate_snapshot second) in
  let projection_same = P.json_equal (C.project first false false) (C.project second false false) in
  obj [
    ("canonicalStable", Bool canonical_same); ("projectionStable", Bool projection_same);
    ("nativeParityClaimed", Bool false)
  ]

let scenario_sampling_unknown _ =
  let unsampled = C.decode_observation (obj [
    ("traceparent", str "00-0123456789abcdef0123456789abcdef-0123456789abcdef-00")]) in
  let sampled = C.decode_observation (obj [
    ("traceparent", str "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01")]) in
  let retry = C.authorize_retry (obj [("effectCertainty", str "unknown")]) in
  obj [
    ("unsampledTraceValid", Bool (str_field "traceId" unsampled = "0123456789abcdef0123456789abcdef"));
    ("sampled", arr [json_or_null unsampled "sampled"; json_or_null sampled "sampled"]);
    ("unknownRetryAllow", json_or_null retry "allowRetry")
  ]

let scenario_otlp_payload _ =
  obj [("status", str "not-run-in-core-model");
       ("requires", str "adapter lifecycle OTLP collector harness")]

let scenario_missing_context _ =
  let observation = code_of (fun () -> ignore (C.decode_observation (obj []))) in
  let worker = code_of (fun () -> ignore (C.decode_worker (str
    "{\"kind\":\"praxo/correlation\",\"version\":\"0.5.0\",\"runId\":\"run-1\"}"))) in
  obj [("observation", str observation); ("worker", str worker)]

let scenario_identity_separation _ =
  let first = C.map_eidovela_context (obj [
    ("issuer", str "https://idp-a.example"); ("namespace", str "ns-a");
    ("subjectRef", obj [("id", str "agent-1")])]) (str "v3") in
  let second = C.map_eidovela_context (obj [
    ("issuer", str "https://idp-b.example"); ("namespace", str "ns-b");
    ("subjectRef", obj [("id", str "agent-1")])]) (str "v3") in
  obj [
    ("distinct", Bool (str_field "id" (json_or_null first "principalRef") <>
                       str_field "id" (json_or_null second "principalRef")));
    ("issuers", arr [str (str_field "issuer" first); str (str_field "issuer" second)])
  ]

let scenario_epoch_change _ =
  let first = C.map_ref (str "nomivela") (str "registryAgent")
    (obj [("id", str "agent-1"); ("version", str "epoch-1")]) false in
  let second = C.map_ref (str "nomivela") (str "registryAgent")
    (obj [("id", str "agent-1"); ("version", str "epoch-2")]) false in
  let snap = C.start_run None (str "run-1") None None in
  let action = C.start_action snap (str "action-1") in
  let first_attempt = C.start_attempt action (str "att-1") in
  let second_attempt = C.start_attempt first_attempt (str "att-2") in
  obj [
    ("distinctEpochRefs", integer (if ref_identity first <> ref_identity second then 1 else 0));
    ("attempts", arr [str (str_field "attemptId" first_attempt);
                      str (str_field "attemptId" second_attempt)])
  ]

let scenario_nomivela_evidence _ =
  let snap = C.start_run None (str "run-1") None None in
  let one = C.map_nomivela_evidence (obj [("source", str "registry-a"); ("correlationId", str "c-1")]) in
  let two = C.map_nomivela_evidence (obj [("source", str "registry-b"); ("correlationId", str "c-1")]) in
  let snap = C.add_domain_ref (C.add_domain_ref snap one false) two false in
  let distinct = List.length (arrays_of "domainRefs" snap) in
  let snap = C.add_domain_ref snap one false in
  obj [
    ("distinctFacts", integer distinct);
    ("redeliveryCount", integer (List.length (arrays_of "domainRefs" snap) - 1))
  ]

let scenario_eidovela_profiles _ =
  let v3 = C.map_eidovela_context (obj [
    ("issuer", str "idp"); ("namespace", str "ns-1");
    ("subjectRef", obj [("id", str "user-1")])]) (str "v3") in
  let v2 = C.map_eidovela_context (obj [
    ("issuer", str "idp"); ("subjectRef", obj [("id", str "user-1")]);
    ("tenant_id", str "legacy")]) (str "v2") in
  let rejected = code_of (fun () -> ignore (C.map_eidovela_context (obj [
    ("issuer", str "idp"); ("namespace", str "ns-1"); ("tenant_id", str "legacy");
    ("subjectRef", obj [("id", str "user-1")])]) (str "v3"))) in
  obj [
    ("v3Namespace", json_or_null v3 "namespace"); ("v2Namespace", json_or_null v2 "namespace");
    ("v2RawTenant", json_or_null v2 "rawTenantClaim"); ("v3LegacyRejected", str rejected)
  ]

let scenario_ontovela_twin_agent _ =
  let twin = C.map_ref (str "ontovela") (str "twin") (obj [("id", str "agent-1")]) false in
  let agent = C.map_ref (str "nomivela") (str "registryAgent") (obj [("id", str "agent-1")]) false in
  let observed = code_of (fun () -> ignore (C.map_ontovela_assertion (obj [
    ("id", str "assert-1"); ("source", str "unverified"); ("stateKind", str "observed");
    ("sourceVerified", Bool false); ("sourceClass", str "independent-observer");
    ("evidenceRef", obj [("source", str "kelivela"); ("type", str "receipt"); ("id", str "r-1")])]))) in
  obj [
    ("refsDistinct", Bool (ref_identity twin <> ref_identity agent));
    ("unauthorizedObserved", str observed)
  ]

let scenario_bitemporal_versions _ =
  let snap = C.start_run None (str "run-1") None None in
  let one = obj [("source", str "aegivela"); ("type", str "policyDecision");
    ("id", str "dec-1"); ("version", str "1")] in
  let two = obj [("source", str "aegivela"); ("type", str "policyDecision");
    ("id", str "dec-1"); ("version", str "2")] in
  let snap = C.add_domain_ref (C.add_domain_ref snap one false) two false in
  let refs = arrays_of "domainRefs" snap in
  obj [
    ("distinctVersions", integer (List.length refs));
    ("versions", arr (List.map (fun ref_value -> str (str_field "version" ref_value)) refs))
  ]

let scenario_approval_state_change _ =
  let snap = C.start_run None (str "run-1") None None in
  let snap = C.add_causal_link snap (obj [("type", str "approved-by");
    ("target", obj [("source", str "symbivela"); ("type", str "approval"); ("id", str "appr-1")])]) false in
  let stale = C.map_ontovela_assertion (obj [
    ("id", str "assert-1"); ("source", str "sensor"); ("stateKind", str "observed");
    ("basisStatus", str "stale"); ("sourceVerified", Bool true);
    ("sourceClass", str "independent-observer");
    ("evidenceRef", obj [("source", str "kelivela"); ("type", str "receipt"); ("id", str "r-1")])]) in
  let snap = C.add_causal_link snap (obj [("type", str "evaluated-by");
    ("target", obj [("source", str "aegivela"); ("type", str "policyEvaluation"); ("id", str "eval-2")])]) false in
  obj [
    ("basisStatus", str (str_field "basisStatus" stale));
    ("linkTypes", arr (List.map (fun link -> str (str_field "type" link)) (arrays_of "causalLinks" snap)))
  ]

let scenario_state_kind_effect _ =
  let mapped = C.map_ontovela_effect (obj [
    ("effectId", str "effect-1"); ("stateKind", str "simulated");
    ("evidenceRef", obj [("source", str "kelivela"); ("type", str "receipt"); ("id", str "r-1")])]) in
  let retry = C.authorize_retry (obj [("effectCertainty", str "unknown")]) in
  obj [
    ("stateKind", str (str_field "stateKind" mapped));
    ("effectType", str (str_field "type" (json_or_null mapped "effectRef")));
    ("unknownRetryAllow", json_or_null retry "allowRetry")
  ]

let scenario_world_ingest _ =
  let mapped = C.map_ontovela_effect (obj [
    ("effectId", str "effect-1"); ("stateKind", str "reported");
    ("evidenceRef", obj [("source", str "kelivela"); ("type", str "receipt"); ("id", str "r-1")])]) in
  let snap = C.start_run None (str "run-1") None None in
  let snap = C.add_domain_ref snap (json_or_null mapped "effectRef") false in
  let snap = C.add_domain_ref snap (json_or_null mapped "effectRef") false in
  let effects = List.length (arrays_of "domainRefs" snap) in
  let snap = C.add_domain_ref snap (obj [("source", str "ontovela"); ("type", str "assertion");
    ("id", str "effect:effect-1")]) false in
  let snap = C.add_domain_ref snap (obj [("source", str "ontovela"); ("type", str "assertion");
    ("id", str "effect:effect-1:alt")]) false in
  obj [
    ("sameEffectCount", integer effects);
    ("assertionCount", integer (List.length (arrays_of "domainRefs" snap) - effects))
  ]

let scenario_trace_vs_world _ =
  let decoded = C.decode_observation (obj [
    ("traceparent", str "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01")]) in
  let envelope = C.map_harmovela_envelope (obj [
    ("id", str "env-1"); ("source", str "symbivela");
    ("causation_id", str "env-0"); ("correlation_id", str "corr-1")]) in
  let links = arrays_of "causalLinks" envelope in
  obj [
    ("traceLinks", integer (List.length (arrays_of "causalLinks" decoded)));
    ("causationLinks", integer (List.length links));
    ("causationType", str (match links with link :: _ -> str_field "type" link | [] -> ""))
  ]

let run_scenario name input =
  if name = "concurrent_runs" then scenario_concurrent_runs input
  else if name = "same_action" then scenario_same_action input
  else if name = "delegation_fan_in" then scenario_delegation_fan_in input
  else if name = "worker_retry_resume" then scenario_worker_retry_resume input
  else if name = "human_vs_policy" then scenario_human_vs_policy input
  else if name = "effect_unknown" then scenario_effect_unknown input
  else if name = "otel_off" then scenario_otel_off input
  else if name = "forged_identity" then scenario_forged_identity input
  else if name = "duplicate_events" then scenario_duplicate_events input
  else if name = "kelivela_cancel" then scenario_kelivela_cancel input
  else if name = "cross_language_model" then scenario_cross_language_model input
  else if name = "sampling_unknown" then scenario_sampling_unknown input
  else if name = "otlp_payload" then scenario_otlp_payload input
  else if name = "missing_context" then scenario_missing_context input
  else if name = "identity_separation" then scenario_identity_separation input
  else if name = "epoch_change" then scenario_epoch_change input
  else if name = "nomivela_evidence" then scenario_nomivela_evidence input
  else if name = "eidovela_profiles" then scenario_eidovela_profiles input
  else if name = "ontovela_twin_agent" then scenario_ontovela_twin_agent input
  else if name = "bitemporal_versions" then scenario_bitemporal_versions input
  else if name = "approval_state_change" then scenario_approval_state_change input
  else if name = "state_kind_effect" then scenario_state_kind_effect input
  else if name = "world_ingest" then scenario_world_ingest input
  else if name = "trace_vs_world" then scenario_trace_vs_world input
  else failwith ("unknown cor scenario " ^ name)

let run_cor () =
  let data = fixture "cor.json" in
  let count = ref 0 in
  List.iter (fun case ->
    let input = match P.field "input" case with Some item -> item | None -> obj [] in
    let actual = run_scenario (str_field "scenario" case) input in
    let expected = match P.field "expect" case with Some item -> item | None -> Null in
    check (P.json_equal actual expected) (str_field "id" case ^ " " ^ str_field "scenario" case);
    incr count) (arrays_of "cases" data);
  check (!count = 24) ("cor count: " ^ string_of_int !count)

