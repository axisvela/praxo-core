from __future__ import annotations

from scripts.validation import spec05_types as types

PROFILE = types.PROFILE

PRODUCT_TYPES = {
    "nomivela": {
        "registryAgent": "registryAgent",
        "namespace": "namespace",
        "instance": "instance",
        "evidence": "external",
    },
    "eidovela": {
        "verifiedContext": "principal",
    },
    "symbivela": {
        "approval": "approval",
        "humanDecision": "humanDecision",
    },
    "rheovela": {
        "process": "process",
        "event": "event",
    },
    "aegivela": {
        "policyEvaluation": "policyEvaluation",
        "policyDecision": "policyDecision",
        "approval": "approval",
        "grant": "grant",
        "evidence": "external",
    },
    "harmovela": {
        "envelope": "correlation",
        "event": "event",
    },
    "kelivela": {
        "sandbox": "sandbox",
        "operation": "operation",
    },
    "ontovela": {
        "twin": "twin",
        "assertion": "assertion",
        "snapshot": "snapshot",
        "effect": "effect",
        "receipt": "receipt",
    },
}


def _text(record: dict, key: str, label: str = "") -> str:
    value = record.get(key)
    if not isinstance(value, str) or not value or value != value.strip() or types.has_control(value):
        raise types.invalid(f"{label or key} must be a non-empty trimmed string")
    return value


def _record(value, label: str) -> dict:
    if not isinstance(value, dict):
        raise types.invalid(f"{label} must be an object")
    return value


def _int(record: dict, key: str, minimum: int = 1) -> int:
    value = record.get(key)
    if type(value) is not int or value < minimum:
        raise types.invalid(f"{key} must be an integer >= {minimum}")
    return value


def _bool(record: dict, key: str) -> bool:
    value = record.get(key)
    if type(value) is not bool:
        raise types.invalid(f"{key} must be boolean")
    return value


def _optional_text(record: dict, key: str) -> str:
    if key not in record:
        return ""
    return _text(record, key)


def _snake_camel(record: dict, snake: str, camel: str) -> tuple[str, object]:
    if snake in record and camel in record and record[snake] != record[camel]:
        raise types.invalid(f"conflicting {snake}/{camel} fields")
    if snake in record:
        return snake, record[snake]
    if camel in record:
        return camel, record[camel]
    return "", None


def map_ref(product: str, kind: str, record, trusted: bool = False) -> dict:
    mapping = PRODUCT_TYPES.get(product)
    if mapping is None:
        raise types.invalid(f"unknown product: {product}")
    core_type = mapping.get(kind)
    if core_type is None:
        raise types.invalid(f"unknown {product} mapping kind: {kind}")
    record = _record(record, "product record")
    ref = {"source": product, "type": core_type, "id": _text(record, "id")}
    if "version" in record:
        ref["version"] = _text(record, "version")
    if "verified" in record and type(record["verified"]) is not bool:
        raise types.invalid("verified must be boolean")
    ref["verified"] = bool(record.get("verified", False)) if trusted else False
    return types.validate_ref(ref, [core_type], untrusted=not trusted)


def map_nomivela_evidence(record) -> dict:
    record = _record(record, "NOMIVELA evidence")
    source = _text(record, "source", "evidence source")
    correlation_id = _text(record, "correlationId", "evidence correlationId")
    evidence_id = record.get("id") or f"{source}:{correlation_id}"
    if not isinstance(evidence_id, str):
        raise types.invalid("NOMIVELA evidence id must be a string")
    return map_ref("nomivela", "evidence", {"id": evidence_id, "version": record.get("version")}
                   if "version" in record else {"id": evidence_id}, trusted=False)


def _validate_eidovela_instance(value) -> dict:
    instance = _record(value, "EIDOVELA instance")
    result = {}
    for key in ("instanceId", "agentId"):
        result[key] = _text(instance, key, f"EIDOVELA instance {key}")
    result["state"] = _text(instance, "state", "EIDOVELA instance state")
    if result["state"] not in ("pending", "active", "quarantined", "terminated", "expired"):
        raise types.invalid("EIDOVELA instance state not in frozen enum")
    result["generation"] = _int(instance, "generation")
    result["tokenable"] = _bool(instance, "tokenable")
    for key in (
        "namespace", "workloadRegistrationId", "workloadId", "artifactDigest",
        "attestationRef", "leaseExpiresAt",
    ):
        if key in instance:
            result[key] = _text(instance, key, f"EIDOVELA instance {key}")
    return result


