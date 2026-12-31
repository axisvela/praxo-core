from __future__ import annotations

import copy
import json
import re
from typing import Any, Mapping

from ._correlation_model import (
    ERROR_CODE_INVALID,
    MAX_CAUSAL_LINKS,
    MAX_ENVELOPE_BYTES,
    MAX_PROPAGATION_CAUSAL_LINKS,
    MAX_TRACESTATE_BYTES,
    MAX_TRACESTATE_MEMBERS,
    MAX_WORKER_ENVELOPE_DOMAIN_REFS,
    MCP_META_KEY,
    PROPAGATION_KIND,
    PROPAGATION_VERSION,
    Envelope,
    Observation,
    Snapshot,
    TraceParent,
    TraceStateMember,
    as_mapping,
    invalid,
    wrap,
)
from ._correlation_types import (
    byte_len,
    canonical_json,
    has_control,
    link_key,
    project_ref,
    validate_ref,
    validate_snapshot,
    valid_id,
)

TRACEPARENT_RE = re.compile(r"^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$")
TRACESTATE_KEY_RE = re.compile(
    r"^(?:[a-z][a-z0-9_*/:-]{0,255}|[a-z0-9][a-z0-9_-]*@[a-z][a-z0-9_*-]{0,255})$"
)
TRACESTATE_VALUE_RE = re.compile(r"^[\x20-\x2b\x2d-\x3c\x3e-\x7e]+$")
ENVELOPE_KEYS = {
    "kind", "version", "runId", "rootRunId", "sessionId",
    "correlationRef", "sessionRef", "processRef", "checkpointRef",
    "domainRefs", "causalLinks",
}
OWN_RUN_SOURCE = "praxo-core"


def _zero_hex(value: str) -> bool:
    return set(value) == {"0"}


def validate_traceparent(value: Any) -> TraceParent:
    if not isinstance(value, str) or len(value) > 55:
        raise invalid(
            "traceparent must be a string of at most 55 characters"
        )
    match = TRACEPARENT_RE.fullmatch(value)
    if not match:
        raise invalid("traceparent must be strict lowercase version 00")
    trace_id, span_id, flags = match.groups()
    if _zero_hex(trace_id):
        raise invalid("traceparent trace-id must not be all zero")
    if _zero_hex(span_id):
        raise invalid("traceparent parent-id must not be all zero")
    return TraceParent(
        version="00",
        traceId=trace_id,
        spanId=span_id,
        flags=flags,
        sampled=bool(int(flags, 16) & 1),
    )


parse_trace_parent = validate_traceparent


def format_traceparent(
    trace_id: Any, span_id: Any, flags: str = "01"
) -> str:
    if not isinstance(trace_id, str) or not re.fullmatch(
        r"[0-9a-f]{32}", trace_id
    ):
        raise invalid("trace-id must be 32 lowercase hex characters")
    if _zero_hex(trace_id):
        raise invalid("trace-id must not be all zero")
    if not isinstance(span_id, str) or not re.fullmatch(
        r"[0-9a-f]{16}", span_id
    ):
        raise invalid("span-id must be 16 lowercase hex characters")
    if _zero_hex(span_id):
        raise invalid("span-id must not be all zero")
    if not isinstance(flags, str) or not re.fullmatch(r"[0-9a-f]{2}", flags):
        raise invalid("trace flags must be 2 lowercase hex characters")
    value = f"00-{trace_id}-{span_id}-{flags}"
    validate_traceparent(value)
    return value


format_trace_parent = format_traceparent


def validate_tracestate(value: Any) -> list[TraceStateMember]:
    if value is None:
        return []
    if not isinstance(value, str):
        raise invalid("tracestate must be a string")
    if has_control(value):
        raise invalid("tracestate contains control characters")
    if len(value.encode("utf-8")) > MAX_TRACESTATE_BYTES:
        raise invalid("tracestate exceeds byte limit")
    if not value.strip():
        raise invalid("tracestate must not be empty when present")
    members = value.split(",")
    if len(members) > MAX_TRACESTATE_MEMBERS:
        raise invalid("tracestate exceeds member limit")
    seen: set[str] = set()
    parsed: list[TraceStateMember] = []
    for member in members:
        text = member.strip()
        if "=" not in text:
            raise invalid("tracestate member missing '='")
        key, val = text.split("=", 1)
        if not TRACESTATE_KEY_RE.fullmatch(key):
            raise invalid("tracestate key invalid")
        if key in seen:
            raise invalid("duplicate tracestate key")
        if (
            not val
            or not TRACESTATE_VALUE_RE.fullmatch(val)
            or val.endswith(" ")
            or val.startswith(" ")
        ):
            raise invalid("tracestate value invalid")
        seen.add(key)
        parsed.append(TraceStateMember(key=key, value=val))
    return parsed


