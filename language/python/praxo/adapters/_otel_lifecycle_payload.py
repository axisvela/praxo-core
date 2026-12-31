from __future__ import annotations

import re
import secrets
from datetime import datetime, timezone
from typing import Any, Iterable

from ..lifecycle import LIFECYCLE_V1, LifecycleEvent, TraceContext

_TRACE_ID = re.compile(r"^[0-9a-f]{32}$")
_SPAN_ID = re.compile(r"^[0-9a-f]{16}$")
_ALLOWED_METRIC_LABELS = {"outcome", "code", "category", "operation", "kind"}


def _utc(at: datetime) -> datetime:
    if at.tzinfo is None:
        at = at.replace(tzinfo=timezone.utc)
    return at.astimezone(timezone.utc)


def _unix_nanos(at: datetime) -> int:
    at = _utc(at)
    return int(at.timestamp()) * 1_000_000_000 + at.microsecond * 1_000


def _new_trace_id() -> str:
    while True:
        value = secrets.token_hex(16)
        if value.strip("0"):
            return value


def _new_span_id() -> str:
    while True:
        value = secrets.token_hex(8)
        if value.strip("0"):
            return value


def _valid_span_context(trace_id: str, span_id: str) -> bool:
    return (
        bool(_TRACE_ID.fullmatch(trace_id))
        and bool(_SPAN_ID.fullmatch(span_id))
        and bool(trace_id.strip("0"))
        and bool(span_id.strip("0"))
    )


def _lifecycle_attributes(
    event: LifecycleEvent, include_correlation: bool
) -> list[dict[str, Any]]:
    attributes = [
        _attribute("praxo.lifecycle.kind", event.kind),
        _attribute("praxo.lifecycle.mode", LIFECYCLE_V1),
    ]
    if include_correlation:
        for key, value in (
            ("praxo.session.id", event.session_id),
            ("praxo.run.id", event.run_id),
            ("praxo.root_run.id", event.root_run_id),
            ("praxo.parent_run.id", event.parent_run_id),
            ("praxo.action.id", event.action_id),
            ("praxo.attempt.id", event.attempt_id),
        ):
            if value:
                attributes.append(_attribute(key, value))
    return attributes


def _status(event: LifecycleEvent) -> dict[str, Any]:
    if event.outcome == "completed":
        return {"code": 1}
    if event.outcome in ("failed", "timeout"):
        code = event.error.code if event.error and event.error.code else (
            "AGENT_DEADLINE_EXCEEDED"
            if event.outcome == "timeout"
            else "EXECUTION_FAILED"
        )
        return {"code": 2, "message": code}
    if event.outcome == "cancelled":
        return {"code": 2, "message": "AGENT_CANCELLED"}
    return {"code": 0}


def _normalize_links(links: Iterable[Any]) -> list[dict[str, str]]:
    out: list[dict[str, str]] = []
    for link in links:
        trace_id = ""
        span_id = ""
        trace_state = ""
        if isinstance(link, TraceContext):
            trace_id, span_id, trace_state = (
                link.trace_id,
                link.span_id,
                link.tracestate,
            )
        elif isinstance(link, dict):
            trace_id = str(link.get("trace_id", link.get("traceId", "")))
            span_id = str(link.get("span_id", link.get("spanId", "")))
            trace_state = str(
                link.get("tracestate", link.get("traceState", ""))
            )
        else:
            trace_id = str(getattr(link, "trace_id", getattr(link, "traceId", "")))
            span_id = str(getattr(link, "span_id", getattr(link, "spanId", "")))
            trace_state = str(
                getattr(link, "tracestate", getattr(link, "traceState", ""))
            )
        if not _valid_span_context(trace_id, span_id):
            continue
        item = {"traceId": trace_id, "spanId": span_id}
        if trace_state:
            item["traceState"] = trace_state
        out.append(item)
    return out


def _bounded_labels(labels: dict[str, str]) -> dict[str, str]:
    for key, value in labels.items():
        if key not in _ALLOWED_METRIC_LABELS:
            raise ValueError(f"otel: unbounded lifecycle metric label: {key}")
        if not isinstance(value, str) or not value:
            raise ValueError(f"otel: invalid lifecycle metric label: {key}")
    return dict(labels)


def _attribute(key: str, value: str) -> dict[str, Any]:
    return {"key": key, "value": {"stringValue": value}}


def _label_attributes(labels: dict[str, str]) -> list[dict[str, Any]]:
    return [_attribute(key, value) for key, value in sorted(labels.items())]


def traces_payload(
    service_name: str, spans: list[dict[str, Any]]
) -> dict[str, Any]:
    return {
        "resourceSpans": [
            {
                "resource": {
                    "attributes": [_attribute("service.name", service_name)]
                },
                "scopeSpans": [
                    {
                        "scope": {"name": "praxo-core"},
                        "spans": [dict(span) for span in spans],
                    }
                ],
            }
        ]
    }


def metrics_payload(
    service_name: str, points: list[dict[str, Any]]
) -> dict[str, Any]:
    metrics: list[dict[str, Any]] = []
    by_name: dict[str, list[dict[str, Any]]] = {}
    for point in points:
        by_name.setdefault(str(point["name"]), []).append(point)
    for name, items in by_name.items():
        first = items[0]
        if first["kind"] == "histogram":
            data_points = [
                {
                    "attributes": _label_attributes(item["labels"]),
                    "startTimeUnixNano": str(item["timeUnixNano"]),
                    "timeUnixNano": str(item["timeUnixNano"]),
                    "count": "1",
                    "sum": float(item["value"]),
                    "min": float(item["value"]),
                    "max": float(item["value"]),
                    "bucketCounts": ["1"],
                    "explicitBounds": [],
                }
                for item in items
            ]
            metrics.append(
                {
                    "name": name,
                    "description": "Lifecycle run duration",
                    "unit": first["unit"],
                    "histogram": {
                        "dataPoints": data_points,
                        "aggregationTemporality": 2,
                    },
                }
            )
        else:
            data_points = [
                {
                    "attributes": _label_attributes(item["labels"]),
                    "startTimeUnixNano": str(item["timeUnixNano"]),
                    "timeUnixNano": str(item["timeUnixNano"]),
                    "asInt": str(item["value"]),
                }
                for item in items
            ]
            metrics.append(
                {
                    "name": name,
                    "description": "Lifecycle execution count",
                    "unit": first["unit"],
                    "sum": {
                        "dataPoints": data_points,
                        "aggregationTemporality": 2,
                        "isMonotonic": True,
                    },
                }
            )
    return {
        "resourceMetrics": [
            {
                "resource": {
                    "attributes": [_attribute("service.name", service_name)]
                },
                "scopeMetrics": [
                    {"scope": {"name": "praxo-core"}, "metrics": metrics}
                ],
            }
        ]
    }
