from __future__ import annotations

import copy
import json
import secrets
from typing import Any, Mapping

from ._correlation_model import (
    CAUSAL_EDGES,
    EFFECT_CERTAINTIES,
    ERROR_CODE_INVALID,
    ID_RE,
    MAX_CAUSAL_LINKS,
    MAX_DOMAIN_REFS,
    MAX_ID_LENGTH,
    MAX_REF_ID_LENGTH,
    MAX_REF_VERSION_LENGTH,
    MAX_SNAPSHOT_BYTES,
    REF_TYPES,
    REF_TYPE_RE,
    SOURCE_RE,
    SPEC_VERSION,
    CausalLink,
    CorrelationDict,
    CorrelationError,
    HostContext,
    Projection,
    ProjectionOptions,
    Ref,
    RetryDecision,
    RetryInput,
    Snapshot,
    as_mapping,
    conflict,
    error_code,
    invalid,
    wrap,
)


def canonical_json(value: Any) -> str:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), ensure_ascii=False
    )


def byte_len(value: Any) -> int:
    text = value if isinstance(value, str) else canonical_json(value)
    return len(text.encode("utf-8"))


def has_control(text: str) -> bool:
    return any(ord(ch) < 32 or ord(ch) == 127 for ch in text)


def valid_id(value: Any) -> str:
    if not isinstance(value, str) or not value or value != value.strip():
        raise invalid("id must be a non-empty trimmed string")
    if len(value) > MAX_ID_LENGTH or has_control(value):
        raise invalid("id exceeds length or contains control characters")
    if not ID_RE.fullmatch(value):
        raise invalid("id format rejected")
    return value


validate_id = valid_id


def new_id() -> str:
    while True:
        value = str(
            __import__("uuid").uuid4()
        )
        if value[14] == "4" and value[19] in "89ab":
            return value


def ref_key(ref: Mapping[str, Any]) -> tuple[Any, ...]:
    return (ref["source"], ref["type"], ref["id"], ref.get("version"))


def link_key(link: Mapping[str, Any]) -> tuple[Any, ...]:
    return (link["type"], ref_key(link["target"]))


def _ref_dict(value: Any) -> Mapping[str, Any]:
    if isinstance(value, Mapping):
        return value
    raise invalid("ref must be an object")


def validate_ref(
    value: Any,
    expected_types: Any = None,
    untrusted: bool = False,
) -> Ref:
    record = _ref_dict(value)
    allowed = {"source", "type", "id", "version", "verified"}
    if set(record) - allowed:
        raise invalid("ref contains unknown fields")
    source = record.get("source")
    rtype = record.get("type")
    rid = record.get("id")
    if not isinstance(source, str) or not SOURCE_RE.fullmatch(source):
        raise invalid("ref source invalid")
    if (
        not isinstance(rtype, str)
        or rtype not in REF_TYPES
        or not REF_TYPE_RE.fullmatch(rtype)
    ):
        raise invalid("ref type not in frozen enum")
    if expected_types is not None and rtype not in expected_types:
        raise invalid("ref type not allowed for this field or edge")
    if (
        not isinstance(rid, str)
        or not rid
        or rid != rid.strip()
        or len(rid) > MAX_REF_ID_LENGTH
        or has_control(rid)
    ):
        raise invalid("ref id invalid")
    result: dict[str, Any] = {"source": source, "type": rtype, "id": rid}
    if "version" in record:
        version = record["version"]
        if (
            not isinstance(version, str)
            or not version
            or len(version) > MAX_REF_VERSION_LENGTH
            or has_control(version)
        ):
            raise invalid("ref version invalid")
        result["version"] = version
    verified = record.get("verified", False)
    if type(verified) is not bool:
        raise invalid("ref verified must be a boolean")
    result["verified"] = False if untrusted else verified
    return Ref(result)


def project_ref(ref: Any) -> Ref:
    record = as_mapping(ref, "ref")
    result: dict[str, Any] = {
        "source": record["source"],
        "type": record["type"],
        "id": record["id"],
    }
    if "version" in record:
        result["version"] = record["version"]
    return Ref(result)


