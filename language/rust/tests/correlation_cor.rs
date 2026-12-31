use std::collections::{BTreeMap, HashSet};
use std::path::PathBuf;

use praxo_core::correlation::{
    add_causal_link, add_domain_ref, adopt_worker, authorize_retry, canonical_json,
    decode_observation, decode_ref_value, decode_snapshot_value, decode_worker, encode_worker,
    map_eidovela_context, map_harmovela_envelope, map_ontovela_assertion, map_ontovela_effect,
    map_ref, project, resume_run, start_action, start_attempt, start_run, CausalLink,
    HostContext, ProjectionOptions, Ref, RetryInput, Snapshot,
};
use praxo_core::errors::Result;
use serde_json::{json, Map, Value};

fn contract_dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../spec/contract-0.5.0")
}

fn start(run_id: &str, session: Option<&str>) -> Snapshot {
    start_run(None, run_id, session, &HostContext::default()).expect("start")
}

fn link(kind: &str, source: &str, ref_kind: &str, id: &str) -> CausalLink {
    CausalLink::new(kind, Ref::new(source, ref_kind, id))
}

fn retry(certainty: &str) -> RetryInput {
    RetryInput {
        effect_certainty: certainty.to_string(),
        ..RetryInput::default()
    }
}

fn error_code<T>(result: Result<T>) -> String {
    match result {
        Ok(_) => "ok".to_string(),
        Err(error) if error.code.starts_with("AGENT_CORRELATION_") => error.code.to_string(),
        Err(error) => panic!("unexpected error: {error}"),
    }
}

