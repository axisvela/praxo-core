use std::collections::BTreeMap;

use praxo_core::correlation::{
    add_causal_link, add_domain_ref, adopt_mcp_meta, adopt_worker, authorize_retry,
    decode_observation, decode_ref_value, decode_snapshot_value, decode_worker,
    encode_envelope, encode_mcp_meta, encode_observation, encode_observation_from_trace_parent,
    encode_worker, format_trace_parent, map_aegivela_record, map_eidovela_context,
    map_harmovela_envelope, map_kelivela_record, map_ontovela_assertion, map_ontovela_effect,
    map_rheovela_record, map_symbivela_record, parse_trace_parent, project, resolve_context,
    resume_run, start_action, start_attempt, start_run, validate_id, validate_trace_state,
    CausalLink, HostContext, ProjectionOptions, Ref, RetryInput,
};
use praxo_core::errors::Result;
use serde_json::{json, Value};

fn code_of_error<T>(result: Result<T>) -> String {
    match result {
        Ok(_) => "ok".to_string(),
        Err(error) => error.code.to_string(),
    }
}

fn expect_code<T>(code: &str, result: Result<T>) {
    let actual = code_of_error(result);
    assert_eq!(actual, code);
}

fn payload() -> Value {
    json!({
        "runId": "run-1", "rootRunId": "run-1", "parentRunId": "run-parent",
        "actionId": "action-1", "attemptId": "attempt-1", "sessionId": "session-1",
        "scopeRef": {"source": "host", "type": "scope", "id": "scope-1", "verified": true},
        "correlationRef": {"source": "host", "type": "correlation", "id": "corr-1", "verified": true},
        "sessionRef": {"source": "host", "type": "session", "id": "sess-1", "verified": true},
        "processRef": {"source": "rheovela", "type": "process", "id": "work-1", "verified": true},
        "checkpointRef": {"source": "store", "type": "checkpoint", "id": "ckpt-1", "version": "2", "verified": true},
        "domainRefs": [{"source": "ontovela", "type": "assertion", "id": "a-1", "verified": true}],
        "causalLinks": [{"type": "links-run", "target": {"source": "praxo-core", "type": "run", "id": "run-0", "verified": true}}]
    })
}

