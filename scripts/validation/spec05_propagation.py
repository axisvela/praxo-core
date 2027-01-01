from __future__ import annotations

import copy
import json
import re

from scripts.validation import spec05_types as types

PROFILE = types.PROFILE
PROP = PROFILE["propagation"]
LIMITS = PROFILE["limits"]
TRACEPARENT_RE = re.compile(r"^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$")
TRACESTATE_KEY_RE = re.compile(r"^(?:[a-z][a-z0-9_*/:-]{0,255}|[a-z0-9][a-z0-9_-]*@[a-z][a-z0-9_*-]{0,255})$")
TRACESTATE_VALUE_RE = re.compile(r"^[\x20-\x2b\x2d-\x3c\x3e-\x7e]+$")
ENVELOPE_KEYS = {
    "kind", "version", "runId", "rootRunId", "sessionId",
    "correlationRef", "sessionRef", "processRef", "checkpointRef",
    "domainRefs", "causalLinks",
}
OWN_RUN_SOURCE = "praxo-core"


def _zero_hex(value: str) -> bool:
    return set(value) == {"0"}


def validate_traceparent(value) -> dict:
    if not isinstance(value, str) or len(value) > 55:
        raise types.invalid("traceparent must be a string of at most 55 characters")
    match = TRACEPARENT_RE.fullmatch(value)
    if not match:
        raise types.invalid("traceparent must be strict lowercase version 00")
    trace_id, span_id, flags = match.groups()
    if _zero_hex(trace_id):
        raise types.invalid("traceparent trace-id must not be all zero")
    if _zero_hex(span_id):
        raise types.invalid("traceparent parent-id must not be all zero")
    return {
        "version": "00",
        "traceId": trace_id,
        "spanId": span_id,
        "flags": flags,
        "sampled": bool(int(flags, 16) & 1),
    }


def format_traceparent(trace_id, span_id, flags="01") -> str:
    if not isinstance(trace_id, str) or not re.fullmatch(r"[0-9a-f]{32}", trace_id):
        raise types.invalid("trace-id must be 32 lowercase hex characters")
    if _zero_hex(trace_id):
        raise types.invalid("trace-id must not be all zero")
    if not isinstance(span_id, str) or not re.fullmatch(r"[0-9a-f]{16}", span_id):
        raise types.invalid("span-id must be 16 lowercase hex characters")
    if _zero_hex(span_id):
        raise types.invalid("span-id must not be all zero")
    if not isinstance(flags, str) or not re.fullmatch(r"[0-9a-f]{2}", flags):
        raise types.invalid("trace flags must be 2 lowercase hex characters")
    value = f"{PROP['traceparentVersion']}-{trace_id}-{span_id}-{flags}"
    validate_traceparent(value)
    return value


def validate_tracestate(value) -> list[dict]:
    if value is None:
        return []
    if not isinstance(value, str):
        raise types.invalid("tracestate must be a string")
    if types.has_control(value):
        raise types.invalid("tracestate contains control characters")
    raw_bytes = value.encode("utf-8")
    if len(raw_bytes) > LIMITS["maxTracestateBytes"]:
        raise types.invalid("tracestate exceeds byte limit")
    if not value.strip():
        raise types.invalid("tracestate must not be empty when present")
    members = value.split(",")
    if len(members) > LIMITS["maxTracestateMembers"]:
        raise types.invalid("tracestate exceeds member limit")
    seen = set()
    parsed = []
    for member in members:
        text = member.strip()
        if "=" not in text:
            raise types.invalid("tracestate member missing '='")
        key, val = text.split("=", 1)
        if not TRACESTATE_KEY_RE.fullmatch(key):
            raise types.invalid("tracestate key invalid")
        if key in seen:
            raise types.invalid("duplicate tracestate key")
        if not val or not TRACESTATE_VALUE_RE.fullmatch(val) or val.endswith(" ") or val.startswith(" "):
            raise types.invalid("tracestate value invalid")
        seen.add(key)
        parsed.append({"key": key, "value": val})
    return parsed


