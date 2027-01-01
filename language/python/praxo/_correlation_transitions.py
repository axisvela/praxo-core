from __future__ import annotations

import copy
from typing import Any, Mapping

from ._correlation_model import (
    EFFECT_CERTAINTIES,
    MAX_CAUSAL_LINKS,
    MAX_DOMAIN_REFS,
    SPEC_VERSION,
    CausalLink,
    Projection,
    Ref,
    RetryDecision,
    Snapshot,
    as_mapping,
    conflict,
    invalid,
)
from ._correlation_types import (
    link_key,
    project_ref,
    ref_key,
    valid_id,
    validate_link,
    validate_ref,
    validate_snapshot,
)

def _copy_valid(snapshot: Any, untrusted: bool = False) -> Snapshot:
    return validate_snapshot(snapshot, untrusted=untrusted)


def start_run(
    parent: Any,
    run_id: str,
    session_id: str | None = None,
    host: Any = None,
) -> Snapshot:
    run_id = valid_id(run_id)
    host_record = {} if host is None else as_mapping(host, "host context")
    allowed_host = {"scopeRef", "correlationRef", "sessionRef", "processRef"}
    if set(host_record) - allowed_host:
        raise invalid("host context contains non-host keys")
    host_types = {
        "scopeRef": ("scope",),
        "correlationRef": ("correlation",),
        "sessionRef": ("session",),
        "processRef": ("process",),
    }
    host_refs = {
        key: validate_ref(val, host_types[key])
        for key, val in host_record.items()
    }
    if parent is None:
        result: dict[str, Any] = {"runId": run_id, "rootRunId": run_id}
        if session_id is not None:
            result["sessionId"] = session_id
    else:
        p = _copy_valid(parent)
        if "runId" not in p:
            raise invalid("parent run has no runId")
        if p["runId"] == run_id:
            raise invalid("spawn runId must differ from parent runId")
        result = {
            "runId": run_id,
            "rootRunId": p.get("rootRunId") or p["runId"],
            "parentRunId": p["runId"],
        }
        for key in ("scopeRef", "correlationRef", "processRef", "sessionRef"):
            if key in p:
                result[key] = copy.deepcopy(p[key])
        if session_id is None and "sessionId" in p:
            result["sessionId"] = p["sessionId"]
        if session_id is not None:
            result["sessionId"] = session_id
    for key, ref in host_refs.items():
        result[key] = ref
    return validate_snapshot(result)


def start_action(snapshot: Any, action_id: str) -> Snapshot:
    result = dict(_copy_valid(snapshot))
    result["actionId"] = valid_id(action_id)
    result.pop("attemptId", None)
    return validate_snapshot(result)


def start_attempt(snapshot: Any, attempt_id: str) -> Snapshot:
    result = dict(_copy_valid(snapshot))
    if not result.get("actionId"):
        raise invalid("attempt requires actionId")
    attempt_id = valid_id(attempt_id)
    if attempt_id == result.get("attemptId"):
        raise invalid("attemptId must be fresh per dispatch")
    result["attemptId"] = attempt_id
    return validate_snapshot(result)


def authorize_retry(data: Any) -> RetryDecision:
    record = as_mapping(data, "retry input") if data is not None else None
    if record is None:
        raise invalid("retry input must be an object")
    certainty = record.get("effectCertainty")
    if certainty not in EFFECT_CERTAINTIES:
        raise invalid("unknown effectCertainty")
    boolean_keys = (
        "idempotent", "hasIdempotencyKey", "reconciled", "effectConfirmedAbsent",
    )
    for key in boolean_keys:
        if key in record and type(record[key]) is not bool:
            raise invalid(f"{key} must be boolean")
    idempotent = record.get("idempotent", False)
    has_key = record.get("hasIdempotencyKey", False)
    reconciled = record.get("reconciled", False)
    absent = record.get("effectConfirmedAbsent", False)
    if certainty == "committed":
        return RetryDecision(allowRetry=False, reason="committed-effect")
    if certainty in ("not-started", "proven-no-effect"):
        return RetryDecision(allowRetry=True, reason="no-effect-evidence")
    if reconciled and absent:
        return RetryDecision(allowRetry=True, reason="reconciled-absent")
    if idempotent and has_key:
        return RetryDecision(allowRetry=True, reason="idempotency-key")
    return RetryDecision(
        allowRetry=False, reason="unknown-effect-no-idempotency"
    )


def resume_run(
    previous: Any,
    new_run_id: str,
    checkpoint_ref: Any = None,
    relation: str = "resume-of",
    host_scope_ref: Any = None,
) -> Snapshot:
    p = _copy_valid(previous)
    if not p.get("runId"):
        raise invalid("previous run has no runId")
    new_run_id = valid_id(new_run_id)
    if new_run_id == p["runId"]:
        raise invalid("resume must mint a new runId")
    if relation not in ("resume-of", "retry-of"):
        raise invalid("resume relation must be resume-of or retry-of")
    result: dict[str, Any] = {"runId": new_run_id, "rootRunId": new_run_id}
    links: list[dict[str, Any]] = [
        {
            "type": relation,
            "target": {
                "source": "praxo-core",
                "type": "run",
                "id": p["runId"],
                "verified": True,
            },
        }
    ]
    if checkpoint_ref is not None:
        cref = validate_ref(checkpoint_ref, ("checkpoint",))
        result["checkpointRef"] = cref
        links.append({"type": relation, "target": cref})
    result["causalLinks"] = links
    for key in ("sessionId", "correlationRef", "processRef"):
        if key in p:
            result[key] = copy.deepcopy(p[key])
    if host_scope_ref is not None:
        result["scopeRef"] = validate_ref(host_scope_ref, ("scope",))
    return validate_snapshot(result)


