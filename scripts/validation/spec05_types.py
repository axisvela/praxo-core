from __future__ import annotations

import copy
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[2]
INVALID_CODE = "AGENT_CORRELATION_INVALID"
CONFLICT_CODE = "AGENT_CORRELATION_CONFLICT"
SOURCE_RE = re.compile(r"^[a-z0-9][a-z0-9._-]{0,63}$")
REF_TYPE_RE = re.compile(r"^[a-z][a-zA-Z0-9]{0,63}$")
ID_RE = re.compile(r"^[A-Za-z0-9._:-]{1,128}$")
UUIDV4_RE = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$")
EFFECT_CERTAINTIES = ("not-started", "proven-no-effect", "committed", "unknown")


class Spec05Error(Exception):
    def __init__(self, code: str, detail: str = ""):
        super().__init__(detail or code)
        self.code = code


def invalid(detail: str = "") -> Spec05Error:
    return Spec05Error(INVALID_CODE, detail)


def conflict(detail: str = "") -> Spec05Error:
    return Spec05Error(CONFLICT_CODE, detail)


def load_profile(root: Path | None = None) -> dict:
    base = root or ROOT
    for rel in ("spec/contract-0.5.0/profile.json", "spec/proposals/0.5.0/profile.json"):
        path = base / rel
        if path.is_file():
            return json.loads(path.read_text(encoding="utf-8"))
    raise FileNotFoundError("0.5.0 profile.json not found")


PROFILE = load_profile()


def canonical_json(value) -> str:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False)


def byte_len(value) -> int:
    if isinstance(value, str):
        text = value
    else:
        text = canonical_json(value)
    return len(text.encode("utf-8"))


def has_control(text: str) -> bool:
    return any(ord(ch) < 32 or ord(ch) == 127 for ch in text)


def valid_id(value) -> str:
    if not isinstance(value, str) or not value or value != value.strip():
        raise invalid("id must be a non-empty trimmed string")
    if len(value) > PROFILE["idRules"]["maxIdLength"] or has_control(value):
        raise invalid("id exceeds length or contains control characters")
    if not ID_RE.fullmatch(value):
        raise invalid("id format rejected")
    return value


def ref_key(ref: dict) -> tuple:
    return (ref["source"], ref["type"], ref["id"], ref.get("version"))


def link_key(link: dict) -> tuple:
    return (link["type"], ref_key(link["target"]))


def validate_ref(value, expected_types=None, untrusted: bool = False) -> dict:
    if not isinstance(value, dict):
        raise invalid("ref must be an object")
    allowed = set(PROFILE["ref"]["allowedKeys"])
    if set(value) - allowed:
        raise invalid("ref contains unknown fields")
    source = value.get("source")
    rtype = value.get("type")
    rid = value.get("id")
    if not isinstance(source, str) or not SOURCE_RE.fullmatch(source):
        raise invalid("ref source invalid")
    if not isinstance(rtype, str) or rtype not in PROFILE["ref"]["types"] or not REF_TYPE_RE.fullmatch(rtype):
        raise invalid("ref type not in frozen enum")
    if expected_types is not None and rtype not in expected_types:
        raise invalid("ref type not allowed for this field or edge")
    if not isinstance(rid, str) or not rid or rid != rid.strip() or len(rid) > PROFILE["limits"]["maxRefIdLength"] or has_control(rid):
        raise invalid("ref id invalid")
    result = {"source": source, "type": rtype, "id": rid}
    if "version" in value:
        version = value["version"]
        if not isinstance(version, str) or not version or len(version) > PROFILE["limits"]["maxRefVersionLength"] or has_control(version):
            raise invalid("ref version invalid")
        result["version"] = version
    verified = value.get("verified", False)
    if type(verified) is not bool:
        raise invalid("ref verified must be a boolean")
    result["verified"] = False if untrusted else verified
    return result


def project_ref(ref: dict) -> dict:
    result = {"source": ref["source"], "type": ref["type"], "id": ref["id"]}
    if "version" in ref:
        result["version"] = ref["version"]
    return result


def validate_link(value, untrusted: bool = False) -> dict:
    if not isinstance(value, dict) or set(value) != {"type", "target"}:
        raise invalid("causal link must have exactly type and target")
    ltype = value["type"]
    edges = PROFILE["causalEdges"]
    if not isinstance(ltype, str) or ltype not in edges:
        raise invalid("causal edge type not in frozen enum")
    target = validate_ref(value["target"], edges[ltype], untrusted=untrusted)
    return {"type": ltype, "target": target}


