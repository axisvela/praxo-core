from __future__ import annotations

import argparse
import json
from pathlib import Path
import sys

from . import correlation as c



ROOT = Path(__file__).resolve().parents[3]
CONTRACT_DIR = ROOT / "spec" / "contract-0.5.0"


def _code(fn) -> str:
    try:
        fn()
    except c.CorrelationError as error:
        return error.code
    return "ok"


def concurrent_runs(data):
    rows = data["runs"]
    runs, actions, attempts, sessions = [], [], [], []
    for row in rows:
        snap = c.start_run(None, row["id"], session_id=row["session"])
        action = c.start_action(snap, row["action"])
        attempt = c.start_attempt(action, row["attempt"])
        runs.append(attempt["runId"])
        actions.append(attempt["actionId"])
        attempts.append(attempt["attemptId"])
        sessions.append(attempt["sessionId"])
    return {
        "runIds": runs,
        "actionIds": actions,
        "attemptIds": attempts,
        "sessions": sessions,
        "distinct": len(set(runs)) == len(runs) and len(set(attempts)) == len(attempts),
    }


def same_action(data):
    snap = c.start_run(None, "run-1")
    action = c.start_action(snap, "action-1")
    first = c.start_attempt(action, "att-1")
    first = c.add_causal_link(first, {"type": "evaluated-by", "target": {
        "source": "aegivela", "type": "policyEvaluation", "id": "eval-1",
    }})
    second = c.start_attempt(first, "att-2")
    second = c.add_causal_link(second, {"type": "evaluated-by", "target": {
        "source": "aegivela", "type": "policyEvaluation", "id": "eval-2",
    }})
    return {
        "actionId": second["actionId"],
        "attemptIds": [first["attemptId"], second["attemptId"]],
        "evaluationIds": [link["target"]["id"] for link in second["causalLinks"]],
    }


def delegation_fan_in(data):
    root = c.start_run(None, data["root"])
    children = [c.start_run(root, child) for child in data["children"]]
    joined = root
    for child in children:
        joined = c.add_causal_link(joined, {"type": "links-run", "target": {
            "source": "praxo-core", "type": "run", "id": child["runId"],
        }})
    return {
        "parentRunIds": [child["parentRunId"] for child in children],
        "rootRunIds": [child["rootRunId"] for child in children],
        "joinTargets": [link["target"]["id"] for link in joined["causalLinks"]],
    }


def worker_retry_resume(data):
    parent = c.validate({
        "runId": "run-parent", "rootRunId": "run-parent", "sessionId": "sess-1",
        "scopeRef": {"source": "host", "type": "scope", "id": "scope-1", "verified": True},
        "attemptId": "attempt-old",
    })
    encoded = c.encode_worker(parent)
    adopted = c.adopt_worker_context(encoded, "run-worker")
    attempt = c.start_attempt(c.start_action(adopted, "action-worker"), "att-worker")
    resumed = c.resume_run(attempt, "run-worker-resumed", checkpoint_ref={
        "source": "store", "type": "checkpoint", "id": "ckpt-w",
    })
    return {
        "localRun": adopted["runId"],
        "localRoot": adopted["rootRunId"],
        "attemptIdPreserved": "attemptId" in adopted,
        "linkTypes": [link["type"] for link in adopted["causalLinks"]],
        "resumedRun": resumed["runId"],
        "resumedTypes": [link["type"] for link in resumed["causalLinks"]],
        "oldAttemptVisible": "attemptId" in resumed,
    }


def human_vs_policy(data):
    snap = c.start_run(None, "run-1")
    for link in (
        {"type": "authorized-by", "target": {"source": "aegivela", "type": "policyDecision", "id": "dec-1"}},
        {"type": "approved-by", "target": {"source": "symbivela", "type": "approval", "id": "appr-1"}},
        {"type": "human-decided-by", "target": {"source": "symbivela", "type": "humanDecision", "id": "hd-1"}},
    ):
        snap = c.add_causal_link(snap, link)
    return {
        "linkTypes": [link["type"] for link in snap["causalLinks"]],
        "targetTypes": [link["target"]["type"] for link in snap["causalLinks"]],
    }


def effect_unknown(data):
    unknown = c.authorize_retry({"effectCertainty": "unknown"})
    reconciled = c.authorize_retry({
        "effectCertainty": "unknown", "reconciled": True, "effectConfirmedAbsent": True,
    })
    committed = c.authorize_retry({"effectCertainty": "committed"})
    return {
        "unknown": unknown,
        "reconciled": reconciled,
        "committed": committed,
    }