def encode_observation(trace_id=None, span_id=None, flags="01", tracestate=None, traceparent=None) -> dict:
    if traceparent is not None:
        parsed = validate_traceparent(traceparent)
        if trace_id is not None or span_id is not None:
            raise types.invalid("provide traceparent or trace_id/span_id, not both")
        trace_id, span_id, flags = parsed["traceId"], parsed["spanId"], parsed["flags"]
    traceparent = format_traceparent(trace_id, span_id, flags)
    headers = {"traceparent": traceparent}
    if tracestate is not None:
        parsed_state = validate_tracestate(tracestate)
        if parsed_state:
            normalized = ",".join(f"{item['key']}={item['value']}" for item in parsed_state)
            headers["tracestate"] = normalized
    return headers


def decode_observation(headers) -> dict:
    if not isinstance(headers, dict):
        raise types.invalid("headers must be an object")
    lowered = {}
    for key, value in headers.items():
        if not isinstance(key, str) or not isinstance(value, str):
            raise types.invalid("header names and values must be strings")
        if types.has_control(value):
            raise types.invalid("header value contains control characters")
        lowered[key.lower()] = value
    if "traceparent" not in lowered:
        raise types.invalid("traceparent header is required")
    parsed = validate_traceparent(lowered["traceparent"])
    tracestate_raw = lowered.get("tracestate")
    parsed_state = validate_tracestate(tracestate_raw) if tracestate_raw is not None else []
    normalized_state = ",".join(f"{item['key']}={item['value']}" for item in parsed_state) or None
    return {
        "traceId": parsed["traceId"],
        "spanId": parsed["spanId"],
        "flags": parsed["flags"],
        "sampled": parsed["sampled"],
        "tracestate": normalized_state,
    }


def _encode_ref(ref: dict) -> dict:
    return types.project_ref(ref)


def encode_envelope(snapshot) -> dict:
    validated = types.validate(snapshot)
    if "runId" not in validated or "rootRunId" not in validated:
        raise types.invalid("propagated snapshot requires runId and rootRunId")
    envelope = {
        "kind": PROP["kind"],
        "version": PROP["version"],
        "runId": validated["runId"],
        "rootRunId": validated["rootRunId"],
    }
    if "sessionId" in validated:
        envelope["sessionId"] = validated["sessionId"]
    for key in ("correlationRef", "sessionRef", "processRef", "checkpointRef"):
        if key in validated:
            envelope[key] = _encode_ref(validated[key])
    if "domainRefs" in validated:
        if len(validated["domainRefs"]) > LIMITS["maxWorkerEnvelopeDomainRefs"]:
            raise types.invalid("domainRefs exceeds propagation limit")
        envelope["domainRefs"] = [_encode_ref(ref) for ref in validated["domainRefs"]]
    if "causalLinks" in validated:
        if len(validated["causalLinks"]) > LIMITS["maxPropagationCausalLinks"]:
            raise types.invalid("causalLinks exceeds propagation limit")
        envelope["causalLinks"] = [
            {"type": link["type"], "target": _encode_ref(link["target"])}
            for link in validated["causalLinks"]
        ]
    if types.byte_len(envelope) > LIMITS["maxEnvelopeBytes"]:
        raise types.invalid("envelope exceeds byte budget")
    return envelope


def decode_envelope(value) -> dict:
    if not isinstance(value, dict):
        raise types.invalid("envelope must be an object")
    if set(value) - ENVELOPE_KEYS:
        raise types.invalid("envelope contains unknown fields")
    if value.get("kind") != PROP["kind"] or value.get("version") != PROP["version"]:
        raise types.invalid("envelope kind or version mismatch")
    if types.byte_len(value) > LIMITS["maxEnvelopeBytes"]:
        raise types.invalid("envelope exceeds byte budget")
    snapshot = {}
    for key in ("runId", "rootRunId", "sessionId"):
        if key in value:
            if key not in ("runId", "rootRunId") and key == "sessionId":
                snapshot[key] = value[key]
            else:
                snapshot[key] = value[key]
    if "runId" not in snapshot or "rootRunId" not in snapshot:
        raise types.invalid("envelope requires runId and rootRunId")
    for key in ("correlationRef", "sessionRef", "processRef", "checkpointRef"):
        if key in value:
            snapshot[key] = value[key]
    for key, limit in (("domainRefs", LIMITS["maxWorkerEnvelopeDomainRefs"]),
                       ("causalLinks", LIMITS["maxPropagationCausalLinks"])):
        if key in value:
            if not isinstance(value[key], list) or len(value[key]) > limit:
                raise types.invalid(f"envelope {key} exceeds propagation limit")
            snapshot[key] = value[key]
    validated = types.validate(snapshot, untrusted=True)
    for key in ("correlationRef", "sessionRef", "processRef", "checkpointRef"):
        if key in validated:
            validated[key]["verified"] = False
    for ref in validated.get("domainRefs", []):
        ref["verified"] = False
    for link in validated.get("causalLinks", []):
        link["target"]["verified"] = False
    return validated