def map_eidovela_context(record, profile: str) -> dict:
    record = _record(record, "EIDOVELA verified context")
    if profile not in ("v2", "v3"):
        raise types.invalid("EIDOVELA profile must be v2 or v3")
    issuer = _text(record, "issuer", "EIDOVELA issuer")
    identity_type = record.get("identityType", "")
    if identity_type not in ("interactive", "autonomous", "digitalEmployee", ""):
        raise types.invalid("EIDOVELA identityType not in frozen enum")
    subject = record.get("subjectRef")
    subject_id = None
    if isinstance(subject, dict):
        subject_id = _text(subject, "id", "EIDOVELA subjectRef.id")
    elif isinstance(subject, str):
        subject_id = _text(record, "subjectRef", "EIDOVELA subjectRef")
    elif subject is not None:
        raise types.invalid("EIDOVELA subjectRef must be a string or object")
    if profile == "v3":
        if "tenant_id" in record:
            raise types.invalid("EIDOVELA v3 uses namespace, not legacy tenant_id")
        namespace = _text(record, "namespace", "EIDOVELA v3 namespace")
    else:
        namespace = None
    if subject_id is None:
        if profile != "v3" or identity_type != "autonomous" or not isinstance(record.get("agentId"), str):
            raise types.invalid("EIDOVELA verified context requires subjectRef unless autonomous v3")
    result = {"profile": profile, "issuer": issuer, "namespace": namespace}
    if subject_id is not None:
        composite_id = f"{issuer}:{namespace if namespace is not None else '-'}:{subject_id}"
        result["principalRef"] = map_ref("eidovela", "verifiedContext", {
            "id": composite_id, "version": profile,
            "verified": record.get("verified", False),
        }, trusted=False)
    for key in ("agentRef", "agentId", "registryClass", "authorityRootRef", "sponsorRef"):
        if key in record:
            result[key] = _text(record, key, f"EIDOVELA {key}")
    if "agentClass" in record:
        agent_class = _text(record, "agentClass", "EIDOVELA agentClass")
        if agent_class not in ("twin", "service", "ephemeral"):
            raise types.invalid("EIDOVELA agentClass not in frozen enum")
        result["agentClass"] = agent_class
    if "identityType" in record:
        result["identityType"] = identity_type
        if identity_type == "autonomous" and "subjectRef" in record:
            raise types.invalid("EIDOVELA autonomous identity must not carry subjectRef")
    if "agentState" in record:
        state = _text(record, "agentState", "EIDOVELA agentState")
        if state not in ("draft", "registered", "approved", "active", "suspended", "retired"):
            raise types.invalid("EIDOVELA agentState not in frozen enum")
        result["agentState"] = state
    if "identityState" in record:
        state = _text(record, "identityState", "EIDOVELA identityState")
        if state not in ("allocated", "bound", "active", "suspended", "revoked"):
            raise types.invalid("EIDOVELA identityState not in frozen enum")
        result["identityState"] = state
    for key in ("agentEpoch", "identityEpoch"):
        if key in record:
            result[key] = _int(record, key)
    if "tokenable" in record:
        result["tokenable"] = _bool(record, "tokenable")
    if "instance" in record:
        result["instance"] = _validate_eidovela_instance(record["instance"])
    if profile == "v2" and "tenant_id" in record:
        raw = record["tenant_id"]
        if not isinstance(raw, str) or not raw.strip():
            raise types.invalid("EIDOVELA raw tenant_id invalid")
        result["rawTenantClaim"] = raw
    return result


def map_symbivela_record(record) -> dict:
    record = _record(record, "SYMBIVELA record")
    kind = record.get("kind")
    source_system = record.get("source_system")
    if source_system is not None and source_system not in ("aegivela", "symbivela"):
        raise types.invalid("unknown SYMBIVELA source_system")
    if kind == "approval":
        source = source_system or "symbivela"
        identifier = record.get("approval_id") or record.get("id")
        if source == "aegivela":
            identifier = record.get("source_ref") or identifier
        elif record.get("source_ref") is not None:
            identifier = _text(record, "source_ref", "SYMBIVELA source_ref")
        payload = {"id": identifier}
        if "version" in record:
            payload["version"] = record["version"]
        return map_ref(source, "approval", payload)
    if kind == "humanDecision":
        identifier = record.get("decision_id") or record.get("id")
        payload = {"id": identifier}
        if "version" in record:
            payload["version"] = record["version"]
        ref = map_ref("symbivela", "humanDecision", payload)
        if "context_digest" in record:
            return {"ref": ref, "contextDigest": _text(record, "context_digest", "SYMBIVELA context_digest")}
        return ref
    raise types.invalid("unknown SYMBIVELA mapping kind")