parse_trace_state = validate_tracestate


def format_tracestate(members: Any) -> str:
    if not members:
        return ""
    pieces = []
    for member in members:
        if isinstance(member, Mapping):
            key = member.get("key", "")
            value = member.get("value", "")
        else:
            key = getattr(member, "key", "")
            value = getattr(member, "value", "")
        pieces.append(f"{key}={value}")
    normalized = ",".join(pieces)
    validate_tracestate(normalized)
    return normalized


format_trace_state = format_tracestate


def encode_observation(
    trace_id: Any = None,
    span_id: Any = None,
    flags: str = "01",
    tracestate: str | None = None,
    traceparent: str | None = None,
) -> dict[str, str]:
    if traceparent is not None:
        parsed = validate_traceparent(traceparent)
        if trace_id is not None or span_id is not None:
            raise invalid("provide traceparent or trace_id/span_id, not both")
        trace_id, span_id, flags = (
            parsed["traceId"], parsed["spanId"], parsed["flags"]
        )
    traceparent_value = format_traceparent(trace_id, span_id, flags)
    headers = {"traceparent": traceparent_value}
    if tracestate is not None:
        parsed_state = validate_tracestate(tracestate)
        if parsed_state:
            headers["tracestate"] = ",".join(
                f"{item['key']}={item['value']}" for item in parsed_state
            )
    return headers


def encode_observation_from_traceparent(
    traceparent: str, trace_state: str | None = None
) -> dict[str, str]:
    parsed = validate_traceparent(traceparent)
    return encode_observation(
        parsed["traceId"],
        parsed["spanId"],
        parsed["flags"],
        trace_state,
    )


def decode_observation(headers: Any) -> Observation:
    if not isinstance(headers, Mapping):
        raise invalid("headers must be an object")
    lowered: dict[str, str] = {}
    for key, value in headers.items():
        if not isinstance(key, str) or not isinstance(value, str):
            raise invalid("header names and values must be strings")
        if has_control(value):
            raise invalid("header value contains control characters")
        lowered[key.lower()] = value
    if "traceparent" not in lowered:
        raise invalid("traceparent header is required")
    parsed = validate_traceparent(lowered["traceparent"])
    raw_state = lowered.get("tracestate")
    parsed_state = (
        validate_tracestate(raw_state) if raw_state is not None else []
    )
    normalized_state = (
        ",".join(f"{item['key']}={item['value']}" for item in parsed_state)
        or None
    )
    return Observation(
        traceId=parsed["traceId"],
        spanId=parsed["spanId"],
        flags=parsed["flags"],
        sampled=parsed["sampled"],
        tracestate=normalized_state,
    )


def encode_envelope(snapshot: Any) -> Envelope:
    validated = validate_snapshot(snapshot)
    if "runId" not in validated or "rootRunId" not in validated:
        raise invalid("propagated snapshot requires runId and rootRunId")
    envelope: dict[str, Any] = {
        "kind": PROPAGATION_KIND,
        "version": PROPAGATION_VERSION,
        "runId": validated["runId"],
        "rootRunId": validated["rootRunId"],
    }
    if "sessionId" in validated:
        envelope["sessionId"] = validated["sessionId"]
    for key in ("correlationRef", "sessionRef", "processRef", "checkpointRef"):
        if key in validated:
            envelope[key] = project_ref(validated[key])
    if "domainRefs" in validated:
        if len(validated["domainRefs"]) > MAX_WORKER_ENVELOPE_DOMAIN_REFS:
            raise invalid("domainRefs exceeds propagation limit")
        envelope["domainRefs"] = [
            project_ref(ref) for ref in validated["domainRefs"]
        ]
    if "causalLinks" in validated:
        if len(validated["causalLinks"]) > MAX_PROPAGATION_CAUSAL_LINKS:
            raise invalid("causalLinks exceeds propagation limit")
        envelope["causalLinks"] = [
            {"type": link["type"], "target": project_ref(link["target"])}
            for link in validated["causalLinks"]
        ]
    if byte_len(envelope) > MAX_ENVELOPE_BYTES:
        raise invalid("envelope exceeds byte budget")
    return Envelope(envelope)