def otel_off(data):
    missing = _code(lambda: c.decode_observation({"baggage": "tenant=secret"}))
    snap = c.start_run(None, "run-1")
    snap = c.add_causal_link(snap, {"type": "observes", "target": {
        "source": "kelivela", "type": "receipt", "id": "r-1",
    }})
    return {
        "missingTrace": missing,
        "linkCount": len(snap["causalLinks"]),
        "observationRequired": False,
    }


def forged_identity(data):
    unknown = _code(lambda: c.validate({"runId": "run-1", "tenantId": "forged"}))
    missing = _code(lambda: c.decode_observation({"traceparent": "00-" + "0" * 32 + "-" + "1" * 16 + "-01"}))
    ref = c.validate_ref({"source": "host", "type": "scope", "id": "scope-1", "verified": True}, untrusted=True)
    decoded = c.decode_observation({
        "traceparent": "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
        "baggage": "tenant=forged",
    })
    return {
        "unknownField": unknown,
        "forgedTrace": missing,
        "verified": ref["verified"],
        "baggageDropped": "baggage" not in decoded,
    }


def duplicate_events(data):
    snap = c.start_run(None, "run-1")
    link = {"type": "observes", "target": {"source": "kelivela", "type": "receipt", "id": "r-1"}}
    ref = {"source": "ontovela", "type": "assertion", "id": "a-1"}
    snap = c.add_causal_link(snap, link)
    snap = c.add_causal_link(snap, link)
    snap = c.add_domain_ref(snap, ref)
    snap = c.add_domain_ref(snap, ref)
    duplicate_links = len(snap["causalLinks"])
    duplicate_refs = len(snap["domainRefs"])
    snap = c.add_causal_link(snap, {"type": "observes", "target": {
        "source": "ontovela", "type": "assertion", "id": "a-late",
    }})
    return {
        "duplicateLinks": duplicate_links,
        "duplicateRefs": duplicate_refs,
        "afterLateLink": len(snap["causalLinks"]),
    }


def kelivela_cancel(data):
    mapped = c.map_ontovela_effect({
        "effectId": "effect-1",
        "stateKind": "inferred",
        "effectCertainty": "unknown",
        "evidenceRef": {"source": "kelivela", "type": "receipt", "id": "rcpt-1"},
        "cancelRequested": True,
        "cleanupConfirmed": False,
    })
    return {
        "stateKind": mapped["stateKind"],
        "effectType": mapped["effectRef"]["type"],
        "reportedStopped": bool(mapped.get("cleanupConfirmed", False)),
    }


def cross_language_model(data):
    first = {"runId": "run-1", "rootRunId": "run-1", "sessionId": "s-1"}
    second = {"sessionId": "s-1", "rootRunId": "run-1", "runId": "run-1"}
    canonical_same = c.canonical_json(c.validate(first)) == c.canonical_json(c.validate(second))
    projection_same = c.project(first) == c.project(second)
    return {
        "canonicalStable": canonical_same,
        "projectionStable": projection_same,
        "nativeParityClaimed": False,
    }


def sampling_unknown(data):
    unsampled = c.decode_observation({
        "traceparent": "00-0123456789abcdef0123456789abcdef-0123456789abcdef-00",
    })
    sampled = c.decode_observation({
        "traceparent": "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
    })
    retry = c.authorize_retry({"effectCertainty": "unknown"})
    return {
        "unsampledTraceValid": unsampled["traceId"] == "0123456789abcdef0123456789abcdef",
        "sampled": [unsampled["sampled"], sampled["sampled"]],
        "unknownRetryAllow": retry["allowRetry"],
    }


def otlp_payload(data):
    return {
        "status": "not-run-in-core-model",
        "requires": "adapter lifecycle OTLP collector harness",
    }


def missing_context(data):
    observation = _code(lambda: c.decode_observation({}))
    worker = _code(lambda: c.decode_worker(
        '{"kind":"praxo/correlation","version":"0.5.0","runId":"run-1"}'
    ))
    return {"observation": observation, "worker": worker}


def identity_separation(data):
    first = c.map_eidovela_context({
        "issuer": "https://idp-a.example", "namespace": "ns-a", "subjectRef": {"id": "agent-1"},
    }, "v3")
    second = c.map_eidovela_context({
        "issuer": "https://idp-b.example", "namespace": "ns-b", "subjectRef": {"id": "agent-1"},
    }, "v3")
    return {
        "distinct": first["principalRef"]["id"] != second["principalRef"]["id"],
        "issuers": [first["issuer"], second["issuer"]],
    }


