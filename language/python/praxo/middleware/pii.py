from __future__ import annotations

import copy
import re
from dataclasses import dataclass, field
from typing import Any

from ..errors import PolicyError
from ..event import Event, Sink
from .base import Middleware, ModelCall, ToolCall, ToolResult

PII_FIELD_KEEP = "keep"
PII_FIELD_DROP = "drop"
PII_FIELD_REJECT = "reject"
_PII_REDACTION_MAX_DEPTH = 32
_PII_REDACTION_MAX_NODES = 4096
_PII_REDACTION_MAX_STRING_BYTES = 1 << 20


@dataclass
class PIIBlockPolicy:
    image_url: str = PII_FIELD_KEEP
    data: str = PII_FIELD_KEEP


@dataclass
class PIIRule:
    name: str
    pattern: re.Pattern[str]
    replacement: str = ""


def new_pii_rule(name: str, pattern: str, replacement: str) -> PIIRule:
    return PIIRule(name=name, pattern=re.compile(pattern), replacement=replacement)


def default_pii_rules() -> list[PIIRule]:
    return [
        new_pii_rule(
            "email",
            r"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}",
            "[REDACTED:email]",
        ),
        new_pii_rule("ssn", r"\b\d{3}-\d{2}-\d{4}\b", "[REDACTED:ssn]"),
        new_pii_rule(
            "credit_card",
            r"\b(?:\d{4}[ -]?){3}\d{4}\b",
            "[REDACTED:credit_card]",
        ),
        new_pii_rule(
            "phone",
            r"\b(?:\+?1[-. ]?)?\(?\d{3}\)?[-. ]?\d{3}[-. ]?\d{4}\b",
            "[REDACTED:phone]",
        ),
    ]


@dataclass
class PIIRedactor:
    rules: list[PIIRule] = field(default_factory=list)

    def redact(self, text: str) -> str:
        for rule in self.rules:
            if rule.pattern is None:
                continue
            replacement = rule.replacement or "[REDACTED]"
            text = rule.pattern.sub(replacement, text)
        return text


def redact_value(redactor: PIIRedactor, value: Any) -> Any:
    if isinstance(value, str):
        return redactor.redact(value)
    if isinstance(value, (bytes, bytearray)):
        return redactor.redact(bytes(value).decode("utf-8", errors="replace"))
    if isinstance(value, dict):
        return {key: redact_value(redactor, item) for key, item in value.items()}
    if isinstance(value, list):
        return [redact_value(redactor, item) for item in value]
    return value


def _apply_block_field(
    value: str | None,
    field: str,
    policy: str,
) -> str | None:
    if policy not in (PII_FIELD_KEEP, PII_FIELD_DROP, PII_FIELD_REJECT):
        raise PolicyError(f"pii: invalid {field} block policy {policy!r}")
    if value is None or value == "":
        return value
    if policy == PII_FIELD_KEEP:
        return value
    if policy == PII_FIELD_DROP:
        return None
    raise PolicyError(f"pii: {field} content block rejected")


def pii_middleware(
    redactor: PIIRedactor,
    block_policy: PIIBlockPolicy | None = None,
) -> Middleware:
    policy = block_policy or PIIBlockPolicy()
    _apply_block_field(None, "image_url", policy.image_url)
    _apply_block_field(None, "data", policy.data)

    async def before_model(call: ModelCall) -> None:
        if call.request is None:
            return
        messages = copy.deepcopy(call.request.messages)
        for message in messages:
            message.content = redactor.redact(message.content)
            for block in message.content_blocks:
                block.text = redactor.redact(block.text or "")
                block.image_url = _apply_block_field(
                    block.image_url, "image_url", policy.image_url
                )
                block.data = _apply_block_field(
                    block.data, "data", policy.data
                )
            for tool_call in message.tool_calls:
                tool_call.arguments = redact_value(
                    redactor, tool_call.arguments
                )
        call.request.messages = messages

    async def after_tool(_: ToolCall, result: ToolResult) -> None:
        result.value = redact_value(redactor, result.value)

    return Middleware(
        name="pii",
        before_model=before_model,
        after_tool=after_tool,
    )


def _redact_event_value(
    redactor: PIIRedactor,
    value: Any,
    depth: int,
    state: list[int],
) -> Any:
    if depth > _PII_REDACTION_MAX_DEPTH:
        raise PolicyError("pii: event data exceeds redaction max depth")
    if depth > 0:
        state[0] += 1
        if state[0] > _PII_REDACTION_MAX_NODES:
            raise PolicyError("pii: event data exceeds redaction max nodes")
    if isinstance(value, str):
        if len(value.encode("utf-8")) > _PII_REDACTION_MAX_STRING_BYTES:
            raise PolicyError("pii: event data exceeds redaction max string size")
        return redactor.redact(value)
    if isinstance(value, (bytes, bytearray)):
        if len(value) > _PII_REDACTION_MAX_STRING_BYTES:
            raise PolicyError("pii: event data exceeds redaction max string size")
        return redactor.redact(bytes(value).decode("utf-8", errors="replace"))
    if isinstance(value, dict):
        return {
            key: _redact_event_value(redactor, item, depth + 1, state)
            for key, item in value.items()
        }
    if isinstance(value, list):
        return [
            _redact_event_value(redactor, item, depth + 1, state)
            for item in value
        ]
    return value


class PIIRedactedSink:
    def __init__(self, sink: Sink, redactor: PIIRedactor) -> None:
        self.sink = sink
        self.redactor = redactor

    async def emit(self, event: Event) -> None:
        if self.sink is None:
            return
        data = event.data
        if data is not None:
            data = _redact_event_value(
                self.redactor, data, 0, [1]
            )
        copy_event = Event(
            type=event.type,
            session_id=event.session_id,
            run_id=event.run_id,
            data=data,
            at=event.at,
        )
        await self.sink.emit(copy_event)