def decode_envelope(value: Any) -> Snapshot:
    if not isinstance(value, Mapping):
        raise invalid("envelope must be an object")
    if set(value) - ENVELOPE_KEYS:
        raise invalid("envelope contains unknown fields")
    if (
        value.get("kind") != PROPAGATION_KIND
        or value.get("version") != PROPAGATION_VERSION
    ):
        raise invalid("envelope kind or version mismatch")
    if byte_len(value) > MAX_ENVELOPE_BYTES:
        raise invalid("envelope exceeds byte budget")
    snapshot: dict[str, Any] = {}
    for key in ("runId", "rootRunId", "sessionId"):
        if key in value:
            snapshot[key] = value[key]
    if "runId" not in snapshot or "rootRunId" not in snapshot:
        raise invalid("envelope requires runId and rootRunId")
    for key in ("correlationRef", "sessionRef", "processRef", "checkpointRef"):
        if key in value:
            snapshot[key] = value[key]
    for key, limit in (
        ("domainRefs", MAX_WORKER_ENVELOPE_DOMAIN_REFS),
        ("causalLinks", MAX_PROPAGATION_CAUSAL_LINKS),
    ):
        if key in value:
            if not isinstance(value[key], list) or len(value[key]) > limit:
                raise invalid(f"envelope {key} exceeds propagation limit")
            snapshot[key] = value[key]
    validated = validate_snapshot(snapshot, untrusted=True)
    for key in ("correlationRef", "sessionRef", "processRef", "checkpointRef"):
        if key in validated:
            validated[key]["verified"] = False
    for ref in validated.get("domainRefs", []):
        ref["verified"] = False
    for link in validated.get("causalLinks", []):
        link["target"]["verified"] = False
    return Snapshot(validated)