def map_rheovela_record(record) -> dict:
    record = _record(record, "RHEOVELA record")
    kind = record.get("kind")
    if kind in ("process", "workItem", "work_item"):
        identifier = record.get("stream_id") or record.get("work_item_id") or record.get("id")
        ref = map_ref("rheovela", "process", {"id": identifier})
        if "wal_time" in record:
            raise types.invalid("RHEOVELA wall_time typo")
        lamport = record.get("lamport", record.get("lamport_clock"))
        if lamport is not None and (type(lamport) is not int or lamport < 0):
            raise types.invalid("RHEOVELA lamport must be a non-negative integer")
        lease = record.get("lease")
        if lease is not None:
            lease = _record(lease, "RHEOVELA lease")
            if "token" in lease and not isinstance(lease["token"], str):
                raise types.invalid("RHEOVELA lease token must be string")
            if "fencingToken" in lease and not isinstance(lease["fencingToken"], str):
                raise types.invalid("RHEOVELA fencingToken must be string")
            if "fencing_token" in lease and not isinstance(lease["fencing_token"], str):
                raise types.invalid("RHEOVELA fencing_token must be string")
        result = {"ref": ref, "orderingAuthority": "rheovela"}
        if kind in ("workItem", "work_item"):
            result["workItemId"] = _text(record, "work_item_id", "RHEOVELA work_item_id") if "work_item_id" in record else _text(record, "id", "RHEOVELA id")
        return result
    if kind == "event":
        ref = map_ref("rheovela", "event", {"id": _text(record, "id")})
        result = {"ref": ref, "orderingAuthority": "rheovela"}
        if "stream_id" in record:
            result["streamId"] = _text(record, "stream_id", "RHEOVELA stream_id")
        if "lamport_clock" in record or "lamport" in record:
            lamport = record.get("lamport_clock", record.get("lamport"))
            if type(lamport) is not int or lamport < 0:
                raise types.invalid("RHEOVELA lamport_clock must be a non-negative integer")
            result["lamportClock"] = lamport
        if "wall_time" in record:
            result["wallTime"] = _text(record, "wall_time", "RHEOVELA wall_time")
        return result
    raise types.invalid("unknown RHEOVELA mapping kind")


def map_aegivela_record(record) -> dict:
    record = _record(record, "AEGIVELA record")
    kind = _text(record, "kind")
    if kind not in ("policyEvaluation", "policyDecision", "approval", "grant", "evidence"):
        raise types.invalid("unknown AEGIVELA mapping kind")
    for snake, camel in (("trace_id", "traceId"), ("evaluation_id", "evaluationId")):
        if snake in record and camel in record and record[snake] != record[camel]:
            raise types.invalid(f"conflicting AEGIVELA {snake}/{camel}")
    if "trace_id" in record:
        _text(record, "trace_id", "AEGIVELA trace_id")
    if "traceId" in record:
        _text(record, "traceId", "AEGIVELA traceId")
    if kind == "policyEvaluation":
        identifier = record.get("evaluationId") or record.get("evaluation_id") or record.get("id")
    else:
        identifier = record.get("decisionId") or record.get("id")
    payload = {"id": identifier}
    if "version" in record:
        payload["version"] = record["version"]
    result = {"ref": map_ref("aegivela", kind, payload)}
    evaluation_id = record.get("policyEvaluationId") or record.get("evaluationId") or record.get("evaluation_id")
    if kind == "policyDecision" and evaluation_id is not None:
        result["evaluationRef"] = map_ref("aegivela", "policyEvaluation", {"id": evaluation_id})
    return result