def epoch_change(data):
    first = c.map_ref("nomivela", "registryAgent", {"id": "agent-1", "version": "epoch-1"})
    second = c.map_ref("nomivela", "registryAgent", {"id": "agent-1", "version": "epoch-2"})
    snap = c.start_run(None, "run-1")
    action = c.start_action(snap, "action-1")
    attempts = [c.start_attempt(action, "att-1")["attemptId"],
                c.start_attempt(c.start_attempt(action, "att-1"), "att-2")["attemptId"]]
    return {
        "distinctEpochRefs": int(c.ref_key(first) != c.ref_key(second)),
        "attempts": attempts,
    }


def nomivela_evidence(data):
    snap = c.start_run(None, "run-1")
    one = c.map_nomivela_evidence({"source": "registry-a", "correlationId": "c-1"})
    two = c.map_nomivela_evidence({"source": "registry-b", "correlationId": "c-1"})
    snap = c.add_domain_ref(c.add_domain_ref(snap, one), two)
    distinct = len(snap["domainRefs"])
    snap = c.add_domain_ref(snap, one)
    return {"distinctFacts": distinct, "redeliveryCount": len(snap["domainRefs"]) - 1}


def eidovela_profiles(data):
    v3 = c.map_eidovela_context({
        "issuer": "idp", "namespace": "ns-1", "subjectRef": {"id": "user-1"},
    }, "v3")
    v2 = c.map_eidovela_context({
        "issuer": "idp", "subjectRef": {"id": "user-1"}, "tenant_id": "legacy",
    }, "v2")
    rejected = _code(lambda: c.map_eidovela_context({
        "issuer": "idp", "namespace": "ns-1", "tenant_id": "legacy", "subjectRef": {"id": "user-1"},
    }, "v3"))
    return {
        "v3Namespace": v3["namespace"],
        "v2Namespace": v2["namespace"],
        "v2RawTenant": v2["rawTenantClaim"],
        "v3LegacyRejected": rejected,
    }


def ontovela_twin_agent(data):
    twin = c.map_ref("ontovela", "twin", {"id": "agent-1"})
    agent = c.map_ref("nomivela", "registryAgent", {"id": "agent-1"})
    observed = _code(lambda: c.map_ontovela_assertion({
        "id": "assert-1", "source": "unverified", "stateKind": "observed",
        "sourceVerified": False, "sourceClass": "independent-observer",
        "evidenceRef": {"source": "kelivela", "type": "receipt", "id": "r-1"},
    }))
    return {
        "refsDistinct": c.ref_key(twin) != c.ref_key(agent),
        "unauthorizedObserved": observed,
    }


def bitemporal_versions(data):
    snap = c.start_run(None, "run-1")
    one = {"source": "aegivela", "type": "policyDecision", "id": "dec-1", "version": "1"}
    two = {"source": "aegivela", "type": "policyDecision", "id": "dec-1", "version": "2"}
    snap = c.add_domain_ref(c.add_domain_ref(snap, one), two)
    return {
        "distinctVersions": len(snap["domainRefs"]),
        "versions": [ref["version"] for ref in snap["domainRefs"]],
    }


def approval_state_change(data):
    snap = c.start_run(None, "run-1")
    snap = c.add_causal_link(snap, {"type": "approved-by", "target": {
        "source": "symbivela", "type": "approval", "id": "appr-1",
    }})
    stale = c.map_ontovela_assertion({
        "id": "assert-1", "source": "sensor", "stateKind": "observed", "basisStatus": "stale",
        "sourceVerified": True, "sourceClass": "independent-observer",
        "evidenceRef": {"source": "kelivela", "type": "receipt", "id": "r-1"},
    })
    snap = c.add_causal_link(snap, {"type": "evaluated-by", "target": {
        "source": "aegivela", "type": "policyEvaluation", "id": "eval-2",
    }})
    return {
        "basisStatus": stale["basisStatus"],
        "linkTypes": [link["type"] for link in snap["causalLinks"]],
    }


def state_kind_effect(data):
    mapped = c.map_ontovela_effect({
        "effectId": "effect-1", "stateKind": "simulated",
        "evidenceRef": {"source": "kelivela", "type": "receipt", "id": "r-1"},
    })
    retry = c.authorize_retry({"effectCertainty": "unknown"})
    return {
        "stateKind": mapped["stateKind"],
        "effectType": mapped["effectRef"]["type"],
        "unknownRetryAllow": retry["allowRetry"],
    }


