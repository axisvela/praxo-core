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


def map_eidovela_context(record, profile: str) -> dict:
    record = _record(record, "EIDOVELA verified context")
    if profile not in ("v2", "v3"):
        raise types.invalid("EIDOVELA profile must be v2 or v3")
    issuer = _text(record, "issuer", "EIDOVELA issuer")
    subject = record.get("subjectRef")
    if isinstance(subject, dict):
        subject_id = _text(subject, "id", "EIDOVELA subjectRef.id")
    elif isinstance(subject, str):
        subject_id = _text(record, "subjectRef", "EIDOVELA subjectRef")
    else:
        raise types.invalid("EIDOVELA verified context requires subjectRef")
    if profile == "v3":
        if "tenant_id" in record:
            raise types.invalid("EIDOVELA v3 uses namespace, not legacy tenant_id")
        namespace = _text(record, "namespace", "EIDOVELA v3 namespace")
    else:
        namespace = None
    composite_id = f"{issuer}:{namespace if namespace is not None else '-'}:{subject_id}"
    result = {
        "profile": profile,
        "issuer": issuer,
        "principalRef": map_ref("eidovela", "verifiedContext", {
            "id": composite_id, "version": profile,
            "verified": record.get("verified", False),
        }, trusted=False),
        "namespace": namespace,
    }
    if profile == "v2" and "tenant_id" in record:
        raw = record["tenant_id"]
        if not isinstance(raw, str) or not raw.strip():
            raise types.invalid("EIDOVELA raw tenant_id invalid")
        result["rawTenantClaim"] = raw
    return result


def map_symbivela_record(record) -> dict:
    record = _record(record, "SYMBIVELA record")
    kind = record.get("kind")
    if kind == "approval":
        identifier = record.get("approval_id") or record.get("id")
        return map_ref("symbivela", "approval", {"id": identifier, "version": record.get("version")}
                       if "version" in record else {"id": identifier})
    if kind == "humanDecision":
        identifier = record.get("decision_id") or record.get("id")
        return map_ref("symbivela", "humanDecision", {"id": identifier, "version": record.get("version")}
                       if "version" in record else {"id": identifier})
    raise types.invalid("unknown SYMBIVELA mapping kind")


def map_rheovela_record(record) -> dict:
    record = _record(record, "RHEOVELA record")
    kind = record.get("kind")
    if kind == "process":
        identifier = record.get("stream_id") or record.get("id")
        ref = map_ref("rheovela", "process", {"id": identifier})
    elif kind == "event":
        ref = map_ref("rheovela", "event", {"id": _text(record, "id")})
    else:
        raise types.invalid("unknown RHEOVELA mapping kind")
    return {"ref": ref, "orderingAuthority": "rheovela"}


def map_aegivela_record(record) -> dict:
    record = _record(record, "AEGIVELA record")
    kind = _text(record, "kind")
    if kind not in ("policyEvaluation", "policyDecision", "approval", "grant", "evidence"):
        raise types.invalid("unknown AEGIVELA mapping kind")
    identifier = record.get("id")
    ref = map_ref("aegivela", kind, {"id": identifier} if "version" not in record
                  else {"id": identifier, "version": record["version"]})
    return {"ref": ref}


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
    return result


def _validate_observed(record: dict, label: str) -> None:
    if record.get("sourceVerified") is not True:
        raise types.invalid(f"{label}: observed state requires sourceVerified")
    if record.get("sourceClass") != "independent-observer":
        raise types.invalid(f"{label}: observed state requires independent-observer")
    evidence = record.get("evidenceRef")
    if not isinstance(evidence, dict) or not evidence:
        raise types.invalid(f"{label}: observed state requires evidenceRef")
    types.validate_ref(evidence)


def map_ontovela_assertion(record) -> dict:
    record = _record(record, "ONTOVELA StateAssertion")
    assertion_id = _text(record, "id")
    _text(record, "source")
    state_kind = _text(record, "stateKind")
    if state_kind not in PROFILE["world"]["stateKinds"]:
        raise types.invalid("ONTOVELA stateKind not in frozen enum")
    basis_status = record.get("basisStatus", "ready")
    if basis_status not in PROFILE["world"]["basisStatuses"]:
        raise types.invalid("ONTOVELA basisStatus not in frozen enum")
    if basis_status == "ready" and state_kind not in PROFILE["world"]["realBasisAllowedKinds"]:
        raise types.invalid("ONTOVELA ready basis requires observed, reported or derived state")
    if state_kind == "observed":
        _validate_observed(record, "ONTOVELA assertion")
    ref = map_ref("ontovela", "assertion", {"id": assertion_id}, trusted=False)
    result = {"assertionRef": ref, "stateKind": state_kind, "basisStatus": basis_status}
    if "evidenceRef" in record:
        result["evidenceRef"] = types.validate_ref(record["evidenceRef"], untrusted=True)
    return result


def map_ontovela_effect(record) -> dict:
    record = _record(record, "ONTOVELA effect")
    effect_id = _text(record, "effectId")
    state_kind = _text(record, "stateKind")
    if state_kind not in PROFILE["world"]["stateKinds"]:
        raise types.invalid("ONTOVELA effect stateKind is required and must be in frozen enum")
    if state_kind == "observed":
        _validate_observed(record, "ONTOVELA effect")
    if not isinstance(record.get("evidenceRef"), dict):
        raise types.invalid("ONTOVELA effect requires evidenceRef")
    effect_ref = map_ref("ontovela", "effect", {"id": effect_id}, trusted=False)
    assertion_id = record.get("assertionId") or f"effect:{effect_id}"
    if not isinstance(assertion_id, str):
        raise types.invalid("ONTOVELA assertionId must be a string")
    assertion_ref = map_ref("ontovela", "assertion", {"id": assertion_id}, trusted=False)
    return {
        "effectRef": effect_ref,
        "assertionRef": assertion_ref,
        "stateKind": state_kind,
        "evidenceRef": types.validate_ref(record["evidenceRef"], untrusted=True),
    }


def map_kelivela_record(record) -> dict:
    record = _record(record, "Kelivela record")
    kind = record.get("kind")
    if kind == "sandbox":
        ref = map_ref("kelivela", "sandbox", {"id": _text(record, "id")})
    elif kind == "operation":
        ref = map_ref("kelivela", "operation", {"id": _text(record, "id")})
    else:
        raise types.invalid("unknown Kelivela mapping kind")
    return {"ref": ref}