#[test]
fn validation_and_transition_semantics() {
    let valid = decode_snapshot_value(
        &json!({
            "runId": "run-root", "rootRunId": "run-root", "sessionId": "session-1",
            "scopeRef": {"source": "host", "type": "scope", "id": "scope-1", "verified": true}
        }),
        false,
    )
    .unwrap();
    assert_eq!(decode_snapshot_value(&valid.to_value(), false).unwrap(), valid);
    for bad in [
        json!({"runId": "r", "rootRunId": "r", "tenantId": "x"}),
        json!({"runId": "r", "rootRunId": "r", "parentRunId": "r"}),
        json!({"runId": "r", "rootRunId": "r", "scopeRef": null}),
        json!({"runId": "bad\u{0}id", "rootRunId": "r"}),
        json!({"runId": "r", "rootRunId": "r", "sessionId": "bad\u{1}s"}),
    ] {
        expect_code("AGENT_CORRELATION_INVALID", decode_snapshot_value(&bad, false));
    }
    let parsed = decode_ref_value(
        &json!({"source": "host", "type": "scope", "id": "scope-1", "version": "1", "verified": true}),
        &["scope"],
        false,
    )
    .unwrap();
    assert!(parsed.verified);
    assert!(!decode_ref_value(&parsed.to_value(), &["scope"], true).unwrap().verified);
    for bad in [
        json!({"source": "host", "type": "unknown", "id": "x"}),
        json!({"source": "UPPER", "type": "scope", "id": "x"}),
        json!({"source": "host", "type": "scope", "id": ""}),
        json!({"source": "host", "type": "scope", "id": " x"}),
        json!({"source": "host", "type": "scope", "id": "x", "version": ""}),
        json!({"source": "host", "type": "scope", "id": "x", "verified": "yes"}),
        json!({"source": "host", "type": "scope", "id": "x", "extra": 1}),
        json!("not-an-object"),
    ] {
        expect_code("AGENT_CORRELATION_INVALID", decode_ref_value(&bad, &["scope"], false));
    }
    let dedup = decode_snapshot_value(
        &json!({
            "runId": "r", "rootRunId": "r",
            "domainRefs": [
                {"source": "praxo-core", "type": "policyDecision", "id": "dec-1", "verified": true},
                {"source": "praxo-core", "type": "policyDecision", "id": "dec-1", "verified": true}
            ],
            "causalLinks": [
                {"type": "authorized-by", "target": {"source": "praxo-core", "type": "policyDecision", "id": "dec-1"}},
                {"type": "authorized-by", "target": {"source": "praxo-core", "type": "policyDecision", "id": "dec-1"}}
            ]
        }),
        false,
    )
    .unwrap();
    assert_eq!(dedup.domain_refs.len(), 1);
    assert_eq!(dedup.causal_links.len(), 1);
    let added = add_causal_link(
        &dedup,
        &CausalLink::new("evaluated-by", Ref::new("aegivela", "policyEvaluation", "eval-1").with_verified(true)),
        true,
    )
    .unwrap();
    assert!(!added.causal_links[1].target.verified);
    for bad in [
        json!({"type": "authorized-by", "target": {"source": "praxo-core", "type": "approval", "id": "a"}}),
        json!({"type": "unknown", "target": {"source": "praxo-core", "type": "policyDecision", "id": "a"}}),
        json!({"type": "authorized-by", "target": {"source": "praxo-core", "type": "policyDecision", "id": "a"}, "extra": 1}),
    ] {
        expect_code("AGENT_CORRELATION_INVALID", praxo_core::correlation::decode_causal_link_value(&bad, false));
    }
    let verified = add_domain_ref(&valid, &Ref::new("ontovela", "assertion", "a-1").with_verified(true), false).unwrap();
    assert!(verified.domain_refs[0].verified);
    let downgraded = add_domain_ref(&verified, &Ref::new("ontovela", "assertion", "a-1").with_verified(true), true).unwrap();
    assert!(!downgraded.domain_refs[0].verified);
    assert_eq!(add_domain_ref(&verified, &Ref::new("ontovela", "assertion", "a-1"), false).unwrap().domain_refs.len(), 1);
    assert_eq!(validate_id("run-1").unwrap(), "run-1");
    for bad in ["bad\u{0}id", "bad\nid", "bad\u{7f}id"] {
        expect_code("AGENT_CORRELATION_INVALID", validate_id(bad));
    }

    let root = start_run(
        None,
        "run-root",
        Some("session-1"),
        &HostContext {
            scope_ref: Some(Ref::new("host", "scope", "scope-1").with_verified(true)),
            correlation_ref: Some(Ref::new("host", "correlation", "corr-1")),
            ..HostContext::default()
        },
    )
    .unwrap();
    let child = start_run(
        Some(&root),
        "run-child",
        None,
        &HostContext {
            process_ref: Some(Ref::new("rheovela", "process", "work-1")),
            ..HostContext::default()
        },
    )
    .unwrap();
    assert_eq!(child.parent_run_id, "run-root");
    assert_eq!(child.root_run_id, "run-root");
    assert_eq!(child.session_id, "session-1");
    expect_code("AGENT_CORRELATION_INVALID", start_run(Some(&root), "run-root", None, &HostContext::default()));
    let action = start_action(&root, "action-1").unwrap();
    let attempt = start_attempt(&action, "attempt-1").unwrap();
    expect_code("AGENT_CORRELATION_INVALID", start_attempt(&attempt, "attempt-1"));
    assert_eq!(start_attempt(&attempt, "attempt-2").unwrap().attempt_id, "attempt-2");
    assert_eq!(
        authorize_retry(&RetryInput { effect_certainty: "committed".into(), ..RetryInput::default() })
            .unwrap()
            .reason,
        "committed-effect"
    );
    let mut reconciled = RetryInput { effect_certainty: "unknown".into(), reconciled: true, effect_confirmed_absent: true, ..RetryInput::default() };
    assert!(authorize_retry(&reconciled).unwrap().allow_retry);
    reconciled.idempotent = true;
    assert_eq!(authorize_retry(&reconciled).unwrap().reason, "reconciled-absent");
    expect_code("AGENT_CORRELATION_INVALID", authorize_retry(&RetryInput { effect_certainty: "maybe".into(), ..RetryInput::default() }));
    let resumed = resume_run(
        &root,
        "run-new",
        Some(&Ref::new("store", "checkpoint", "ckpt-1").with_version("3")),
        "resume-of",
        None,
    )
    .unwrap();
    assert_eq!(resumed.run_id, "run-new");
    assert!(resumed.scope_ref.is_none());
    assert_eq!(resumed.causal_links.len(), 2);
    assert_eq!(resumed.causal_links[0].kind, "resume-of");
    expect_code("AGENT_CORRELATION_INVALID", resume_run(&root, "run-root", None, "resume-of", None));
    expect_code("AGENT_CORRELATION_INVALID", resume_run(&root, "run-2", None, "spawn-of", None));
    let ambient = decode_snapshot_value(&json!({
        "runId": "run-1", "rootRunId": "run-1", "sessionId": "session-1",
        "actionId": "action-1",
        "correlationRef": {"source": "host", "type": "correlation", "id": "corr-1", "verified": true}
    }), false).unwrap();
    let explicit = decode_snapshot_value(&json!({
        "runId": "run-1", "rootRunId": "run-1", "actionId": "action-1", "attemptId": "attempt-1",
        "correlationRef": {"source": "host", "type": "correlation", "id": "corr-1", "verified": true}
    }), false).unwrap();
    let resolved = resolve_context(Some(&explicit), Some(&ambient), false).unwrap();
    assert_eq!(resolved.attempt_id, "attempt-1");
    assert_eq!(resolved.session_id, "session-1");
    assert!(resolved.correlation_ref.unwrap().verified);
    let conflict = decode_snapshot_value(&json!({"runId": "run-2", "rootRunId": "run-2"}), false).unwrap();
    expect_code("AGENT_CORRELATION_CONFLICT", resolve_context(Some(&conflict), Some(&ambient), false));
    expect_code("AGENT_CORRELATION_INVALID", resolve_context(None, None, false));
    let explicit_only = decode_snapshot_value(&json!({
        "runId": "run-2", "rootRunId": "run-2",
        "scopeRef": {"source": "host", "type": "scope", "id": "scope-1", "verified": true}
    }), true).unwrap();
    assert!(!explicit_only.scope_ref.unwrap().verified);
    let validated = decode_snapshot_value(&payload(), false).unwrap();
    let projected = project(&validated, &ProjectionOptions::default()).unwrap().to_value();
    assert_eq!(projected["specVersion"], "0.5.0");
    assert!(projected.get("scopeRef").is_none());
    assert!(projected.get("domainRefs").is_none());
    assert!(projected["correlationRef"].get("verified").is_none());
    let full = project(&validated, &ProjectionOptions { include_scope_ref: true, include_domain_refs: true }).unwrap().to_value();
    assert!(full.get("scopeRef").is_some() && full.get("domainRefs").is_some());
}