fn scenario(name: &str, data: &Value) -> Value {
    match name {
        "concurrent_runs" => {
            let mut runs = Vec::new();
            let mut actions = Vec::new();
            let mut attempts = Vec::new();
            let mut sessions = Vec::new();
            for row in data["runs"].as_array().expect("runs") {
                let snap = start(row["id"].as_str().unwrap(), row["session"].as_str());
                let action = start_action(&snap, row["action"].as_str().unwrap()).unwrap();
                let attempt = start_attempt(&action, row["attempt"].as_str().unwrap()).unwrap();
                runs.push(attempt.run_id.clone());
                actions.push(attempt.action_id.clone());
                attempts.push(attempt.attempt_id.clone());
                sessions.push(attempt.session_id.clone());
            }
            let distinct = runs.iter().collect::<HashSet<_>>().len() == runs.len()
                && attempts.iter().collect::<HashSet<_>>().len() == attempts.len();
            json!({"runIds": runs, "actionIds": actions, "attemptIds": attempts, "sessions": sessions, "distinct": distinct})
        }
        "same_action" => {
            let action = start_action(&start("run-1", None), "action-1").unwrap();
            let mut first = start_attempt(&action, "att-1").unwrap();
            first = add_causal_link(&first, &link("evaluated-by", "aegivela", "policyEvaluation", "eval-1"), false).unwrap();
            let mut second = start_attempt(&first, "att-2").unwrap();
            second = add_causal_link(&second, &link("evaluated-by", "aegivela", "policyEvaluation", "eval-2"), false).unwrap();
            let evaluations = second.causal_links.iter().map(|item| item.target.id.clone()).collect::<Vec<_>>();
            json!({"actionId": second.action_id, "attemptIds": [first.attempt_id, second.attempt_id], "evaluationIds": evaluations})
        }
        "delegation_fan_in" => {
            let root = start(data["root"].as_str().unwrap(), None);
            let mut children = Vec::new();
            let mut parents = Vec::new();
            let mut roots = Vec::new();
            for child in data["children"].as_array().expect("children") {
                let snap = start_run(Some(&root), child.as_str().unwrap(), None, &HostContext::default()).unwrap();
                parents.push(snap.parent_run_id.clone());
                roots.push(snap.root_run_id.clone());
                children.push(snap);
            }
            let mut joined = root;
            for child in &children {
                joined = add_causal_link(&joined, &link("links-run", "praxo-core", "run", &child.run_id), false).unwrap();
            }
            let targets = joined.causal_links.iter().map(|item| item.target.id.clone()).collect::<Vec<_>>();
            json!({"parentRunIds": parents, "rootRunIds": roots, "joinTargets": targets})
        }
        "worker_retry_resume" => {
            let raw_parent = json!({"runId": "run-parent", "rootRunId": "run-parent", "sessionId": "sess-1", "scopeRef": {"source": "host", "type": "scope", "id": "scope-1", "verified": true}, "attemptId": "attempt-old"});
            let parent = decode_snapshot_value(&raw_parent, false).unwrap();
            let encoded = encode_worker(&parent).unwrap();
            let adopted = adopt_worker(&encoded, "run-worker", None, None).unwrap();
            let action = start_action(&adopted, "action-worker").unwrap();
            let attempt = start_attempt(&action, "att-worker").unwrap();
            let checkpoint = decode_ref_value(&json!({"source": "store", "type": "checkpoint", "id": "ckpt-w"}), &["checkpoint"], false).unwrap();
            let resumed = resume_run(&attempt, "run-worker-resumed", Some(&checkpoint), "resume-of", None).unwrap();
            let link_types = adopted.causal_links.iter().map(|item| item.kind.clone()).collect::<Vec<_>>();
            let resumed_types = resumed.causal_links.iter().map(|item| item.kind.clone()).collect::<Vec<_>>();
            json!({"localRun": adopted.run_id, "localRoot": adopted.root_run_id, "attemptIdPreserved": !adopted.attempt_id.is_empty(), "linkTypes": link_types, "resumedRun": resumed.run_id, "resumedTypes": resumed_types, "oldAttemptVisible": !resumed.attempt_id.is_empty()})
        }
        "human_vs_policy" => {
            let mut snap = start("run-1", None);
            for (kind, source, ref_kind, id) in [
                ("authorized-by", "aegivela", "policyDecision", "dec-1"),
                ("approved-by", "symbivela", "approval", "appr-1"),
                ("human-decided-by", "symbivela", "humanDecision", "hd-1"),
            ] {
                snap = add_causal_link(&snap, &link(kind, source, ref_kind, id), false).unwrap();
            }
            let types = snap.causal_links.iter().map(|item| item.kind.clone()).collect::<Vec<_>>();
            let targets = snap.causal_links.iter().map(|item| item.target.kind.clone()).collect::<Vec<_>>();
            json!({"linkTypes": types, "targetTypes": targets})
        }
        "effect_unknown" => {
            let mut reconciled = retry("unknown");
            reconciled.reconciled = true;
            reconciled.effect_confirmed_absent = true;
            json!({"unknown": authorize_retry(&retry("unknown")).unwrap().to_value(), "reconciled": authorize_retry(&reconciled).unwrap().to_value(), "committed": authorize_retry(&retry("committed")).unwrap().to_value()})
        }
        "otel_off" => {
            let missing = error_code(decode_observation(&BTreeMap::from([("baggage".to_string(), "tenant=secret".to_string())])));
            let snap = add_causal_link(&start("run-1", None), &link("observes", "kelivela", "receipt", "r-1"), false).unwrap();
            json!({"missingTrace": missing, "linkCount": snap.causal_links.len(), "observationRequired": false})
        }
        "forged_identity" => {
            let unknown = error_code(decode_snapshot_value(&json!({"runId": "run-1", "tenantId": "forged"}), false));
            let missing = error_code(decode_observation(&BTreeMap::from([("traceparent".to_string(), format!("00-{}-{}-01", "0".repeat(32), "1".repeat(16)))])));
            let reference = decode_ref_value(&json!({"source": "host", "type": "scope", "id": "scope-1", "verified": true}), &[], true).unwrap();
            let decoded = decode_observation(&BTreeMap::from([("traceparent".to_string(), "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01".to_string()), ("baggage".to_string(), "tenant=forged".to_string())])).unwrap();
            json!({"unknownField": unknown, "forgedTrace": missing, "verified": reference.verified, "baggageDropped": decoded.to_value().get("baggage").is_none()})
        }
        "duplicate_events" => {
            let snap = start("run-1", None);
            let shared_link = link("observes", "kelivela", "receipt", "r-1");
            let reference = Ref::new("ontovela", "assertion", "a-1");
            let mut snap = add_causal_link(&snap, &shared_link, false).unwrap();
            snap = add_causal_link(&snap, &shared_link, false).unwrap();
            snap = add_domain_ref(&snap, &reference, false).unwrap();
            snap = add_domain_ref(&snap, &reference, false).unwrap();
            let duplicate_links = snap.causal_links.len();
            let duplicate_refs = snap.domain_refs.len();
            snap = add_causal_link(&snap, &link("observes", "ontovela", "assertion", "a-late"), false).unwrap();
            json!({"duplicateLinks": duplicate_links, "duplicateRefs": duplicate_refs, "afterLateLink": snap.causal_links.len()})
        }
        "kelivela_cancel" => {
            let mapped = map_ontovela_effect(&json!({"effectId": "effect-1", "stateKind": "inferred", "effectCertainty": "unknown", "evidenceRef": {"source": "kelivela", "type": "receipt", "id": "rcpt-1"}, "cancelRequested": true, "cleanupConfirmed": false})).unwrap();
            json!({"stateKind": mapped["stateKind"], "effectType": mapped["effectRef"]["type"], "reportedStopped": mapped.get("cleanupConfirmed").and_then(Value::as_bool).unwrap_or(false)})
        }
        "cross_language_model" => {
            let first = decode_snapshot_value(&json!({"runId": "run-1", "rootRunId": "run-1", "sessionId": "s-1"}), false).unwrap();
            let second = decode_snapshot_value(&json!({"sessionId": "s-1", "rootRunId": "run-1", "runId": "run-1"}), false).unwrap();
            let canonical = canonical_json(&first.to_value()) == canonical_json(&second.to_value());
            let projection = project(&first, &ProjectionOptions::default()).unwrap().to_value()
                == project(&second, &ProjectionOptions::default()).unwrap().to_value();
            json!({"canonicalStable": canonical, "projectionStable": projection, "nativeParityClaimed": false})
        }
        "sampling_unknown" => {
            let unsampled = decode_observation(&BTreeMap::from([("traceparent".to_string(), "00-0123456789abcdef0123456789abcdef-0123456789abcdef-00".to_string())])).unwrap();
            let sampled = decode_observation(&BTreeMap::from([("traceparent".to_string(), "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01".to_string())])).unwrap();
            json!({"unsampledTraceValid": unsampled.trace_id == "0123456789abcdef0123456789abcdef", "sampled": [unsampled.sampled, sampled.sampled], "unknownRetryAllow": authorize_retry(&retry("unknown")).unwrap().allow_retry})
        }
        "otlp_payload" => json!({"status": "not-run-in-core-model", "requires": "adapter lifecycle OTLP collector harness"}),
        "missing_context" => json!({"observation": error_code(decode_observation(&BTreeMap::new())), "worker": error_code(decode_worker("{\"kind\":\"praxo/correlation\",\"version\":\"0.5.0\",\"runId\":\"run-1\"}"))}),
        "identity_separation" => {
            let first = map_eidovela_context(&json!({"issuer": "https://idp-a.example", "namespace": "ns-a", "subjectRef": {"id": "agent-1"}}), "v3").unwrap();
            let second = map_eidovela_context(&json!({"issuer": "https://idp-b.example", "namespace": "ns-b", "subjectRef": {"id": "agent-1"}}), "v3").unwrap();
            let distinct = first["principalRef"]["id"] != second["principalRef"]["id"];
            json!({"distinct": distinct, "issuers": [first["issuer"], second["issuer"]]})
        }
        "epoch_change" => {
            let first = map_ref("nomivela", "registryAgent", &json!({"id": "agent-1", "version": "epoch-1"}), false).unwrap();
            let second = map_ref("nomivela", "registryAgent", &json!({"id": "agent-1", "version": "epoch-2"}), false).unwrap();
            let action = start_action(&start("run-1", None), "action-1").unwrap();
            let att1 = start_attempt(&action, "att-1").unwrap();
            let att2 = start_attempt(&start_attempt(&action, "att-1").unwrap(), "att-2").unwrap();
            json!({"distinctEpochRefs": if first.to_value() == second.to_value() { 0 } else { 1 }, "attempts": [att1.attempt_id, att2.attempt_id]})
        }
        "nomivela_evidence" => {
            let one = praxo_core::correlation::map_nomivela_evidence(&json!({"source": "registry-a", "correlationId": "c-1"})).unwrap();
            let two = praxo_core::correlation::map_nomivela_evidence(&json!({"source": "registry-b", "correlationId": "c-1"})).unwrap();
            let snap = start("run-1", None);
            let mut snap = add_domain_ref(&add_domain_ref(&snap, &one, false).unwrap(), &two, false).unwrap();
            let distinct = snap.domain_refs.len();
            snap = add_domain_ref(&snap, &one, false).unwrap();
            json!({"distinctFacts": distinct, "redeliveryCount": snap.domain_refs.len() - 1})
        }
        "eidovela_profiles" => {
            let v3 = map_eidovela_context(&json!({"issuer": "idp", "namespace": "ns-1", "subjectRef": {"id": "user-1"}}), "v3").unwrap();
            let v2 = map_eidovela_context(&json!({"issuer": "idp", "subjectRef": {"id": "user-1"}, "tenant_id": "legacy"}), "v2").unwrap();
            let rejected = error_code(map_eidovela_context(&json!({"issuer": "idp", "namespace": "ns-1", "tenant_id": "legacy", "subjectRef": {"id": "user-1"}}), "v3"));
            json!({"v3Namespace": v3["namespace"], "v2Namespace": v2["namespace"], "v2RawTenant": v2["rawTenantClaim"], "v3LegacyRejected": rejected})
        }
        "ontovela_twin_agent" => {
            let twin = map_ref("ontovela", "twin", &json!({"id": "agent-1"}), false).unwrap();
            let agent = map_ref("nomivela", "registryAgent", &json!({"id": "agent-1"}), false).unwrap();
            let observed = error_code(map_ontovela_assertion(&json!({"id": "assert-1", "source": "unverified", "stateKind": "observed", "sourceVerified": false, "sourceClass": "independent-observer", "evidenceRef": {"source": "kelivela", "type": "receipt", "id": "r-1"}})));
            json!({"refsDistinct": twin.to_value() != agent.to_value(), "unauthorizedObserved": observed})
        }
        "bitemporal_versions" => {
            let snap = start("run-1", None);
            let snap = add_domain_ref(&snap, &Ref::new("aegivela", "policyDecision", "dec-1").with_version("1"), false).unwrap();
            let snap = add_domain_ref(&snap, &Ref::new("aegivela", "policyDecision", "dec-1").with_version("2"), false).unwrap();
            let versions = snap.domain_refs.iter().map(|item| item.version.clone()).collect::<Vec<_>>();
            json!({"distinctVersions": snap.domain_refs.len(), "versions": versions})
        }
        "approval_state_change" => {
            let mut snap = add_causal_link(&start("run-1", None), &link("approved-by", "symbivela", "approval", "appr-1"), false).unwrap();
            let stale = map_ontovela_assertion(&json!({"id": "assert-1", "source": "sensor", "stateKind": "observed", "basisStatus": "stale", "sourceVerified": true, "sourceClass": "independent-observer", "evidenceRef": {"source": "kelivela", "type": "receipt", "id": "r-1"}})).unwrap();
            snap = add_causal_link(&snap, &link("evaluated-by", "aegivela", "policyEvaluation", "eval-2"), false).unwrap();
            let types = snap.causal_links.iter().map(|item| item.kind.clone()).collect::<Vec<_>>();
            json!({"basisStatus": stale["basisStatus"], "linkTypes": types})
        }
        "state_kind_effect" => {
            let mapped = map_ontovela_effect(&json!({"effectId": "effect-1", "stateKind": "simulated", "evidenceRef": {"source": "kelivela", "type": "receipt", "id": "r-1"}})).unwrap();
            json!({"stateKind": mapped["stateKind"], "effectType": mapped["effectRef"]["type"], "unknownRetryAllow": authorize_retry(&retry("unknown")).unwrap().allow_retry})
        }
        "world_ingest" => {
            let mapped = map_ontovela_effect(&json!({"effectId": "effect-1", "stateKind": "reported", "evidenceRef": {"source": "kelivela", "type": "receipt", "id": "r-1"}})).unwrap();
            let effect = decode_ref_value(&mapped["effectRef"], &[], false).unwrap();
            let snap = start("run-1", None);
            let snap = add_domain_ref(&add_domain_ref(&snap, &effect, false).unwrap(), &effect, false).unwrap();
            let effects = snap.domain_refs.len();
            let snap = add_domain_ref(&snap, &Ref::new("ontovela", "assertion", "effect:effect-1"), false).unwrap();
            let snap = add_domain_ref(&snap, &Ref::new("ontovela", "assertion", "effect:effect-1:alt"), false).unwrap();
            json!({"sameEffectCount": effects, "assertionCount": snap.domain_refs.len() - effects})
        }
        "trace_vs_world" => {
            let decoded = decode_observation(&BTreeMap::from([("traceparent".to_string(), "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01".to_string())])).unwrap().to_value();
            let envelope = map_harmovela_envelope(&json!({"id": "env-1", "source": "symbivela", "causation_id": "env-0", "correlation_id": "corr-1"})).unwrap();
            let links = envelope["causalLinks"].as_array().unwrap();
            json!({"traceLinks": if decoded.get("causalLinks").is_some() { 1 } else { 0 }, "causationLinks": links.len(), "causationType": links[0]["type"]})
        }
        _ => panic!("unknown cor scenario {name}"),
    }
}

fn normalize(value: &Value) -> Value {
    match value {
        Value::Object(map) => {
            let mut out = Map::new();
            for (key, item) in map {
                let item = normalize(item);
                if key == "verified" && item == json!(false) {
                    continue;
                }
                if key == "rawTenantClaim" && item == json!("") {
                    continue;
                }
                out.insert(key.clone(), item);
            }
            Value::Object(out)
        }
        Value::Array(items) => Value::Array(items.iter().map(normalize).collect()),
        other => other.clone(),
    }
}

#[test]
fn cor_model_scenarios_pass() {
    let raw = std::fs::read_to_string(contract_dir().join("cor.json")).expect("cor");
    let fixture: Value = serde_json::from_str(&raw).expect("json");
    assert_eq!(fixture["specVersion"], json!("0.5.0"));
    let cases = fixture["cases"].as_array().expect("cases");
    assert_eq!(cases.len(), 24);
    for case in cases {
        let id = case["id"].as_str().unwrap_or("");
        let name = case["scenario"].as_str().unwrap_or("");
        let input = &case["input"];
        let actual = normalize(&scenario(name, input));
        let expected = normalize(&case["expect"]);
        assert_eq!(actual, expected, "{id}/{name}");
    }
}
