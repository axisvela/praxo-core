from __future__ import annotations

import asyncio
import inspect
import json
from dataclasses import dataclass, replace
from datetime import datetime
from typing import Any, Callable, Iterable

from urllib.error import HTTPError, URLError
from urllib.request import Request as HTTPRequest

from ..errors import PraxoError
from ..event import Event
from ..lifecycle import (
    LIFECYCLE_MODEL_ACTION,
    LIFECYCLE_MODEL_ATTEMPT,
    LIFECYCLE_OBSERVATION_SPAN_NAMES,
    LIFECYCLE_POLICY,
    LIFECYCLE_RUN,
    LIFECYCLE_TOOL_ACTION,
    LIFECYCLE_TOOL_ATTEMPT,
    LIFECYCLE_V1,
    LifecycleEvent,
    current_trace_context,
)
from ._http import origin_bound_opener
from ._otel_lifecycle_payload import (
    _attribute,
    _bounded_labels,
    _lifecycle_attributes,
    _new_span_id,
    _new_trace_id,
    _normalize_links,
    _status,
    _unix_nanos,
    _utc,
    _valid_span_context,
    metrics_payload,
    traces_payload,
)

Transport = Callable[[str, dict[str, str], bytes], tuple[int, bytes]]


@dataclass
class LifecycleOptions:
    mode: str = LIFECYCLE_V1
    include_correlation_ids: bool = False
    links: Callable[[LifecycleEvent], Iterable[Any]] | None = None
    endpoint: str = "http://127.0.0.1:4318/v1/traces"
    metrics_endpoint: str = "http://127.0.0.1:4318/v1/metrics"
    service_name: str = "praxo-core"
    transport: Transport | None = None
    timeout: float = 30.0
    deduplicate_legacy_events: bool = True


class _ActiveSpan:
    def __init__(
        self, span: dict[str, Any], started_at: datetime, event: LifecycleEvent
    ) -> None:
        self.span = span
        self.started_at = started_at
        self.event = event