#[test]
fn propagation_semantics() {
    let trace_id = "0123456789abcdef0123456789abcdef";
    let span_id = "0123456789abcdef";
    assert!(parse_trace_parent(&format!("00-{trace_id}-{span_id}-01")).unwrap().sampled);
    assert!(!parse_trace_parent(&format!("00-{trace_id}-{span_id}-00")).unwrap().sampled);
    for bad in [
        String::new(),
        format!("00-{}-{span_id}-01", trace_id.to_uppercase()),
        format!("00-{trace_id}-{}-01", span_id.to_uppercase()),
        format!("00-{trace_id}-{span_id}-0A"),
        format!("01-{trace_id}-{span_id}-01"),
        format!("00-{}-{span_id}-01", "0".repeat(32)),
        format!("00-{trace_id}-{}-01", "0".repeat(16)),
        format!("00-{trace_id}-{span_id}-01-extra"),
        format!("00-{}-{span_id}-01", &trace_id[1..]),
    ] {
        expect_code("AGENT_CORRELATION_INVALID", parse_trace_parent(&bad));
    }
    assert_eq!(format_trace_parent(trace_id, span_id, "01").unwrap(), format!("00-{trace_id}-{span_id}-01"));
    for (t, s, f) in [
        (trace_id.to_uppercase(), span_id.to_string(), "01"),
        ("0".repeat(32), span_id.to_string(), "01"),
        (trace_id.to_string(), "0".repeat(16), "01"),
        (trace_id.to_string(), span_id.to_string(), "1"),
        (trace_id.to_string(), span_id.to_string(), "gg"),
    ] {
        expect_code("AGENT_CORRELATION_INVALID", format_trace_parent(&t, &s, &f));
    }
    let state = (0..32).map(|i| format!("v{i}=a")).collect::<Vec<_>>().join(",");
    assert_eq!(validate_trace_state(Some(&state)).unwrap().len(), 32);
    assert!(validate_trace_state(None).unwrap().is_empty());
    for bad in [
        "a=1,b=2,a=3".to_string(),
        "a=".to_string(),
        "=1".to_string(),
        "a".to_string(),
        "a=1,".to_string(),
        "A=1".to_string(),
        (0..33).map(|i| format!("v{i}=1")).collect::<Vec<_>>().join(","),
        format!("a={}", "x".repeat(600)),
        "a=1\u{0}".to_string(),
    ] {
        expect_code("AGENT_CORRELATION_INVALID", validate_trace_state(Some(&bad)));
    }
    let headers = encode_observation(trace_id, span_id, "01", Some("vendor=value,other=two")).unwrap();
    assert_eq!(headers["traceparent"], format!("00-{trace_id}-{span_id}-01"));
    assert_eq!(headers["tracestate"], "vendor=value,other=two");
    assert!(!headers.contains_key("baggage"));
    let decoded = decode_observation(&BTreeMap::from([
        ("Traceparent".to_string(), format!("00-{trace_id}-{span_id}-00")),
        ("Tracestate".to_string(), "vendor=value".to_string()),
        ("baggage".to_string(), "tenant=secret".to_string()),
    ])).unwrap();
    assert!(!decoded.sampled);
    assert_eq!(decoded.trace_state.as_deref(), Some("vendor=value"));
    assert!(decoded.to_value().get("baggage").is_none());
    expect_code("AGENT_CORRELATION_INVALID", decode_observation(&BTreeMap::from([("tracestate".to_string(), "vendor=value".to_string())])));
    expect_code("AGENT_CORRELATION_INVALID", decode_observation(&BTreeMap::from([
        ("traceparent".to_string(), format!("00-{trace_id}-{span_id}-01")),
        ("bad".to_string(), "x\u{1}".to_string()),
    ])));
    expect_code("AGENT_CORRELATION_INVALID", encode_observation_from_trace_parent(&format!("00-{trace_id}-{span_id}-01"), Some("")));

    let base = decode_snapshot_value(&payload(), false).unwrap();
    let envelope = encode_envelope(&base).unwrap();
    let map = envelope.to_value();
    assert_eq!(map["kind"], "praxo/correlation");
    assert_eq!(map["version"], "0.5.0");
    assert_eq!(map["sessionId"], "session-1");
    for excluded in ["scopeRef", "attemptId", "parentRunId", "actionId"] {
        assert!(map.get(excluded).is_none(), "{excluded}");
    }
    assert!(map["correlationRef"].get("verified").is_none());
    let decoded_envelope = praxo_core::correlation::decode_envelope(&envelope).unwrap();
    assert!(decoded_envelope.scope_ref.is_none());
    assert!(decoded_envelope.attempt_id.is_empty());
    assert_eq!(decoded_envelope.session_ref.unwrap().id, "sess-1");
    assert_eq!(decoded_envelope.domain_refs[0].id, "a-1");
    assert_eq!(decoded_envelope.causal_links[0].target.id, "run-0");
    let worker = encode_worker(&base).unwrap();
    assert!(worker.len() <= 4096);
    assert_eq!(decode_worker(&worker).unwrap().causal_links[0].target.id, "run-0");
    let meta = encode_mcp_meta(&base).unwrap();
    assert_eq!(meta.as_object().unwrap().len(), 1);
    assert_eq!(adopt_mcp_meta(&meta, "run-mcp", None, None).unwrap().run_id, "run-mcp");
    for bad in ["", "{bad", "[]", "{\"kind\":\"x\"}"] {
        expect_code("AGENT_CORRELATION_INVALID", decode_worker(bad));
    }
    expect_code("AGENT_CORRELATION_INVALID", decode_worker(&format!("{{\"kind\":\"praxo/correlation\",\"version\":\"0.5.0\",\"runId\":\"r\"}}")));
    let adopted = adopt_worker(&worker, "run-new", Some("session-2"), Some(&Ref::new("host", "scope", "scope-new").with_verified(true))).unwrap();
    assert_eq!(adopted.run_id, "run-new");
    assert_eq!(adopted.session_id, "session-2");
    assert!(adopted.parent_run_id.is_empty());
    assert_eq!(adopted.scope_ref.as_ref().unwrap().id, "scope-new");
    assert_eq!(adopted.correlation_ref.as_ref().unwrap().id, "corr-1");
    assert!(!adopted.correlation_ref.as_ref().unwrap().verified);
    assert_eq!(adopted.domain_refs[0].id, "a-1");
    assert!(!adopted.domain_refs[0].verified);
    assert_eq!(adopted.causal_links.len(), 2);
    assert_eq!(adopted.causal_links[0].kind, "links-run");
    assert_eq!(adopted.causal_links[1].target.id, "run-1");
    expect_code("AGENT_CORRELATION_INVALID", adopt_worker(&worker, "run-1", None, None));
    let bare = adopt_worker(&worker, "run-child", None, None).unwrap();
    assert!(bare.scope_ref.is_none());
    assert!(bare.attempt_id.is_empty());
    assert!(bare.action_id.is_empty());
    assert!(!bare.correlation_ref.unwrap().verified);
}

