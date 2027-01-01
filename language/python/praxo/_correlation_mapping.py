from __future__ import annotations

from typing import Any, Mapping

from ._correlation_model import invalid, wrap
from ._correlation_types import byte_len, ref_key, validate_ref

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


def _text(record: Mapping[str, Any], key: str, label: str = "") -> str:
    value = record.get(key)
    if (
        not isinstance(value, str)
        or not value
        or value != value.strip()
        or any(ord(ch) < 32 or ord(ch) == 127 for ch in value)
    ):
        raise invalid(
            f"{label or key} must be a non-empty trimmed string"
        )
    return value


def _record(value: Any, label: str) -> Mapping[str, Any]:
    if not isinstance(value, Mapping):
        raise invalid(f"{label} must be an object")
    return value


def _int(record: Mapping[str, Any], key: str, minimum: int = 1) -> int:
    value = record.get(key)
    if type(value) is not int or value < minimum:
        raise invalid(f"{key} must be an integer >= {minimum}")
    return value


def _bool(record: Mapping[str, Any], key: str) -> bool:
    value = record.get(key)
    if type(value) is not bool:
        raise invalid(f"{key} must be boolean")
    return value


def _optional_text(record: Mapping[str, Any], key: str) -> str:
    if key not in record:
        return ""
    return _text(record, key)


def _snake_camel(
    record: Mapping[str, Any], snake: str, camel: str
) -> tuple[str, Any]:
    if snake in record and camel in record and record[snake] != record[camel]:
        raise invalid(f"conflicting {snake}/{camel} fields")
    if snake in record:
        return snake, record[snake]
    if camel in record:
        return camel, record[camel]
    return "", None


def map_ref(
    product: str,
    kind: str,
    record: Any,
    trusted: bool = False,
) -> Any:
    mapping = PRODUCT_TYPES.get(product)
    if mapping is None:
        raise invalid(f"unknown product: {product}")
    core_type = mapping.get(kind)
    if core_type is None:
        raise invalid(f"unknown {product} mapping kind: {kind}")
    record = _record(record, "product record")
    ref: dict[str, Any] = {
        "source": product,
        "type": core_type,
        "id": _text(record, "id"),
    }
    if "version" in record:
        ref["version"] = _text(record, "version")
    if "verified" in record and type(record["verified"]) is not bool:
        raise invalid("verified must be boolean")
    ref["verified"] = (
        bool(record.get("verified", False)) if trusted else False
    )
    return wrap(validate_ref(ref, [core_type], untrusted=not trusted))


def map_nomivela_evidence(record: Any) -> Any:
    record = _record(record, "NOMIVELA evidence")
    source = _text(record, "source", "evidence source")
    correlation_id = _text(
        record, "correlationId", "evidence correlationId"
    )
    evidence_id = record.get("id") or f"{source}:{correlation_id}"
    if not isinstance(evidence_id, str):
        raise invalid("NOMIVELA evidence id must be a string")
    payload = {"id": evidence_id}
    if "version" in record:
        payload["version"] = record["version"]
    return map_ref("nomivela", "evidence", payload, trusted=False)


def _validate_eidovela_instance(value: Any) -> dict[str, Any]:
    instance = _record(value, "EIDOVELA instance")
    result: dict[str, Any] = {}
    for key in ("instanceId", "agentId"):
        result[key] = _text(instance, key, f"EIDOVELA instance {key}")
    result["state"] = _text(instance, "state", "EIDOVELA instance state")
    if result["state"] not in (
        "pending", "active", "quarantined", "terminated", "expired",
    ):
        raise invalid("EIDOVELA instance state not in frozen enum")
    result["generation"] = _int(instance, "generation")
    result["tokenable"] = _bool(instance, "tokenable")
    for key in (
        "namespace", "workloadRegistrationId", "workloadId", "artifactDigest",
        "attestationRef", "leaseExpiresAt",
    ):
        if key in instance:
            result[key] = _text(instance, key, f"EIDOVELA instance {key}")
    return result


