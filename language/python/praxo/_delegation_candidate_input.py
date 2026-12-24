"""Strict internal JSON envelopes for the 0.4.0 delegation candidate."""

from __future__ import annotations

import json
from dataclasses import dataclass
from typing import Any

MAX_PORTABLE_INT = 2147483647
MAX_INPUT_BYTES = 1 << 20
_RESET_FIELDS = frozenset({
    "depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "parent", "policy", "registry",
})


class DelegationCandidateError(Exception):
    reason = "delegation-denied"

    def __init__(self, message="delegation denied"):
        super().__init__(message)


class DelegationInputError(DelegationCandidateError):
    reason = "input-denied"


class DelegationScopeError(DelegationCandidateError):
    reason = "scope-denied"


class DelegationBudgetError(DelegationCandidateError):
    reason = "budget-denied"


class DelegationDepthError(DelegationCandidateError):
    reason = "depth-denied"


class DelegationPolicyDeniedError(DelegationCandidateError):
    reason = "policy-denied"


class DelegationResetError(DelegationCandidateError):
    reason = "reset-denied"


class DelegationParentError(DelegationCandidateError):
    reason = "parent-denied"


class DelegationReservationError(DelegationCandidateError):
    reason = "reservation-denied"


class DelegationCancelledError(DelegationCandidateError):
    reason = "cancelled"


class DelegationQueueFullError(DelegationCandidateError):
    reason = "queue-full"


@dataclass(frozen=True)
class CandidateLimits:
    child_runs: int
    model_calls: int
    tool_calls: int
    max_depth: int

    def __post_init__(self):
        for value in (self.child_runs, self.model_calls, self.tool_calls, self.max_depth):
            if type(value) is not int or value < 0 or value > MAX_PORTABLE_INT:
                raise DelegationInputError("limits require explicit portable integers")


def _strict_object(text: str | bytes) -> dict[str, Any]:
    raw = text.encode("utf-8") if isinstance(text, str) else text
    if len(raw) > MAX_INPUT_BYTES:
        raise DelegationInputError("delegation input too large")
    try:
        source = raw.decode("utf-8")
    except UnicodeDecodeError:
        raise DelegationInputError("delegation input is not UTF-8") from None

    def pairs(items):
        out = {}
        for key, value in items:
            if key in out:
                raise DelegationInputError("duplicate key")
            out[key] = value
        return out

    def constant(_value):
        raise DelegationInputError("non-finite number")

    try:
        value = json.loads(source, object_pairs_hook=pairs, parse_constant=constant)
    except DelegationCandidateError:
        raise
    except (ValueError, RecursionError):
        raise DelegationInputError("invalid JSON") from None
    if not isinstance(value, dict) or any(item is None for item in value.values()):
        raise DelegationInputError("expected JSON object without null values")
    return value


def parse_limits(data: str | bytes | dict) -> CandidateLimits:
    fields = _strict_object(data) if isinstance(data, (str, bytes)) else data
    expected = {"childRuns", "modelCalls", "toolCalls", "maxDepth"}
    if not isinstance(fields, dict) or set(fields) != expected:
        raise DelegationInputError("limits require exactly four fields")
    return CandidateLimits(fields["childRuns"], fields["modelCalls"], fields["toolCalls"], fields["maxDepth"])


def parse_launch(data: str | bytes) -> tuple[str, list[str]]:
    fields = _strict_object(data)
    if _RESET_FIELDS & fields.keys():
        raise DelegationResetError("attempted delegation control reset")
    if set(fields) != {"prompt", "tools"}:
        raise DelegationInputError("launch requires prompt and tools")
    prompt, scope = fields["prompt"], fields["tools"]
    if not isinstance(prompt, str) or not isinstance(scope, list) or not all(isinstance(item, str) for item in scope):
        raise DelegationInputError("launch prompt must be string and tools string array")
    return prompt, list(scope)