def validate_link(value: Any, untrusted: bool = False) -> CausalLink:
    if not isinstance(value, Mapping) or set(value) != {"type", "target"}:
        raise invalid("causal link must have exactly type and target")
    ltype = value["type"]
    if not isinstance(ltype, str) or ltype not in CAUSAL_EDGES:
        raise invalid("causal edge type not in frozen enum")
    target = validate_ref(
        value["target"], CAUSAL_EDGES[ltype], untrusted=untrusted
    )
    return CausalLink({"type": ltype, "target": target})


validate_causal_link = validate_link


def validate_snapshot(
    value: Any,
    untrusted: bool = False,
    profile: Any = None,
) -> Snapshot:
    if not isinstance(value, Mapping):
        raise invalid("snapshot must be an object")
    allowed = {
        "runId", "rootRunId", "parentRunId", "actionId", "attemptId",
        "sessionId", "scopeRef", "correlationRef", "sessionRef", "processRef",
        "checkpointRef", "domainRefs", "causalLinks",
    }
    if set(value) - allowed:
        raise invalid("snapshot contains unknown fields")
    result: dict[str, Any] = {}
    for key in (
        "runId", "rootRunId", "parentRunId", "actionId", "attemptId",
        "sessionId",
    ):
        if key in value:
            item = value[key]
            if key == "sessionId":
                if (
                    not isinstance(item, str)
                    or not item
                    or len(item) > 128
                    or item != item.strip()
                    or has_control(item)
                ):
                    raise invalid("sessionId invalid")
                result[key] = item
            else:
                result[key] = valid_id(item)
    if (
        "runId" in result
        and "parentRunId" in result
        and result["runId"] == result["parentRunId"]
    ):
        raise invalid("run cannot be its own parent")
    ref_fields = {
        "scopeRef": ("scope",),
        "correlationRef": ("correlation",),
        "sessionRef": ("session",),
        "processRef": ("process",),
        "checkpointRef": ("checkpoint",),
    }
    for key, allowed_types in ref_fields.items():
        if key in value:
            if value[key] is None:
                raise invalid(f"{key} must be omitted when absent, not null")
            result[key] = validate_ref(
                value[key], allowed_types, untrusted=untrusted
            )
    if "domainRefs" in value:
        raw = value["domainRefs"]
        if not isinstance(raw, list) or len(raw) > MAX_DOMAIN_REFS:
            raise invalid("domainRefs exceeds limit")
        merged: dict[tuple[Any, ...], Ref] = {}
        order: list[Ref] = []
        for item in raw:
            ref = validate_ref(item, None, untrusted=untrusted)
            key = ref_key(ref)
            if key not in merged:
                merged[key] = ref
                order.append(ref)
        if order:
            result["domainRefs"] = order
    if "causalLinks" in value:
        raw = value["causalLinks"]
        if not isinstance(raw, list) or len(raw) > MAX_CAUSAL_LINKS:
            raise invalid("causalLinks exceeds limit")
        merged_links: dict[tuple[Any, ...], CausalLink] = {}
        link_order: list[CausalLink] = []
        for item in raw:
            link = validate_link(item, untrusted=untrusted)
            key = link_key(link)
            if key not in merged_links:
                merged_links[key] = link
                link_order.append(link)
        if link_order:
            result["causalLinks"] = link_order
    if byte_len(result) > MAX_SNAPSHOT_BYTES:
        raise invalid("snapshot exceeds byte budget")
    return Snapshot(copy.deepcopy(result))


validate = validate_snapshot


def validate_snapshot_untrusted(snapshot: Any) -> Snapshot:
    return validate_snapshot(snapshot, untrusted=True)



__all__ = [
    "as_mapping",
    "byte_len",
    "canonical_json",
    "error_code",
    "has_control",
    "invalid",
    "conflict",
    "link_key",
    "new_id",
    "project_ref",
    "ref_key",
    "valid_id",
    "validate",
    "validate_causal_link",
    "validate_id",
    "validate_link",
    "validate_ref",
    "validate_snapshot",
    "validate_snapshot_untrusted",
]
