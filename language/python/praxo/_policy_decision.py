from __future__ import annotations

from .errors import PolicyDeniedError, PolicyError
from .policy import Action, Decision, Hook


def validate_decision(value: object) -> Decision:
    if isinstance(value, BaseException):
        raise PolicyError("policy: invalid authorization decision")
    allowed = getattr(value, "allowed", None)
    reason = getattr(value, "reason", "")
    if type(allowed) is not bool or not isinstance(reason, str):
        raise PolicyError("policy: invalid authorization decision")
    return Decision(allowed, reason)


async def authorize(hook: Hook | None, action: Action) -> None:
    if hook is None:
        return
    decision = validate_decision(await hook.authorize(action))
    if not decision.allowed:
        raise PolicyDeniedError(f"agent: {action.kind} denied: {decision.reason}")