def _strict_pairs(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    result: dict[str, Any] = {}
    for key, value in pairs:
        if key in result:
            raise invalid("duplicate JSON object key")
        result[key] = value
    return result


def _loads_strict(payload: str) -> Any:
    def reject_constant(value: str) -> Any:
        raise invalid("invalid JSON constant")

    try:
        return json.loads(
            payload,
            object_pairs_hook=_strict_pairs,
            parse_constant=reject_constant,
        )
    except (json.JSONDecodeError, ValueError, TypeError) as error:
        if error.__class__.__name__ == "CorrelationError":
            raise
        raise invalid("worker payload is not valid JSON") from error


def encode_worker(snapshot: Any) -> str:
    envelope = encode_envelope(snapshot)
    encoded = canonical_json(envelope)
    if len(encoded.encode("utf-8")) > MAX_ENVELOPE_BYTES:
        raise invalid("worker envelope exceeds byte budget")
    return encoded


def decode_worker(payload: Any) -> Snapshot:
    if not isinstance(payload, (str, bytes)):
        raise invalid("worker payload must be a JSON string")
    if isinstance(payload, bytes):
        try:
            payload = payload.decode("utf-8")
        except UnicodeDecodeError as error:
            raise invalid("worker payload is not valid JSON") from error
    if len(payload.encode("utf-8")) > MAX_ENVELOPE_BYTES:
        raise invalid("worker envelope exceeds byte budget")
    data = _loads_strict(payload)
    return decode_envelope(data)


def encode_mcp_meta(snapshot: Any) -> dict[str, Envelope]:
    return {MCP_META_KEY: encode_envelope(snapshot)}


def decode_mcp_meta(meta: Any) -> Snapshot:
    if not isinstance(meta, Mapping):
        raise invalid("MCP _meta must be an object")
    if MCP_META_KEY not in meta:
        raise invalid("MCP _meta missing correlation entry")
    value = meta[MCP_META_KEY]
    if value is None:
        raise invalid("MCP _meta correlation entry is null")
    return decode_envelope(value)


def encode_snapshot(snapshot: Any) -> bytes:
    validated = validate_snapshot(snapshot)
    return canonical_json(validated).encode("utf-8")


def decode_snapshot(data: Any, untrusted: bool = False) -> Snapshot:
    if not isinstance(data, (str, bytes)):
        raise invalid("snapshot must be JSON text")
    if isinstance(data, bytes):
        try:
            data = data.decode("utf-8")
        except UnicodeDecodeError as error:
            raise invalid("snapshot is not utf-8") from error
    if len(data.encode("utf-8")) > MAX_ENVELOPE_BYTES:
        raise invalid("snapshot exceeds byte budget")
    value = _loads_strict(data)
    if not isinstance(value, Mapping):
        raise invalid("snapshot must be a JSON object")
    if any(item is None for item in value.values()):
        if "scopeRef" in value or "correlationRef" in value or "sessionRef" in value or "processRef" in value or "checkpointRef" in value:
            raise invalid("ref fields must be omitted when absent, not null")
    return validate_snapshot(value, untrusted=untrusted)


def adopt_context(
    incoming: Any,
    local_run_id: str,
    session_id: str | None = None,
    host_scope_ref: Any = None,
) -> Snapshot:
    incoming = validate_snapshot(incoming, untrusted=True)
    if "runId" not in incoming:
        raise invalid("propagated context has no runId")
    run_id = valid_id(local_run_id)
    if run_id == incoming["runId"]:
        raise invalid("adopted runId must differ from propagated runId")
    result: dict[str, Any] = {"runId": run_id, "rootRunId": run_id}
    if session_id is not None:
        result["sessionId"] = session_id
    elif "sessionId" in incoming:
        result["sessionId"] = incoming["sessionId"]
    for key in ("correlationRef", "sessionRef", "processRef", "checkpointRef"):
        if key in incoming:
            ref = dict(project_ref(incoming[key]))
            ref["verified"] = False
            result[key] = ref
    if host_scope_ref is not None:
        result["scopeRef"] = validate_ref(host_scope_ref, ("scope",))
    if "domainRefs" in incoming:
        refs = []
        for ref in incoming["domainRefs"][:MAX_WORKER_ENVELOPE_DOMAIN_REFS]:
            item = dict(project_ref(ref))
            item["verified"] = False
            refs.append(item)
        result["domainRefs"] = refs
    links: list[dict[str, Any]] = []
    for link in incoming.get("causalLinks", []):
        target = dict(project_ref(link["target"]))
        target["verified"] = False
        links.append({"type": link["type"], "target": target})
    new_link = {
        "type": "links-run",
        "target": {
            "source": OWN_RUN_SOURCE,
            "type": "run",
            "id": incoming["runId"],
            "verified": False,
        },
    }
    if not any(link_key(item) == link_key(new_link) for item in links):
        links.append(new_link)
    if links:
        if len(links) > MAX_CAUSAL_LINKS:
            raise invalid("adopted causalLinks exceed snapshot limit")
        result["causalLinks"] = links
    return validate_snapshot(result)


def adopt_worker_context(
    payload: Any,
    local_run_id: str,
    session_id: str | None = None,
    host_scope_ref: Any = None,
) -> Snapshot:
    return adopt_context(
        decode_worker(payload), local_run_id, session_id, host_scope_ref
    )


def adopt_mcp_context(
    meta: Any,
    local_run_id: str,
    session_id: str | None = None,
    host_scope_ref: Any = None,
) -> Snapshot:
    return adopt_context(
        decode_mcp_meta(meta), local_run_id, session_id, host_scope_ref
    )


__all__ = [
    "MCP_META_KEY",
    "PROPAGATION_KIND",
    "PROPAGATION_VERSION",
    "TRACEPARENT_RE",
    "adopt_context",
    "adopt_mcp_context",
    "adopt_worker_context",
    "decode_envelope",
    "decode_mcp_meta",
    "decode_observation",
    "decode_snapshot",
    "decode_worker",
    "encode_envelope",
    "encode_mcp_meta",
    "encode_observation",
    "encode_observation_from_traceparent",
    "encode_snapshot",
    "encode_worker",
    "format_trace_parent",
    "format_trace_state",
    "format_traceparent",
    "format_tracestate",
    "parse_trace_parent",
    "parse_trace_state",
    "validate_traceparent",
    "validate_tracestate",
]