class Lifecycle:
    def __init__(
        self,
        options: LifecycleOptions | None = None,
        **kwargs: Any,
    ) -> None:
        if options is None:
            options = LifecycleOptions(**kwargs)
        elif kwargs:
            if "dedupe_legacy_events" in kwargs:
                kwargs["deduplicate_legacy_events"] = kwargs.pop(
                    "dedupe_legacy_events"
                )
            options = replace(options, **kwargs)
        if options.mode != LIFECYCLE_V1:
            raise PraxoError("otel: lifecycle mode must be lifecycle-v1")
        if not options.service_name:
            options = replace(options, service_name="praxo-core")
        self.options = options
        self._active: dict[tuple[str, str, str, str], _ActiveSpan] = {}
        self._spans: list[dict[str, Any]] = []
        self._pending_spans: list[dict[str, Any]] = []
        self._metrics: list[dict[str, Any]] = []
        self._pending_metrics: list[dict[str, Any]] = []
        self._legacy_sink: Any | None = None
        self._seen_legacy: set[str] = set()

    @property
    def spans(self) -> list[dict[str, Any]]:
        return list(self._spans)

    @property
    def metrics(self) -> list[dict[str, Any]]:
        return list(self._metrics)

    @property
    def active_count(self) -> int:
        return len(self._active)

    def completed_spans(self) -> list[dict[str, Any]]:
        return list(self._spans)

    def metric_points(self) -> list[dict[str, Any]]:
        return list(self._metrics)

    def observe_lifecycle(self, event: LifecycleEvent) -> None:
        if event.phase == "start":
            self._start(event)
        elif event.phase == "end":
            self._end(event)

    async def emit(self, event: Event) -> None:
        key = "|".join(
            (
                event.session_id,
                event.run_id or "",
                event.type,
                event.at.isoformat(),
                json.dumps(event.data, sort_keys=True, default=str),
            )
        )
        if key in self._seen_legacy:
            return
        self._seen_legacy.add(key)
        if self.options.deduplicate_legacy_events and event.type in (
            "run.started",
            "run.completed",
            "run.failed",
            "tool.call",
        ):
            return
        if self._legacy_sink is None:
            from .otel import OtelSink

            self._legacy_sink = OtelSink(
                self.options.endpoint,
                service_name=self.options.service_name,
                transport=self.options.transport,
                timeout=self.options.timeout,
                include_correlation_ids=self.options.include_correlation_ids,
            )
        await self._legacy_sink.emit(event)

    def _key(self, event: LifecycleEvent) -> tuple[str, str, str, str]:
        action_id = event.action_id
        attempt_id = event.attempt_id
        if event.kind == LIFECYCLE_RUN:
            action_id = ""
            attempt_id = ""
        if event.kind in (LIFECYCLE_MODEL_ACTION, LIFECYCLE_TOOL_ACTION):
            attempt_id = ""
        return (event.kind, event.run_id, action_id, attempt_id)

    def _parent(self, key: tuple[str, str, str, str], event: LifecycleEvent) -> dict[str, Any] | None:
        kind, run_id, action_id, _ = key
        candidates: list[tuple[str, str, str, str]] = []
        if event.kind == LIFECYCLE_MODEL_ATTEMPT:
            candidates = [(LIFECYCLE_MODEL_ACTION, run_id, action_id, "")]
        elif event.kind == LIFECYCLE_TOOL_ATTEMPT:
            candidates = [(LIFECYCLE_TOOL_ACTION, run_id, action_id, "")]
        elif event.kind == LIFECYCLE_POLICY:
            candidates = [
                (LIFECYCLE_MODEL_ACTION, run_id, action_id, ""),
                (LIFECYCLE_TOOL_ACTION, run_id, action_id, ""),
                (LIFECYCLE_RUN, run_id, "", ""),
            ]
        elif event.kind in (LIFECYCLE_MODEL_ACTION, LIFECYCLE_TOOL_ACTION):
            candidates = [(LIFECYCLE_RUN, run_id, "", "")]
        for candidate in candidates:
            active = self._active.get(candidate)
            if active is not None and _valid_span_context(
                str(active.span.get("traceId", "")),
                str(active.span.get("spanId", "")),
            ):
                return active.span
        return None

    def _start(self, event: LifecycleEvent) -> None:
        at = _utc(event.at)
        key = self._key(event)
        parent = self._parent(key, event)
        trace_id = ""
        parent_span_id = ""
        trace_state = ""
        if parent is not None:
            trace_id = str(parent.get("traceId", ""))
            parent_span_id = str(parent.get("spanId", ""))
            trace_state = str(parent.get("traceState", ""))
        elif event.kind == LIFECYCLE_RUN:
            incoming = current_trace_context()
            if incoming is not None and _valid_span_context(
                incoming.trace_id, incoming.span_id
            ):
                trace_id = incoming.trace_id
                parent_span_id = incoming.span_id
                trace_state = incoming.tracestate
        if not trace_id:
            trace_id = _new_trace_id()
        span_id = _new_span_id()
        start_nanos = str(_unix_nanos(at))
        attributes = _lifecycle_attributes(
            event, self.options.include_correlation_ids
        )
        span: dict[str, Any] = {
            "traceId": trace_id,
            "spanId": span_id,
            "name": LIFECYCLE_OBSERVATION_SPAN_NAMES.get(
                event.kind, "execution.unknown"
            ),
            "kind": 1,
            "startTimeUnixNano": start_nanos,
            "endTimeUnixNano": start_nanos,
            "attributes": attributes,
        }
        if parent_span_id:
            span["parentSpanId"] = parent_span_id
        if trace_state:
            span["traceState"] = trace_state
        if self.options.links is not None:
            links = _normalize_links(_call_links(self.options.links, event))
            if links:
                span["links"] = links
        self._active[key] = _ActiveSpan(span, at, event)

    def _end(self, event: LifecycleEvent) -> None:
        at = _utc(event.at)
        key = self._key(event)
        active = self._active.pop(key, None)
        if active is None:
            return
        span = active.span
        start_nanos = int(str(span["startTimeUnixNano"]))
        end_nanos = max(start_nanos, _unix_nanos(at))
        span["endTimeUnixNano"] = str(end_nanos)
        attributes = list(span.get("attributes", []))
        attributes.append(_attribute("praxo.outcome", event.outcome))
        if event.error is not None:
            attributes.extend(
                (
                    _attribute("praxo.error.code", event.error.code),
                    _attribute("praxo.error.category", event.error.category),
                    _attribute("praxo.error.operation", event.error.operation),
                )
            )
        span["attributes"] = attributes
        span["status"] = _status(event)
        self._spans.append(span)
        self._pending_spans.append(span)
        self._record_metrics(active, event, end_nanos)

    def _record_metrics(
        self, active: _ActiveSpan, event: LifecycleEvent, end_nanos: int
    ) -> None:
        if event.kind == LIFECYCLE_RUN:
            elapsed = max(
                0.0, (_utc(event.at) - active.started_at).total_seconds()
            )
            labels = {"outcome": event.outcome}
            if event.error is not None:
                labels.update(
                    {
                        "code": event.error.code,
                        "category": event.error.category,
                        "operation": event.error.operation,
                    }
                )
            self._add_metric(
                "praxo.execution.runs", "sum", _bounded_labels(labels), 1, "{run}", end_nanos
            )
            self._add_metric(
                "praxo.execution.run.duration",
                "histogram",
                _bounded_labels(labels),
                elapsed,
                "s",
                end_nanos,
            )
            return
        if event.kind in (LIFECYCLE_MODEL_ATTEMPT, LIFECYCLE_TOOL_ATTEMPT):
            labels = _bounded_labels(
                {"kind": event.kind, "outcome": event.outcome}
            )
            self._add_metric(
                "praxo.execution.attempts",
                "sum",
                labels,
                1,
                "{attempt}",
                end_nanos,
            )

    def _add_metric(
        self,
        name: str,
        kind: str,
        labels: dict[str, str],
        value: int | float,
        unit: str,
        time_nanos: int,
    ) -> None:
        point = {
            "name": name,
            "kind": kind,
            "labels": labels,
            "value": value,
            "unit": unit,
            "timeUnixNano": time_nanos,
        }
        self._metrics.append(point)
        self._pending_metrics.append(point)

    async def flush(self) -> None:
        if self._pending_spans:
            spans = list(self._pending_spans)
            await self._post_json(
                self.options.endpoint, self._traces_payload(spans)
            )
            self._pending_spans.clear()
        if self._pending_metrics:
            metrics = list(self._pending_metrics)
            await self._post_json(
                self.options.metrics_endpoint,
                self._metrics_payload(metrics),
            )
            self._pending_metrics.clear()

    async def export(self) -> None:
        await self.flush()

    def traces_payload(self) -> dict[str, Any]:
        return self._traces_payload(list(self._pending_spans or self._spans))

    def metrics_payload(self) -> dict[str, Any]:
        return self._metrics_payload(list(self._pending_metrics or self._metrics))

    def _traces_payload(self, spans: list[dict[str, Any]]) -> dict[str, Any]:
        return traces_payload(self.options.service_name, spans)

    def _metrics_payload(self, points: list[dict[str, Any]]) -> dict[str, Any]:
        return metrics_payload(self.options.service_name, points)

    async def _post_json(self, endpoint: str, payload: dict[str, Any]) -> None:
        body = json.dumps(payload, separators=(",", ":")).encode("utf-8")
        status, response_body = await asyncio.to_thread(
            self._post, endpoint, body
        )
        if status < 200 or status >= 300:
            text = response_body[:512].decode("utf-8", errors="replace").strip()
            raise PraxoError(f"otel: HTTP {status}: {text}")

    def _post(self, endpoint: str, body: bytes) -> tuple[int, bytes]:
        headers = {"content-type": "application/json"}
        if self.options.transport is not None:
            return self.options.transport(endpoint, headers, body)
        request = HTTPRequest(endpoint, data=body, headers=headers, method="POST")
        try:
            with origin_bound_opener(endpoint).open(
                request, timeout=self.options.timeout
            ) as response:
                return response.status, response.read(512)
        except HTTPError as exc:
            return exc.code, exc.read(512)
        except URLError as exc:
            if isinstance(exc.reason, TimeoutError):
                raise PraxoError("otel: request timed out") from exc
            raise PraxoError(f"otel: {exc.reason}") from exc
        except TimeoutError as exc:
            raise PraxoError("otel: request timed out") from exc


OtelLifecycle = Lifecycle


def _call_links(callback: Any, event: LifecycleEvent) -> Iterable[Any]:
    try:
        signature = inspect.signature(callback)
        positional = [
            parameter
            for parameter in signature.parameters.values()
            if parameter.kind
            in (
                inspect.Parameter.POSITIONAL_ONLY,
                inspect.Parameter.POSITIONAL_OR_KEYWORD,
            )
        ]
    except (TypeError, ValueError):
        positional = []
    if len(positional) >= 2:
        return callback(current_trace_context(), event)
    return callback(event)


def new_lifecycle(
    options: LifecycleOptions | None = None, **kwargs: Any
) -> Lifecycle:
    return Lifecycle(options, **kwargs)


__all__ = [
    "Lifecycle",
    "LifecycleOptions",
    "OtelLifecycle",
    "new_lifecycle",
]