def map_harmovela_envelope(record) -> dict:
    record = _record(record, "Harmovela envelope")
    envelope_id = _text(record, "id")
    _text(record, "source")
    event_ref = map_ref("harmovela", "event", {"id": envelope_id})
    result = {"eventRef": event_ref, "causalLinks": []}
    if "correlation_id" in record:
        result["correlationRef"] = {
            "source": "harmovela", "type": "correlation", "id": _text(record, "correlation_id"),
            "verified": False,
        }
    if "causation_id" in record:
        result["causalLinks"].append({"type": "triggered-by", "target": {
            "source": "harmovela", "type": "event", "id": _text(record, "causation_id"),
            "verified": False,
        }})
    for key in ("target", "topic", "session_id", "conversation_id", "task_id", "parent_task_id"):
        if key in record:
            result[key] = _text(record, key, f"Harmovela {key}")
    if "delivery" in record:
        delivery = _record(record["delivery"], "Harmovela delivery")
        if "mode" in delivery and delivery["mode"] not in ("best_effort", "at_least_once", "replayable"):
            raise types.invalid("Harmovela delivery.mode not in frozen enum")
        if "sequence" in delivery and (type(delivery["sequence"]) is not int or delivery["sequence"] < 0):
            raise types.invalid("Harmovela delivery.sequence must be non-negative integer")
        if "cursor" in delivery:
            _text(delivery, "cursor", "Harmovela delivery.cursor")
        if "ack" in delivery and type(delivery["ack"]) is not bool:
            raise types.invalid("Harmovela delivery.ack must be boolean")
    if "source_trust" in record:
        if record["source_trust"] not in ("verified", "attested", "unverified", "signed"):
            raise types.invalid("Harmovela source_trust not in frozen enum")
        result["sourceTrust"] = record["source_trust"]
    if "evidence_chain" in record:
        chain = record["evidence_chain"]
        if not isinstance(chain, list):
            raise types.invalid("Harmovela evidence_chain must be array")
        normalized = []
        for item in chain:
            item = _record(item, "Harmovela evidence_chain item")
            normalized.append({
                "source": _text(item, "source", "Harmovela evidence source"),
                "id": _text(item, "id", "Harmovela evidence id"),
            })
        result["evidenceChain"] = normalized
    return result


def _validate_observed(record: dict, label: str) -> None:
    source_verified = record.get("sourceVerified", record.get("source_verified"))
    source_class = record.get("sourceClass", record.get("source_class"))
    evidence = record.get("evidenceRef", record.get("evidence_ref"))
    if source_verified is not True:
        raise types.invalid(f"{label}: observed state requires sourceVerified")
    if source_class != "independent-observer":
        raise types.invalid(f"{label}: observed state requires independent-observer")
    if not isinstance(evidence, dict) or not evidence:
        raise types.invalid(f"{label}: observed state requires evidenceRef")
    types.validate_ref(evidence)


def map_ontovela_assertion(record) -> dict:
    record = _record(record, "ONTOVELA StateAssertion")
    assertion_id = record.get("id")
    if not isinstance(assertion_id, str):
        raise types.invalid("ONTOVELA id required")
    assertion_id = _text(record, "id")
    _text(record, "source")
    kind_key, state_kind = _snake_camel(record, "state_kind", "stateKind")
    if not isinstance(state_kind, str):
        raise types.invalid("ONTOVELA stateKind required")
    state_kind = _text(record, kind_key)
    if state_kind not in PROFILE["world"]["stateKinds"]:
        raise types.invalid("ONTOVELA stateKind not in frozen enum")
    basis_key, basis_status = _snake_camel(record, "basis_status", "basisStatus")
    if basis_status is None:
        basis_status = "ready"
    if basis_status not in PROFILE["world"]["basisStatuses"]:
        raise types.invalid("ONTOVELA basisStatus not in frozen enum")
    if basis_status == "ready" and state_kind not in PROFILE["world"]["realBasisAllowedKinds"]:
        raise types.invalid("ONTOVELA ready basis requires observed, reported or derived state")
    if state_kind == "observed":
        _validate_observed(record, "ONTOVELA assertion")
    ref = map_ref("ontovela", "assertion", {"id": assertion_id}, trusted=False)
    result = {"assertionRef": ref, "stateKind": state_kind, "basisStatus": basis_status}
    evidence_key, evidence = _snake_camel(record, "evidence_ref", "evidenceRef")
    if evidence is not None:
        result["evidenceRef"] = types.validate_ref(evidence, untrusted=True)
    for snake, camel, out in (("event_time", "eventTime", "eventTime"), ("system_time", "systemTime", "systemTime"), ("as_of", "asOf", "asOf"), ("as_known", "asKnown", "asKnown")):
        found_key, value = _snake_camel(record, snake, camel)
        if value is not None:
            if not isinstance(value, str):
                raise types.invalid(f"ONTOVELA {out} must be string")
            result[out] = value
    return result