def map_eidovela_context(record: Any, profile: str) -> Any:
    record = _record(record, "EIDOVELA verified context")
    if profile not in ("v2", "v3"):
        raise invalid("EIDOVELA profile must be v2 or v3")
    issuer = _text(record, "issuer", "EIDOVELA issuer")
    identity_type = record.get("identityType", "")
    if identity_type not in (
        "interactive", "autonomous", "digitalEmployee", "",
    ):
        raise invalid("EIDOVELA identityType not in frozen enum")
    subject = record.get("subjectRef")
    subject_id = None
    if isinstance(subject, Mapping):
        subject_id = _text(subject, "id", "EIDOVELA subjectRef.id")
    elif isinstance(subject, str):
        subject_id = _text(record, "subjectRef", "EIDOVELA subjectRef")
    elif subject is not None:
        raise invalid("EIDOVELA subjectRef must be a string or object")
    if profile == "v3":
        if "tenant_id" in record:
            raise invalid("EIDOVELA v3 uses namespace, not legacy tenant_id")
        namespace: str | None = _text(
            record, "namespace", "EIDOVELA v3 namespace"
        )
    else:
        namespace = None
    if subject_id is None:
        if (
            profile != "v3"
            or identity_type != "autonomous"
            or not isinstance(record.get("agentId"), str)
        ):
            raise invalid(
                "EIDOVELA verified context requires subjectRef unless autonomous v3"
            )
    result: dict[str, Any] = {
        "profile": profile,
        "issuer": issuer,
        "namespace": namespace,
    }
    if subject_id is not None:
        composite_id = (
            f"{issuer}:{namespace if namespace is not None else '-'}:{subject_id}"
        )
        result["principalRef"] = map_ref(
            "eidovela",
            "verifiedContext",
            {
                "id": composite_id,
                "version": profile,
                "verified": record.get("verified", False),
            },
            trusted=False,
        )
    for key in (
        "agentRef", "agentId", "registryClass", "authorityRootRef",
        "sponsorRef",
    ):
        if key in record:
            result[key] = _text(record, key, f"EIDOVELA {key}")
    if "agentClass" in record:
        agent_class = _text(record, "agentClass", "EIDOVELA agentClass")
        if agent_class not in ("twin", "service", "ephemeral"):
            raise invalid("EIDOVELA agentClass not in frozen enum")
        result["agentClass"] = agent_class
    if "identityType" in record:
        result["identityType"] = identity_type
        if identity_type == "autonomous" and "subjectRef" in record:
            raise invalid(
                "EIDOVELA autonomous identity must not carry subjectRef"
            )
    if "agentState" in record:
        state = _text(record, "agentState", "EIDOVELA agentState")
        if state not in (
            "draft", "registered", "approved", "active", "suspended",
            "retired",
        ):
            raise invalid("EIDOVELA agentState not in frozen enum")
        result["agentState"] = state
    if "identityState" in record:
        state = _text(record, "identityState", "EIDOVELA identityState")
        if state not in (
            "allocated", "bound", "active", "suspended", "revoked",
        ):
            raise invalid("EIDOVELA identityState not in frozen enum")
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
            raise invalid("EIDOVELA raw tenant_id invalid")
        result["rawTenantClaim"] = raw
    return wrap(result)


def map_symbivela_record(record: Any) -> Any:
    record = _record(record, "SYMBIVELA record")
    kind = record.get("kind")
    source_system = record.get("source_system")
    if source_system is not None and source_system not in (
        "aegivela", "symbivela",
    ):
        raise invalid("unknown SYMBIVELA source_system")
    if kind == "approval":
        source = source_system or "symbivela"
        identifier = record.get("approval_id") or record.get("id")
        if source == "aegivela":
            identifier = record.get("source_ref") or identifier
        elif record.get("source_ref") is not None:
            identifier = _text(
                record, "source_ref", "SYMBIVELA source_ref"
            )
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
            return wrap(
                {
                    "ref": ref,
                    "contextDigest": _text(
                        record, "context_digest", "SYMBIVELA context_digest"
                    ),
                }
            )
        return ref
    raise invalid("unknown SYMBIVELA mapping kind")


def map_rheovela_record(record: Any) -> Any:
    record = _record(record, "RHEOVELA record")
    kind = record.get("kind")
    if kind in ("process", "workItem", "work_item"):
        identifier = (
            record.get("stream_id")
            or record.get("work_item_id")
            or record.get("id")
        )
        ref = map_ref("rheovela", "process", {"id": identifier})
        if "wal_time" in record:
            raise invalid("RHEOVELA wall_time typo")
        lamport = record.get("lamport", record.get("lamport_clock"))
        if lamport is not None and (
            type(lamport) is not int or lamport < 0
        ):
            raise invalid(
                "RHEOVELA lamport must be a non-negative integer"
            )
        lease = record.get("lease")
        if lease is not None:
            lease = _record(lease, "RHEOVELA lease")
            for key in ("token", "fencingToken", "fencing_token"):
                if key in lease and not isinstance(lease[key], str):
                    raise invalid(f"RHEOVELA {key} must be string")
        result: dict[str, Any] = {
            "ref": ref,
            "orderingAuthority": "rheovela",
        }
        if kind in ("workItem", "work_item"):
            result["workItemId"] = (
                _text(record, "work_item_id", "RHEOVELA work_item_id")
                if "work_item_id" in record
                else _text(record, "id", "RHEOVELA id")
            )
        return wrap(result)
    if kind == "event":
        ref = map_ref("rheovela", "event", {"id": _text(record, "id")})
        result = {"ref": ref, "orderingAuthority": "rheovela"}
        if "stream_id" in record:
            result["streamId"] = _text(
                record, "stream_id", "RHEOVELA stream_id"
            )
        if "lamport_clock" in record or "lamport" in record:
            lamport = record.get("lamport_clock", record.get("lamport"))
            if type(lamport) is not int or lamport < 0:
                raise invalid(
                    "RHEOVELA lamport_clock must be a non-negative integer"
                )
            result["lamportClock"] = lamport
        if "wall_time" in record:
            result["wallTime"] = _text(
                record, "wall_time", "RHEOVELA wall_time"
            )
        return wrap(result)
    raise invalid("unknown RHEOVELA mapping kind")