#[test]
fn product_mapping_semantics() {
    let full = map_eidovela_context(&json!({
        "issuer": "https://idp.example", "namespace": "ns-1",
        "agentRef": "agent-ref-1", "agentId": "agent-1", "agentClass": "service",
        "registryClass": "registry-service", "identityType": "interactive",
        "subjectRef": {"id": "user-1"}, "agentState": "active",
        "identityState": "active", "agentEpoch": 2, "identityEpoch": 3,
        "tokenable": true,
        "instance": {"instanceId": "inst-1", "agentId": "agent-1", "state": "active", "generation": 4, "tokenable": true}
    }), "v3").unwrap();
    assert_eq!(full["agentRef"], "agent-ref-1");
    assert_eq!(full["agentEpoch"], 2);
    assert_eq!(full["instance"]["generation"], 4);
    assert_eq!(full["principalRef"]["id"], "https://idp.example:ns-1:user-1");
    let autonomous = map_eidovela_context(&json!({
        "issuer": "https://idp.example", "namespace": "ns-1",
        "agentRef": "agent-ref-2", "agentId": "agent-2",
        "identityType": "autonomous", "agentEpoch": 1, "identityEpoch": 1
    }), "v3").unwrap();
    assert!(autonomous.get("principalRef").is_none());
    expect_code("AGENT_CORRELATION_INVALID", map_eidovela_context(&json!({"issuer": "idp", "namespace": "ns-1", "identityType": "autonomous"}), "v3"));
    expect_code("AGENT_CORRELATION_INVALID", map_eidovela_context(&json!({"issuer": "idp", "namespace": "ns-1", "tenant_id": "legacy", "subjectRef": {"id": "u"}}), "v3"));
    let v2 = map_eidovela_context(&json!({"issuer": "idp", "subjectRef": {"id": "u"}, "tenant_id": "legacy"}), "v2").unwrap();
    assert_eq!(v2["namespace"], Value::Null);
    assert_eq!(v2["rawTenantClaim"], "legacy");
    let evaluation = map_aegivela_record(&json!({"kind": "policyEvaluation", "evaluationId": "eval-1"})).unwrap();
    assert_eq!(evaluation["ref"]["id"], "eval-1");
    let decision = map_aegivela_record(&json!({"kind": "policyDecision", "decisionId": "dec-1", "policyEvaluationId": "eval-1", "traceId": "not-w3c"})).unwrap();
    assert_eq!(decision["ref"]["id"], "dec-1");
    assert_eq!(decision["evaluationRef"]["id"], "eval-1");
    expect_code("AGENT_CORRELATION_INVALID", map_aegivela_record(&json!({"kind": "policyDecision", "id": "dec-1", "trace_id": "a", "traceId": "b"})));
    let approval = map_symbivela_record(&json!({"kind": "approval", "approval_id": "appr-1", "source_system": "aegivela", "source_ref": "aeg-approval-7"})).unwrap();
    assert_eq!(approval["source"], "aegivela");
    assert_eq!(approval["id"], "aeg-approval-7");
    let human = map_symbivela_record(&json!({"kind": "humanDecision", "decision_id": "hd-1", "context_digest": "sha256:abc"})).unwrap();
    assert_eq!(human["ref"]["id"], "hd-1");
    assert_eq!(human["contextDigest"], "sha256:abc");
    let item = map_rheovela_record(&json!({"kind": "workItem", "work_item_id": "wi-1", "lease": {"token": "secret", "fencingToken": "f-9"}})).unwrap();
    assert_eq!(item["ref"]["id"], "wi-1");
    assert!(!item.to_string().contains("secret"));
    assert!(!item.to_string().contains("f-9"));
    let event = map_rheovela_record(&json!({"kind": "event", "id": "ev-1", "stream_id": "s-1", "lamport_clock": 12, "wall_time": "2026-01-01T00:00:00Z"})).unwrap();
    assert_eq!(event["lamportClock"], 12);
    assert_eq!(event["streamId"], "s-1");
    expect_code("AGENT_CORRELATION_INVALID", map_rheovela_record(&json!({"kind": "process", "id": "p", "wal_time": "x"})));
    let envelope = map_harmovela_envelope(&json!({"id": "env-1", "source": "symbivela", "session_id": "s-1", "task_id": "t-1", "delivery": {"mode": "at_least_once", "sequence": 4, "ack": true}, "source_trust": "signed", "evidence_chain": [{"source": "kelivela", "id": "rcpt-1"}]})).unwrap();
    assert_eq!(envelope["task_id"], "t-1");
    assert_eq!(envelope["sourceTrust"], "signed");
    assert!(envelope.get("effectRef").is_none());
    expect_code("AGENT_CORRELATION_INVALID", map_harmovela_envelope(&json!({"id": "env-2", "source": "x", "delivery": {"mode": "invalid"}})));
    let unknown = map_kelivela_record(&json!({"kind": "operation", "id": "op-1", "state": "outcome_unknown", "stopEvidence": "process_exit"})).unwrap();
    assert_eq!(unknown["effectCertainty"], "unknown");
    assert_eq!(unknown["outcomeUnknown"], true);
    assert_eq!(unknown["retryAuthorized"], false);
    let canceled = map_kelivela_record(&json!({"kind": "operation", "id": "op-2", "state": "canceled", "stopEvidence": "not_started"})).unwrap();
    assert_eq!(canceled["effectCertainty"], "not-started");
    expect_code("AGENT_CORRELATION_INVALID", map_kelivela_record(&json!({"kind": "operation", "id": "op-3", "state": "outcome_unknown", "effectCertainty": "committed"})));
    let assertion = map_ontovela_assertion(&json!({"id": "assert-1", "source": "sensor-1", "state_kind": "observed", "source_verified": true, "source_class": "independent-observer", "evidence_ref": {"source": "kelivela", "type": "receipt", "id": "rcpt-1"}, "as_of": "2026-01-01T00:00:00Z", "as_known": "2026-01-01T00:01:00Z"})).unwrap();
    assert_eq!(assertion["stateKind"], "observed");
    assert_eq!(assertion["asOf"], "2026-01-01T00:00:00Z");
    expect_code("AGENT_CORRELATION_INVALID", map_ontovela_effect(&json!({"effect_id": "effect-1", "evidence_ref": {"source": "kelivela", "type": "receipt", "id": "rcpt-1"}})));
    expect_code("AGENT_CORRELATION_INVALID", map_ontovela_effect(&json!({"effect_id": "effect-1", "state_kind": "predicted", "stateKind": "observed", "evidence_ref": {"source": "kelivela", "type": "receipt", "id": "rcpt-1"}})));
    expect_code("AGENT_CORRELATION_INVALID", map_ontovela_assertion(&json!({"id": "assert-1", "source": "sensor", "stateKind": "predicted", "basisStatus": "ready"})));
    expect_code("AGENT_CORRELATION_INVALID", map_ontovela_assertion(&json!({"id": "assert-1", "source": "sensor", "stateKind": "observed", "sourceVerified": false, "sourceClass": "independent-observer", "evidenceRef": {"source": "kelivela", "type": "receipt", "id": "rcpt-1"}})));
}