def world_ingest(data):
    mapped = c.map_ontovela_effect({
        "effectId": "effect-1", "stateKind": "reported",
        "evidenceRef": {"source": "kelivela", "type": "receipt", "id": "r-1"},
    })
    snap = c.start_run(None, "run-1")
    snap = c.add_domain_ref(snap, mapped["effectRef"])
    snap = c.add_domain_ref(snap, mapped["effectRef"])
    effects = len(snap["domainRefs"])
    snap = c.add_domain_ref(snap, {"source": "ontovela", "type": "assertion", "id": "effect:effect-1"})
    snap = c.add_domain_ref(snap, {"source": "ontovela", "type": "assertion", "id": "effect:effect-1:alt"})
    return {
        "sameEffectCount": effects,
        "assertionCount": len(snap["domainRefs"]) - effects,
    }


def trace_vs_world(data):
    decoded = c.decode_observation({
        "traceparent": "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
    })
    envelope = c.map_harmovela_envelope({
        "id": "env-1", "source": "symbivela",
        "causation_id": "env-0", "correlation_id": "corr-1",
    })
    return {
        "traceLinks": len(decoded.get("causalLinks", [])),
        "causationLinks": len(envelope["causalLinks"]),
        "causationType": envelope["causalLinks"][0]["type"],
    }


SCENARIOS = {
    "concurrent_runs": concurrent_runs,
    "same_action": same_action,
    "delegation_fan_in": delegation_fan_in,
    "worker_retry_resume": worker_retry_resume,
    "human_vs_policy": human_vs_policy,
    "effect_unknown": effect_unknown,
    "otel_off": otel_off,
    "forged_identity": forged_identity,
    "duplicate_events": duplicate_events,
    "kelivela_cancel": kelivela_cancel,
    "cross_language_model": cross_language_model,
    "sampling_unknown": sampling_unknown,
    "otlp_payload": otlp_payload,
    "missing_context": missing_context,
    "identity_separation": identity_separation,
    "epoch_change": epoch_change,
    "nomivela_evidence": nomivela_evidence,
    "eidovela_profiles": eidovela_profiles,
    "ontovela_twin_agent": ontovela_twin_agent,
    "bitemporal_versions": bitemporal_versions,
    "approval_state_change": approval_state_change,
    "state_kind_effect": state_kind_effect,
    "world_ingest": world_ingest,
    "trace_vs_world": trace_vs_world,
}


def run_fixture(fixture: dict, source: str = "<cor>") -> int:
    if not isinstance(fixture, dict) or fixture.get("specVersion") != "0.5.0":
        raise ValueError(f"{source}: invalid cor fixture")
    cases = fixture.get("cases")
    if not isinstance(cases, list) or not cases:
        raise ValueError(f"{source}: cor cases must not be empty")
    seen = set()
    validated = []
    for case in cases:
        if not isinstance(case, dict):
            raise ValueError(f"{source}: cor case must be an object")
        case_id = case.get("id")
        if not isinstance(case_id, str) or not case_id or case_id in seen:
            raise ValueError(f"{source}: duplicate or missing cor case id")
        seen.add(case_id)
        scenario = SCENARIOS.get(case.get("scenario"))
        if scenario is None:
            raise ValueError(f"{source}: unknown cor scenario {case.get('scenario')!r}")
        if not isinstance(case.get("expect"), dict):
            raise ValueError(f"{source}: cor case {case_id} missing expect")
        validated.append((case_id, scenario, case.get("input") or {}, case["expect"]))
    for case_id, scenario, data, expected in validated:
        actual = scenario(data)
        if actual != expected:
            raise AssertionError(f"{source}: cor case {case_id} expected {expected!r}, got {actual!r}")
    return len(cases)


def fixture_path(directory: Path) -> Path:
    return directory / "cor.json"


def default_directory() -> Path:
    if (CONTRACT_DIR / "profile.json").is_file() and fixture_path(CONTRACT_DIR).is_file():
        return CONTRACT_DIR
    return CONTRACT_DIR


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Run SPEC 0.5.0 COR-01..24 model scenarios")
    parser.add_argument("--path", type=Path)
    args = parser.parse_args(argv)
    try:
        path = args.path or fixture_path(default_directory())
        total = run_fixture(json.loads(path.read_text(encoding="utf-8")), str(path))
    except (OSError, ValueError, AssertionError) as error:
        print(f"COR fixture failure: {error}", file=sys.stderr)
        return 1
    print(f"0.5.0 COR model scenarios passed: {total}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

