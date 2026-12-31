from __future__ import annotations

from typing import Any, Mapping

from ._correlation_mapping import _record, _snake_camel, _text, map_ref
from ._correlation_model import (
    REAL_BASIS_ALLOWED_KINDS,
    WORLD_BASIS_STATUSES,
    EFFECT_CERTAINTIES,
    WORLD_STATE_KINDS,
    invalid,
    wrap,
)
from ._correlation_types import validate_ref


def _validate_observed(record: Mapping[str, Any], label: str) -> None:
    source_verified = record.get(
        "sourceVerified", record.get("source_verified")
    )
    source_class = record.get("sourceClass", record.get("source_class"))
    evidence = record.get("evidenceRef", record.get("evidence_ref"))
    if source_verified is not True:
        raise invalid(f"{label}: observed state requires sourceVerified")
    if source_class != "independent-observer":
        raise invalid(
            f"{label}: observed state requires independent-observer"
        )
    if not isinstance(evidence, Mapping) or not evidence:
        raise invalid(f"{label}: observed state requires evidenceRef")
    validate_ref(evidence)


def map_ontovela_assertion(record: Any) -> Any:
    record = _record(record, "ONTOVELA StateAssertion")
    if not isinstance(record.get("id"), str):
        raise invalid("ONTOVELA id required")
    assertion_id = _text(record, "id")
    _text(record, "source")
    kind_key, state_kind = _snake_camel(
        record, "state_kind", "stateKind"
    )
    if not isinstance(state_kind, str):
        raise invalid("ONTOVELA stateKind required")
    state_kind = _text(record, kind_key)
    if state_kind not in WORLD_STATE_KINDS:
        raise invalid("ONTOVELA stateKind not in frozen enum")
    _basis_key, basis_status = _snake_camel(
        record, "basis_status", "basisStatus"
    )
    if basis_status is None:
        basis_status = "ready"
    if basis_status not in WORLD_BASIS_STATUSES:
        raise invalid("ONTOVELA basisStatus not in frozen enum")
    if (
        basis_status == "ready"
        and state_kind not in REAL_BASIS_ALLOWED_KINDS
    ):
        raise invalid(
            "ONTOVELA ready basis requires observed, reported or derived state"
        )
    if state_kind == "observed":
        _validate_observed(record, "ONTOVELA assertion")
    ref = map_ref("ontovela", "assertion", {"id": assertion_id})
    result: dict[str, Any] = {
        "assertionRef": ref,
        "stateKind": state_kind,
        "basisStatus": basis_status,
    }
    _evidence_key, evidence = _snake_camel(
        record, "evidence_ref", "evidenceRef"
    )
    if evidence is not None:
        result["evidenceRef"] = wrap(validate_ref(evidence, untrusted=True))
    for snake, camel, out in (
        ("event_time", "eventTime", "eventTime"),
        ("system_time", "systemTime", "systemTime"),
        ("as_of", "asOf", "asOf"),
        ("as_known", "asKnown", "asKnown"),
    ):
        _found_key, value = _snake_camel(record, snake, camel)
        if value is not None:
            if not isinstance(value, str):
                raise invalid(f"ONTOVELA {out} must be string")
            result[out] = value
    return wrap(result)


def map_ontovela_effect(record: Any) -> Any:
    record = _record(record, "ONTOVELA effect")
    effect_id = record.get("effectId", record.get("effect_id"))
    if not isinstance(effect_id, str):
        raise invalid("ONTOVELA effectId must be string")
    effect_id = _text(
        record, "effectId" if "effectId" in record else "effect_id"
    )
    kind_key, state_kind = _snake_camel(
        record, "state_kind", "stateKind"
    )
    if not isinstance(state_kind, str):
        raise invalid(
            "ONTOVELA effect stateKind is required and must be in frozen enum"
        )
    state_kind = _text(record, kind_key)
    if state_kind not in WORLD_STATE_KINDS:
        raise invalid(
            "ONTOVELA effect stateKind is required and must be in frozen enum"
        )
    if state_kind == "observed":
        _validate_observed(record, "ONTOVELA effect")
    evidence_key, evidence = _snake_camel(
        record, "evidence_ref", "evidenceRef"
    )
    if not isinstance(evidence, Mapping):
        raise invalid("ONTOVELA effect requires evidenceRef")
    effect_ref = map_ref("ontovela", "effect", {"id": effect_id})
    assertion_id = (
        record.get("assertionId")
        or record.get("assertion_id")
        or f"effect:{effect_id}"
    )
    if not isinstance(assertion_id, str):
        raise invalid("ONTOVELA assertionId must be a string")
    assertion_ref = map_ref(
        "ontovela", "assertion", {"id": assertion_id}
    )
    result: dict[str, Any] = {
        "effectRef": effect_ref,
        "assertionRef": assertion_ref,
        "stateKind": state_kind,
        "evidenceRef": wrap(
            validate_ref(record[evidence_key], untrusted=True)
        ),
    }
    for snake, camel, out in (
        ("event_time", "eventTime", "eventTime"),
        ("system_time", "systemTime", "systemTime"),
    ):
        _found_key, value = _snake_camel(record, snake, camel)
        if value is not None:
            if not isinstance(value, str):
                raise invalid(f"ONTOVELA {out} must be string")
            result[out] = value
    return wrap(result)


def map_kelivela_record(record: Any) -> Any:
    record = _record(record, "Kelivela record")
    kind = record.get("kind")
    if kind == "sandbox":
        ref = map_ref("kelivela", "sandbox", {"id": _text(record, "id")})
    elif kind == "operation":
        ref = map_ref(
            "kelivela", "operation", {"id": _text(record, "id")}
        )
    else:
        raise invalid("unknown Kelivela mapping kind")
    result: dict[str, Any] = {"ref": ref}
    if kind != "operation":
        return wrap(result)
    state = record.get("state")
    if state is not None:
        if state not in (
            "queued", "running", "cancel_requested", "outcome_unknown",
            "succeeded", "failed", "canceled",
        ):
            raise invalid("Kelivela operation state not in frozen enum")
        result["state"] = state
    stop_evidence = record.get(
        "stopEvidence", record.get("stop_evidence")
    )
    if stop_evidence is not None:
        if not isinstance(stop_evidence, str) or not stop_evidence:
            raise invalid("Kelivela stopEvidence must be non-empty string")
        result["stopEvidence"] = stop_evidence
    effect = record.get(
        "effectCertainty", record.get("effect_certainty")
    )
    if effect is not None:
        if effect not in EFFECT_CERTAINTIES:
            raise invalid("Kelivela effectCertainty not in frozen enum")
        result["effectCertainty"] = effect
    if state is not None or stop_evidence is not None or effect is not None:
        if "effectCertainty" not in result:
            if state in ("queued",) or (
                state == "canceled" and stop_evidence == "not_started"
            ):
                result["effectCertainty"] = "not-started"
            elif state == "outcome_unknown":
                result["effectCertainty"] = "unknown"
            elif (
                state == "succeeded"
                and record.get("exitCode", record.get("exit_code")) == 0
            ):
                result["effectCertainty"] = "committed"
            else:
                result["effectCertainty"] = "unknown"
        if state == "outcome_unknown":
            if result["effectCertainty"] != "unknown":
                raise invalid(
                    "Kelivela outcome_unknown requires unknown effect certainty"
                )
            result["outcomeUnknown"] = True
            result["retryAuthorized"] = False
        if result.get("effectCertainty") == "unknown":
            result["retryAuthorized"] = False
    return wrap(result)


__all__ = [
    "map_kelivela_record",
    "map_ontovela_assertion",
    "map_ontovela_effect",
]