def validate(value, untrusted: bool = False, profile: dict | None = None) -> dict:
    prof = profile or PROFILE
    if not isinstance(value, dict):
        raise invalid("snapshot must be an object")
    fields = set(prof["snapshot"]["fields"])
    if set(value) - fields:
        raise invalid("snapshot contains unknown fields")
    limits = prof["limits"]
    result = {}
    for key in prof["snapshot"]["stringFields"]:
        if key in value:
            item = value[key]
            if key == "sessionId":
                if not isinstance(item, str) or not item or len(item) > 128 or item != item.strip() or has_control(item):
                    raise invalid("sessionId invalid")
                result[key] = item
            else:
                result[key] = valid_id(item)
    if "runId" in result and "parentRunId" in result and result["runId"] == result["parentRunId"]:
        raise invalid("run cannot be its own parent")
    ref_fields = prof["snapshot"]["refFields"]
    for key, allowed_types in ref_fields.items():
        if key in value:
            if value[key] is None:
                raise invalid(f"{key} must be omitted when absent, not null")
            result[key] = validate_ref(value[key], allowed_types, untrusted=untrusted)
    if "domainRefs" in value:
        raw = value["domainRefs"]
        if not isinstance(raw, list) or len(raw) > limits["maxDomainRefs"]:
            raise invalid("domainRefs exceeds limit")
        merged = {}
        for item in raw:
            ref = validate_ref(item, None, untrusted=untrusted)
            key = ref_key(ref)
            if key not in merged:
                merged[key] = ref
        if merged:
            result["domainRefs"] = list(merged.values())
    if "causalLinks" in value:
        raw = value["causalLinks"]
        if not isinstance(raw, list) or len(raw) > limits["maxCausalLinks"]:
            raise invalid("causalLinks exceeds limit")
        merged = {}
        for item in raw:
            link = validate_link(item, untrusted=untrusted)
            key = link_key(link)
            if key not in merged:
                merged[key] = link
        if merged:
            result["causalLinks"] = list(merged.values())
    if byte_len(result) > limits["maxSnapshotBytes"]:
        raise invalid("snapshot exceeds byte budget")
    return copy.deepcopy(result)


def _copy_valid(snapshot) -> dict:
    return copy.deepcopy(validate(snapshot))


def start_run(parent, run_id: str, session_id: str | None = None, host: dict | None = None) -> dict:
    run_id = valid_id(run_id)
    host = host or {}
    allowed_host = {"scopeRef", "correlationRef", "sessionRef", "processRef"}
    if set(host) - allowed_host:
        raise invalid("host context contains non-host keys")
    host_refs = {key: validate_ref(val, PROFILE["snapshot"]["refFields"][key]) for key, val in host.items()}
    if parent is None:
        result = {"runId": run_id, "rootRunId": run_id}
        if session_id is not None:
            result["sessionId"] = session_id
    else:
        p = _copy_valid(parent)
        if "runId" not in p:
            raise invalid("parent run has no runId")
        if p["runId"] == run_id:
            raise invalid("spawn runId must differ from parent runId")
        result = {"runId": run_id, "rootRunId": p.get("rootRunId") or p["runId"], "parentRunId": p["runId"]}
        for key in ("scopeRef", "correlationRef", "processRef", "sessionRef"):
            if key in p:
                result[key] = copy.deepcopy(p[key])
        if session_id is None and "sessionId" in p:
            result["sessionId"] = p["sessionId"]
        if session_id is not None:
            result["sessionId"] = session_id
    for key, ref in host_refs.items():
        result[key] = ref
    return validate(result)


def start_action(snapshot, action_id: str) -> dict:
    result = _copy_valid(snapshot)
    result["actionId"] = valid_id(action_id)
    result.pop("attemptId", None)
    return validate(result)


def start_attempt(snapshot, attempt_id: str) -> dict:
    result = _copy_valid(snapshot)
    if not result.get("actionId"):
        raise invalid("attempt requires actionId")
    attempt_id = valid_id(attempt_id)
    if attempt_id == result.get("attemptId"):
        raise invalid("attemptId must be fresh per dispatch")
    result["attemptId"] = attempt_id
    return validate(result)


def authorize_retry(data: dict) -> dict:
    if not isinstance(data, dict):
        raise invalid("retry input must be an object")
    certainty = data.get("effectCertainty")
    if certainty not in EFFECT_CERTAINTIES:
        raise invalid("unknown effectCertainty")
    for key in ("idempotent", "hasIdempotencyKey", "reconciled", "effectConfirmedAbsent"):
        if key in data and type(data[key]) is not bool:
            raise invalid(f"{key} must be boolean")
    idempotent = data.get("idempotent", False)
    has_key = data.get("hasIdempotencyKey", False)
    reconciled = data.get("reconciled", False)
    absent = data.get("effectConfirmedAbsent", False)
    if certainty == "committed":
        return {"allowRetry": False, "reason": "committed-effect"}
    if certainty in ("not-started", "proven-no-effect"):
        return {"allowRetry": True, "reason": "no-effect-evidence"}
    if reconciled and absent:
        return {"allowRetry": True, "reason": "reconciled-absent"}
    if idempotent and has_key:
        return {"allowRetry": True, "reason": "idempotency-key"}
    return {"allowRetry": False, "reason": "unknown-effect-no-idempotency"}