def map_ontovela_effect(record) -> dict:
    record = _record(record, "ONTOVELA effect")
    effect_id = record.get("effectId", record.get("effect_id"))
    if not isinstance(effect_id, str):
        raise types.invalid("ONTOVELA effectId must be string")
    effect_id = _text(record, "effectId" if "effectId" in record else "effect_id")
    kind_key, state_kind = _snake_camel(record, "state_kind", "stateKind")
    if not isinstance(state_kind, str):
        raise types.invalid("ONTOVELA effect stateKind is required and must be in frozen enum")
    state_kind = _text(record, kind_key)
    if state_kind not in PROFILE["world"]["stateKinds"]:
        raise types.invalid("ONTOVELA effect stateKind is required and must be in frozen enum")
    if state_kind == "observed":
        _validate_observed(record, "ONTOVELA effect")
    evidence_key, evidence = _snake_camel(record, "evidence_ref", "evidenceRef")
    if not isinstance(evidence, dict):
        raise types.invalid("ONTOVELA effect requires evidenceRef")
    effect_ref = map_ref("ontovela", "effect", {"id": effect_id}, trusted=False)
    assertion_id = record.get("assertionId") or record.get("assertion_id") or f"effect:{effect_id}"
    if not isinstance(assertion_id, str):
        raise types.invalid("ONTOVELA assertionId must be a string")
    assertion_ref = map_ref("ontovela", "assertion", {"id": assertion_id}, trusted=False)
    result = {
        "effectRef": effect_ref,
        "assertionRef": assertion_ref,
        "stateKind": state_kind,
        "evidenceRef": types.validate_ref(record[evidence_key], untrusted=True),
    }
    for snake, camel, out in (("event_time", "eventTime", "eventTime"), ("system_time", "systemTime", "systemTime")):
        found_key, value = _snake_camel(record, snake, camel)
        if value is not None:
            if not isinstance(value, str):
                raise types.invalid(f"ONTOVELA {out} must be string")
            result[out] = value
    return result


def map_kelivela_record(record) -> dict:
    record = _record(record, "Kelivela record")
    kind = record.get("kind")
    if kind == "sandbox":
        ref = map_ref("kelivela", "sandbox", {"id": _text(record, "id")})
    elif kind == "operation":
        ref = map_ref("kelivela", "operation", {"id": _text(record, "id")})
    else:
        raise types.invalid("unknown Kelivela mapping kind")
    result = {"ref": ref}
    if kind != "operation":
        return result
    state = record.get("state")
    if state is not None:
        if state not in ("queued", "running", "cancel_requested", "outcome_unknown", "succeeded", "failed", "canceled"):
            raise types.invalid("Kelivela operation state not in frozen enum")
        result["state"] = state
    stop_evidence = record.get("stopEvidence", record.get("stop_evidence"))
    if stop_evidence is not None:
        if not isinstance(stop_evidence, str) or not stop_evidence:
            raise types.invalid("Kelivela stopEvidence must be non-empty string")
        result["stopEvidence"] = stop_evidence
    effect = record.get("effectCertainty", record.get("effect_certainty"))
    if effect is not None:
        if effect not in PROFILE["world"]["effectCertaintyValues"]:
            raise types.invalid("Kelivela effectCertainty not in frozen enum")
        result["effectCertainty"] = effect
    if state is not None or stop_evidence is not None or effect is not None:
        if "effectCertainty" not in result:
            if state in ("queued",) or (state == "canceled" and stop_evidence == "not_started"):
                result["effectCertainty"] = "not-started"
            elif state == "outcome_unknown":
                result["effectCertainty"] = "unknown"
            elif state == "succeeded" and record.get("exitCode", record.get("exit_code")) == 0:
                result["effectCertainty"] = "committed"
            else:
                result["effectCertainty"] = "unknown"
        if state == "outcome_unknown":
            if result["effectCertainty"] != "unknown":
                raise types.invalid("Kelivela outcome_unknown requires unknown effect certainty")
            result["outcomeUnknown"] = True
            result["retryAuthorized"] = False
        if result.get("effectCertainty") == "unknown":
            result["retryAuthorized"] = False
    return result
