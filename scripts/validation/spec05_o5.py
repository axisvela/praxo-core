from __future__ import annotations

from collections import Counter


def _text(event: dict, *names: str) -> str:
    for name in names:
        value = event.get(name)
        if isinstance(value, str) and value.strip() and value == value.strip():
            return value
    raise ValueError(f"missing {names[0]}")


def project_timeline(events: list[dict], assertions: list[dict] | None = None) -> dict:
    if not isinstance(events, list):
        raise ValueError("events must be a list")
    assertions = assertions or []
    if not isinstance(assertions, list):
        raise ValueError("assertions must be a list")
    grouped: dict[tuple[str, str], dict] = {}
    delivery_attempts = 0
    for raw in events:
        if not isinstance(raw, dict):
            raise ValueError("event must be an object")
        source = _text(raw, "source", "source_system")
        event_id = _text(raw, "eventId", "event_id", "id")
        key = (source, event_id)
        delivery_attempts += 1
        current = grouped.get(key)
        if current is None:
            current = {
                "eventRef": {"source": source, "id": event_id, "verified": False},
                "occurredAt": raw.get("occurred_at", raw.get("occurredAt")),
                "systemTime": raw.get("system_time", raw.get("systemTime")),
                "stateKind": raw.get("state_kind", raw.get("stateKind")),
                "effectCertainty": raw.get("effect_certainty", raw.get("effectCertainty")),
                "type": raw.get("type"),
                "deliveryAttempts": 0,
                "duplicateDeliveries": 0,
            }
            grouped[key] = current
        else:
            current["duplicateDeliveries"] += 1
            if current["occurredAt"] is None and raw.get("occurred_at") is not None:
                current["occurredAt"] = raw.get("occurred_at")
        current["deliveryAttempts"] += 1
    entries = list(grouped.values())
    attached: dict[str, list[dict]] = {}
    for assertion in assertions:
        if not isinstance(assertion, dict):
            raise ValueError("assertion must be an object")
        source = _text(assertion, "source")
        assertion_id = _text(assertion, "id", "assertion_id")
        event_ref = assertion.get("eventRef", assertion.get("event_ref"))
        if isinstance(event_ref, dict):
            target_source = event_ref.get("source")
            target_id = event_ref.get("id")
        else:
            target_source, target_id = source, assertion_id
        attached.setdefault(f"{target_source}\u0000{target_id}", []).append({
            "assertionRef": {"source": source, "id": assertion_id, "verified": False},
            "stateKind": assertion.get("state_kind", assertion.get("stateKind")),
            "evidenceRef": assertion.get("evidenceRef", assertion.get("evidence_ref")),
        })
    for entry in entries:
        ref = entry["eventRef"]
        entry["evidence"] = attached.get(f"{ref['source']}\u0000{ref['id']}", [])
    entries.sort(key=lambda item: (
        item["occurredAt"] is None,
        item["occurredAt"] or "",
        item["eventRef"]["source"],
        item["eventRef"]["id"],
    ))
    return {
        "entries": entries,
        "deliveryAttempts": delivery_attempts,
        "unknownTimes": sum(1 for item in entries if item["occurredAt"] is None),
    }


def project_analytics(events: list[dict], assertions: list[dict] | None = None) -> dict:
    timeline = project_timeline(events, assertions)
    entries = timeline["entries"]
    attempts = timeline["deliveryAttempts"]
    return {
        "uniqueEvents": len(entries),
        "deliveryAttempts": attempts,
        "duplicateDeliveries": attempts - len(entries),
        "unknownTimes": timeline["unknownTimes"],
        "unknownEffectCertainty": sum(
            1 for item in entries
            if item["effectCertainty"] in (None, "unknown")
        ),
        "bySource": dict(sorted(Counter(item["eventRef"]["source"] for item in entries).items())),
        "byStateKind": dict(sorted(
            Counter(item["stateKind"] or "unknown" for item in entries).items()
        )),
        "byEffectCertainty": dict(sorted(
            Counter(item["effectCertainty"] or "unknown" for item in entries).items()
        )),
        "evidenceCounts": dict(sorted(
            Counter(
                evidence.get("stateKind") or "unknown"
                for item in entries for evidence in item["evidence"]
            ).items()
        )),
    }