def resume_run(previous, new_run_id: str, checkpoint_ref=None, relation: str = "resume-of", host_scope_ref=None) -> dict:
    p = _copy_valid(previous)
    if not p.get("runId"):
        raise invalid("previous run has no runId")
    new_run_id = valid_id(new_run_id)
    if new_run_id == p["runId"]:
        raise invalid("resume must mint a new runId")
    if relation not in ("resume-of", "retry-of"):
        raise invalid("resume relation must be resume-of or retry-of")
    result = {"runId": new_run_id, "rootRunId": new_run_id}
    links = [{"type": relation, "target": {"source": "praxo-core", "type": "run", "id": p["runId"], "verified": True}}]
    if checkpoint_ref is not None:
        cref = validate_ref(checkpoint_ref, ["checkpoint"])
        result["checkpointRef"] = cref
        links.append({"type": relation, "target": cref})
    result["causalLinks"] = links
    for key in ("sessionId", "correlationRef", "processRef"):
        if key in p:
            result[key] = copy.deepcopy(p[key])
    if host_scope_ref is not None:
        result["scopeRef"] = validate_ref(host_scope_ref, ["scope"])
    return validate(result)


def add_causal_link(snapshot, link, untrusted: bool = False) -> dict:
    result = _copy_valid(snapshot)
    item = validate_link(link, untrusted=untrusted)
    links = result.get("causalLinks", [])
    key = link_key(item)
    if any(link_key(existing) == key for existing in links):
        return validate(result)
    if len(links) >= PROFILE["limits"]["maxCausalLinks"]:
        raise invalid("causalLinks limit reached")
    result["causalLinks"] = links + [item]
    return validate(result)


def add_domain_ref(snapshot, ref, untrusted: bool = False) -> dict:
    result = _copy_valid(snapshot)
    item = validate_ref(ref, None, untrusted=untrusted)
    refs = result.get("domainRefs", [])
    key = ref_key(item)
    for index, existing in enumerate(refs):
        if ref_key(existing) == key:
            refs[index] = {**existing, "verified": existing["verified"] and item["verified"]}
            result["domainRefs"] = refs
            return validate(result)
    if len(refs) >= PROFILE["limits"]["maxDomainRefs"]:
        raise invalid("domainRefs limit reached")
    result["domainRefs"] = refs + [item]
    return validate(result)


def _merge_ref_pair(a: dict, b: dict) -> dict:
    merged = copy.deepcopy(b)
    merged["verified"] = bool(a.get("verified", False) and b.get("verified", False))
    return merged


def resolve_context(explicit, ambient, untrusted_explicit: bool = False) -> dict:
    if explicit is None and ambient is None:
        raise invalid("no context provided")
    a = _copy_valid(ambient) if ambient is not None else None
    e = validate(explicit, untrusted=untrusted_explicit) if explicit is not None else None
    if e is None:
        return copy.deepcopy(a)
    if a is None:
        return copy.deepcopy(e)
    for key in ("runId", "rootRunId", "sessionId", "parentRunId"):
        if a.get(key) and e.get(key) and a[key] != e[key]:
            raise conflict(f"explicit and ambient disagree on {key}")
    ref_fields = ("scopeRef", "correlationRef", "sessionRef", "processRef", "checkpointRef")
    for key in ref_fields:
        if key in a and key in e and ref_key(a[key]) != ref_key(e[key]):
            raise conflict(f"explicit and ambient disagree on {key}")
    merged = copy.deepcopy(a)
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
    domain_keys = {}
    for ref in a.get("domainRefs", []):
        domain_keys[ref_key(ref)] = copy.deepcopy(ref)
    for ref in e.get("domainRefs", []):
        key = ref_key(ref)
        if key in domain_keys:
            domain_keys[key]["verified"] = domain_keys[key]["verified"] or ref["verified"]
        else:
            domain_keys[key] = copy.deepcopy(ref)
    if domain_keys:
        merged["domainRefs"] = list(domain_keys.values())
    links = {}
    for link in a.get("causalLinks", []) + e.get("causalLinks", []):
        links[link_key(link)] = copy.deepcopy(link)
    if links:
        merged["causalLinks"] = list(links.values())
    return validate(merged)


def project(snapshot, include_scope_ref: bool = False, include_domain_refs: bool = False) -> dict:
    snap = _copy_valid(snapshot)
    result = {"specVersion": PROFILE["specVersion"]}
    for key in PROFILE["snapshot"]["stringFields"]:
        if key in snap:
            result[key] = snap[key]
    for key in ("correlationRef", "sessionRef", "processRef", "checkpointRef"):
        if key in snap:
            result[key] = project_ref(snap[key])
    if include_scope_ref and "scopeRef" in snap:
        result["scopeRef"] = project_ref(snap["scopeRef"])
    if include_domain_refs and "domainRefs" in snap:
        result["domainRefs"] = [project_ref(ref) for ref in snap["domainRefs"]]
    if "causalLinks" in snap:
        result["causalLinks"] = [{"type": link["type"], "target": project_ref(link["target"])} for link in snap["causalLinks"]]
    return result