def map_aegivela_record(record: Any) -> Any:
    record = _record(record, "AEGIVELA record")
    kind = _text(record, "kind")
    if kind not in (
        "policyEvaluation", "policyDecision", "approval", "grant", "evidence",
    ):
        raise invalid("unknown AEGIVELA mapping kind")
    for snake, camel in (
        ("trace_id", "traceId"),
        ("evaluation_id", "evaluationId"),
    ):
        if (
            snake in record
            and camel in record
            and record[snake] != record[camel]
        ):
            raise invalid(f"conflicting AEGIVELA {snake}/{camel}")
    if "trace_id" in record:
        _text(record, "trace_id", "AEGIVELA trace_id")
    if "traceId" in record:
        _text(record, "traceId", "AEGIVELA traceId")
    if kind == "policyEvaluation":
        identifier = (
            record.get("evaluationId")
            or record.get("evaluation_id")
            or record.get("id")
        )
    else:
        identifier = record.get("decisionId") or record.get("id")
    payload = {"id": identifier}
    if "version" in record:
        payload["version"] = record["version"]
    result: dict[str, Any] = {"ref": map_ref("aegivela", kind, payload)}
    evaluation_id = (
        record.get("policyEvaluationId")
        or record.get("evaluationId")
        or record.get("evaluation_id")
    )
    if kind == "policyDecision" and evaluation_id is not None:
        result["evaluationRef"] = map_ref(
            "aegivela", "policyEvaluation", {"id": evaluation_id}
        )
    return wrap(result)


def map_harmovela_envelope(record: Any) -> Any:
    record = _record(record, "Harmovela envelope")
    envelope_id = _text(record, "id")
    _text(record, "source")
    event_ref = map_ref("harmovela", "event", {"id": envelope_id})
    result: dict[str, Any] = {"eventRef": event_ref, "causalLinks": []}
    if "correlation_id" in record:
        result["correlationRef"] = {
            "source": "harmovela",
            "type": "correlation",
            "id": _text(record, "correlation_id"),
            "verified": False,
        }
    if "causation_id" in record:
        result["causalLinks"].append(
            {
                "type": "triggered-by",
                "target": {
                    "source": "harmovela",
                    "type": "event",
                    "id": _text(record, "causation_id"),
                    "verified": False,
                },
            }
        )
    for key in (
        "target", "topic", "session_id", "conversation_id", "task_id",
        "parent_task_id",
    ):
        if key in record:
            result[key] = _text(record, key, f"Harmovela {key}")
    if "delivery" in record:
        delivery = _record(record["delivery"], "Harmovela delivery")
        if "mode" in delivery and delivery["mode"] not in (
            "best_effort", "at_least_once", "replayable",
        ):
            raise invalid("Harmovela delivery.mode not in frozen enum")
        if "sequence" in delivery and (
            type(delivery["sequence"]) is not int or delivery["sequence"] < 0
        ):
            raise invalid(
                "Harmovela delivery.sequence must be non-negative integer"
            )
        if "cursor" in delivery:
            _text(delivery, "cursor", "Harmovela delivery.cursor")
        if "ack" in delivery and type(delivery["ack"]) is not bool:
            raise invalid("Harmovela delivery.ack must be boolean")
    if "source_trust" in record:
        if record["source_trust"] not in (
            "verified", "attested", "unverified", "signed",
        ):
            raise invalid("Harmovela source_trust not in frozen enum")
        result["sourceTrust"] = record["source_trust"]
    if "evidence_chain" in record:
        chain = record["evidence_chain"]
        if not isinstance(chain, list):
            raise invalid("Harmovela evidence_chain must be array")
        normalized = []
        for item in chain:
            item = _record(item, "Harmovela evidence_chain item")
            normalized.append(
                {
                    "source": _text(
                        item, "source", "Harmovela evidence source"
                    ),
                    "id": _text(item, "id", "Harmovela evidence id"),
                }
            )
        result["evidenceChain"] = normalized
    return wrap(result)


__all__ = [
    "PRODUCT_TYPES",
    "map_aegivela_record",
    "map_eidovela_context",
    "map_harmovela_envelope",
    "map_nomivela_evidence",
    "map_ref",
    "map_rheovela_record",
    "map_symbivela_record",
]