def encode_worker(snapshot) -> str:
    envelope = encode_envelope(snapshot)
    encoded = types.canonical_json(envelope)
    if len(encoded.encode("utf-8")) > LIMITS["maxEnvelopeBytes"]:
        raise types.invalid("worker envelope exceeds byte budget")
    return encoded


def decode_worker(payload) -> dict:
    if not isinstance(payload, (str, bytes)):
        raise types.invalid("worker payload must be a JSON string")
    try:
        if isinstance(payload, bytes):
            payload = payload.decode("utf-8")
        if len(payload.encode("utf-8")) > LIMITS["maxEnvelopeBytes"]:
            raise types.invalid("worker envelope exceeds byte budget")
        data = json.loads(payload)
    except (UnicodeDecodeError, json.JSONDecodeError) as error:
        raise types.invalid("worker payload is not valid JSON") from error
    return decode_envelope(data)


def encode_mcp_meta(snapshot) -> dict:
    return {PROP["mcpMetaKey"]: encode_envelope(snapshot)}


def decode_mcp_meta(meta) -> dict:
    if not isinstance(meta, dict):
        raise types.invalid("MCP _meta must be an object")
    if PROP["mcpMetaKey"] not in meta:
        raise types.invalid("MCP _meta missing correlation entry")
    return decode_envelope(meta[PROP["mcpMetaKey"]])


def adopt_context(incoming: dict, local_run_id: str, session_id: str | None = None,
                  host_scope_ref: dict | None = None) -> dict:
    incoming = types.validate(incoming, untrusted=True)
    if "runId" not in incoming:
        raise types.invalid("propagated context has no runId")
    run_id = types.valid_id(local_run_id)
    if run_id == incoming["runId"]:
        raise types.invalid("adopted runId must differ from propagated runId")
    result = {"runId": run_id, "rootRunId": run_id}
    if session_id is not None:
        result["sessionId"] = session_id
    elif "sessionId" in incoming:
        result["sessionId"] = incoming["sessionId"]
    for key in ("correlationRef", "sessionRef", "processRef", "checkpointRef"):
        if key in incoming:
            ref = types.project_ref(incoming[key])
            ref["verified"] = False
            result[key] = ref
    if host_scope_ref is not None:
        result["scopeRef"] = types.validate_ref(host_scope_ref, ["scope"])
    if "domainRefs" in incoming:
        refs = []
        for ref in incoming["domainRefs"][:LIMITS["maxWorkerEnvelopeDomainRefs"]]:
            ref = types.project_ref(ref)
            ref["verified"] = False
            refs.append(ref)
        result["domainRefs"] = refs
    links = []
    for link in incoming.get("causalLinks", []):
        target = types.project_ref(link["target"])
        target["verified"] = False
        links.append({"type": link["type"], "target": target})
    new_link = {
        "type": "links-run",
        "target": {"source": OWN_RUN_SOURCE, "type": "run", "id": incoming["runId"], "verified": False},
    }
    if not any(types.link_key(item) == types.link_key(new_link) for item in links):
        links.append(new_link)
    if links:
        if len(links) > PROFILE["limits"]["maxCausalLinks"]:
            raise types.invalid("adopted causalLinks exceed snapshot limit")
        result["causalLinks"] = links
    return types.validate(result)


def adopt_worker_context(payload, local_run_id: str, session_id: str | None = None,
                         host_scope_ref: dict | None = None) -> dict:
    return adopt_context(decode_worker(payload), local_run_id, session_id, host_scope_ref)


def adopt_mcp_context(meta, local_run_id: str, session_id: str | None = None,
                      host_scope_ref: dict | None = None) -> dict:
    return adopt_context(decode_mcp_meta(meta), local_run_id, session_id, host_scope_ref)
