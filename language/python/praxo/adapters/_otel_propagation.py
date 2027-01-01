from __future__ import annotations

import re
from contextlib import contextmanager
from typing import Any, Iterator, Mapping

from ..errors import PraxoError
from ..lifecycle import TraceContext, current_trace_context, use_trace_context

_TRACE_PARENT = re.compile(r"^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$")
_TRACE_STATE_KEY = re.compile(
    r"^(?:[a-z][a-z0-9_*/:-]{0,255}|[a-z0-9][a-z0-9_-]*@[a-z][a-z0-9_*-]{0,255})$"
)
_TRACE_STATE_VALUE = re.compile(r"^[\x20-\x2b\x2d-\x3c\x3e-\x7e]+$")
_FLAGS = re.compile(r"^[0-9a-f]{2}$")
_MAX_TRACE_STATE_BYTES = 512
_MAX_TRACE_STATE_MEMBERS = 32


class InvalidTraceParentError(PraxoError, ValueError):
    code = "AGENT_CORRELATION_INVALID"


def _has_control(value: str) -> bool:
    return any(ord(char) < 32 or ord(char) == 127 for char in value)


def _zero_hex(value: str) -> bool:
    return all(char == "0" for char in value)


def parse_trace_parent(value: str) -> TraceContext:
    if not isinstance(value, str) or len(value) > 55:
        raise InvalidTraceParentError("otel: invalid traceparent")
    match = _TRACE_PARENT.fullmatch(value)
    if match is None:
        raise InvalidTraceParentError("otel: invalid traceparent")
    trace_id, span_id, flags = match.group(1), match.group(2), match.group(3)
    if _zero_hex(trace_id) or _zero_hex(span_id):
        raise InvalidTraceParentError("otel: invalid traceparent")
    return TraceContext(trace_id=trace_id, span_id=span_id, flags=flags)


def format_trace_parent(trace_id: str, span_id: str, flags: str = "01") -> str:
    if len(trace_id) != 32 or not re.fullmatch(r"[0-9a-f]{32}", trace_id):
        raise InvalidTraceParentError("otel: invalid traceparent")
    if len(span_id) != 16 or not re.fullmatch(r"[0-9a-f]{16}", span_id):
        raise InvalidTraceParentError("otel: invalid traceparent")
    if _zero_hex(trace_id) or _zero_hex(span_id):
        raise InvalidTraceParentError("otel: invalid traceparent")
    if not flags:
        flags = "01"
    if not _FLAGS.fullmatch(flags):
        raise InvalidTraceParentError("otel: invalid traceparent")
    return f"00-{trace_id}-{span_id}-{flags}"


def parse_trace_state(value: str) -> str:
    if not isinstance(value, str) or value == "" or value.strip() == "":
        raise InvalidTraceParentError("otel: invalid traceparent")
    if _has_control(value) or len(value.encode("utf-8")) > _MAX_TRACE_STATE_BYTES:
        raise InvalidTraceParentError("otel: invalid traceparent")
    parts = value.split(",")
    if len(parts) > _MAX_TRACE_STATE_MEMBERS:
        raise InvalidTraceParentError("otel: invalid traceparent")
    seen: set[str] = set()
    normalized: list[str] = []
    for part in parts:
        text = part.strip()
        if "=" not in text:
            raise InvalidTraceParentError("otel: invalid traceparent")
        key, member_value = text.split("=", 1)
        if not _TRACE_STATE_KEY.fullmatch(key) or key in seen:
            raise InvalidTraceParentError("otel: invalid traceparent")
        if (
            not member_value
            or not _TRACE_STATE_VALUE.fullmatch(member_value)
            or member_value.startswith(" ")
            or member_value.endswith(" ")
        ):
            raise InvalidTraceParentError("otel: invalid traceparent")
        seen.add(key)
        normalized.append(f"{key}={member_value}")
    return ",".join(normalized)


class W3CPropagator:
    def inject(self, context: TraceContext | None = None) -> dict[str, str]:
        active = context if context is not None else current_trace_context()
        if active is None:
            return {}
        headers = {
            "traceparent": format_trace_parent(
                active.trace_id, active.span_id, active.flags
            )
        }
        if active.tracestate:
            headers["tracestate"] = parse_trace_state(active.tracestate)
        return headers

    def extract(
        self,
        headers: Mapping[str, Any],
        context: TraceContext | None = None,
    ) -> TraceContext | None:
        lowered: dict[str, str] = {}
        for key, value in headers.items():
            if not isinstance(key, str) or not isinstance(value, str):
                raise InvalidTraceParentError("otel: invalid traceparent")
            if _has_control(value):
                raise InvalidTraceParentError("otel: invalid traceparent")
            lowered[key.lower()] = value
        if "traceparent" not in lowered:
            return context
        parsed = parse_trace_parent(lowered["traceparent"])
        trace_state = ""
        if "tracestate" in lowered:
            trace_state = parse_trace_state(lowered["tracestate"])
        return TraceContext(
            trace_id=parsed.trace_id,
            span_id=parsed.span_id,
            flags=parsed.flags,
            tracestate=trace_state,
        )

    @contextmanager
    def use(self, headers: Mapping[str, Any]) -> Iterator[TraceContext | None]:
        with use_trace_context(self.extract(headers)) as context:
            yield context


def new_w3c_propagator() -> W3CPropagator:
    return W3CPropagator()


Propagator = W3CPropagator


__all__ = [
    "InvalidTraceParentError",
    "Propagator",
    "W3CPropagator",
    "format_trace_parent",
    "new_w3c_propagator",
    "parse_trace_parent",
    "parse_trace_state",
]