def add_causal_link(
    snapshot: Any, link: Any, untrusted: bool = False
) -> Snapshot:
    result = dict(_copy_valid(snapshot))
    item = validate_link(link, untrusted=untrusted)
    links = list(result.get("causalLinks", []))
    key = link_key(item)
    if any(link_key(existing) == key for existing in links):
        return validate_snapshot(result)
    if len(links) >= MAX_CAUSAL_LINKS:
        raise invalid("causalLinks limit reached")
    result["causalLinks"] = links + [item]
    return validate_snapshot(result)


def add_domain_ref(
    snapshot: Any, ref: Any, untrusted: bool = False
) -> Snapshot:
    result = dict(_copy_valid(snapshot))
    item = validate_ref(ref, None, untrusted=untrusted)
    refs = list(result.get("domainRefs", []))
    key = ref_key(item)
    for index, existing in enumerate(refs):
        if ref_key(existing) == key:
            merged = dict(existing)
            merged["verified"] = bool(
                existing["verified"] and item["verified"]
            )
            refs[index] = merged
            result["domainRefs"] = refs
            return validate_snapshot(result)
    if len(refs) >= MAX_DOMAIN_REFS:
        raise invalid("domainRefs limit reached")
    result["domainRefs"] = refs + [item]
    return validate_snapshot(result)


def _merge_ref_pair(a: Mapping[str, Any], b: Mapping[str, Any]) -> Ref:
    merged = dict(copy.deepcopy(b))
    merged["verified"] = bool(
        a.get("verified", False) and b.get("verified", False)
    )
    return Ref(merged)


def resolve_context(
    explicit: Any,
    ambient: Any,
    untrusted_explicit: bool = False,
) -> Snapshot:
    if explicit is None and ambient is None:
        raise invalid("no context provided")
    a = _copy_valid(ambient) if ambient is not None else None
    e = (
        validate_snapshot(explicit, untrusted=untrusted_explicit)
        if explicit is not None
        else None
    )
    if e is None:
        return Snapshot(copy.deepcopy(a))
    if a is None:
        return Snapshot(copy.deepcopy(e))
    for key in ("runId", "rootRunId", "sessionId", "parentRunId"):
        if a.get(key) and e.get(key) and a[key] != e[key]:
            raise conflict(f"explicit and ambient disagree on {key}")
    ref_fields = (
        "scopeRef", "correlationRef", "sessionRef", "processRef",
        "checkpointRef",
    )
    for key in ref_fields:
        if key in a and key in e and ref_key(a[key]) != ref_key(e[key]):
            raise conflict(f"explicit and ambient disagree on {key}")
    merged: dict[str, Any] = dict(copy.deepcopy(a))
    for key in ("runId", "rootRunId", "sessionId", "parentRunId"):
        if key not in merged and key in e:
            merged[key] = e[key]
    for key in ("actionId", "attemptId"):
        if key in e:
            merged[key] = e[key]
        elif key in a:
            merged[key] = a[key]
    for key in ref_fields:
        if key in a and key in e:
            merged[key] = _merge_ref_pair(a[key], e[key])
        elif key in e:
            merged[key] = copy.deepcopy(e[key])
    domain_keys: dict[tuple[Any, ...], Ref] = {}
    for ref in a.get("domainRefs", []):
        domain_keys[ref_key(ref)] = Ref(copy.deepcopy(ref))
    for ref in e.get("domainRefs", []):
        key = ref_key(ref)
        if key in domain_keys:
            merged_ref = dict(domain_keys[key])
            merged_ref["verified"] = bool(
                merged_ref["verified"] or ref["verified"]
            )
            domain_keys[key] = Ref(merged_ref)
        else:
            domain_keys[key] = Ref(copy.deepcopy(ref))
    if domain_keys:
        merged["domainRefs"] = list(domain_keys.values())
    links: dict[tuple[Any, ...], CausalLink] = {}
    link_order: list[tuple[Any, ...]] = []
    for link in list(a.get("causalLinks", [])) + list(e.get("causalLinks", [])):
        key = link_key(link)
        if key not in links:
            link_order.append(key)
        links[key] = CausalLink(copy.deepcopy(link))
    if link_order:
        merged["causalLinks"] = [links[key] for key in link_order]
    return validate_snapshot(merged)


def project(
    snapshot: Any,
    include_scope_ref: bool = False,
    include_domain_refs: bool = False,
) -> Projection:
    snap = _copy_valid(snapshot)
    result: dict[str, Any] = {"specVersion": SPEC_VERSION}
    for key in (
        "runId", "rootRunId", "parentRunId", "actionId", "attemptId",
        "sessionId",
    ):
        if key in snap:
            result[key] = snap[key]
    for key in ("correlationRef", "sessionRef", "processRef", "checkpointRef"):
        if key in snap:
            result[key] = project_ref(snap[key])
    if include_scope_ref and "scopeRef" in snap:
        result["scopeRef"] = project_ref(snap["scopeRef"])
    if include_domain_refs and "domainRefs" in snap:
        result["domainRefs"] = [
            project_ref(ref) for ref in snap["domainRefs"]
        ]
    if "causalLinks" in snap:
        result["causalLinks"] = [
            {"type": link["type"], "target": project_ref(link["target"])}
            for link in snap["causalLinks"]
        ]
    return Projection(result)



__all__ = [
    "add_causal_link",
    "add_domain_ref",
    "authorize_retry",
    "project",
    "resolve_context",
    "resume_run",
    "start_action",
    "start_attempt",
    "start_run",
]
