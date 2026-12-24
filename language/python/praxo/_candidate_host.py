from __future__ import annotations

from dataclasses import dataclass

from ._delegation_candidate import CandidateDelegationManager, CandidateLimits, new_root
from ._portable_candidate import CandidateBindings, CandidateReport, load_candidate
from ._portable_validation import load_bytes
from .policy import Decision

CONSUMER_OWNER = "praxo-core"


class _DenyPolicy:
    async def authorize(self, action):
        return Decision(False, "policy is not configured")


@dataclass
class CandidateHost:
    agent: object
    report: CandidateReport
    delegation: CandidateDelegationManager
    consumer_owner: str = CONSUMER_OWNER

    @property
    def revision(self) -> str:
        return self.report.revision

    @property
    def root_handle(self):
        return self.delegation.root

    async def launch_child(self, parent, data):
        return self.delegation.launch_json(parent, data)

    async def wait_child(self, handle, timeout=10.0):
        from .delegation import SubagentStatus
        task = await self.delegation.wait(handle, timeout=timeout)
        if task.status is not SubagentStatus.COMPLETED:
            raise RuntimeError(f"delegated child did not complete: {task.status} {task.error}")
        return task.output

    async def close(self, timeout: float = 5.0) -> bool:
        closed = await self.delegation.close(timeout=timeout)
        await self.report.release(timeout=timeout)
        return closed


async def build_host(
    data: bytes | str, *, bindings: CandidateBindings, limits: CandidateLimits,
    delegable: list[str], ceiling: list[str] | None = None,
    allow_no_policy: bool = False, max_steps_ceiling: int | None = None,
    workers: int = 4, capacity: int = 64,
) -> CandidateHost:
    created, report = await load_candidate(
        data, bindings=bindings, allow_no_policy=allow_no_policy, max_steps_ceiling=max_steps_ceiling,
    )
    host: CandidateHost | None = None
    try:
        config = load_bytes(data)
        agent_cfg = config["agent"]
        model_spec = agent_cfg["model"]
        base = bindings.base
        model = base.model_with_hints(model_spec["adapter"], model_spec["model"], _hints(model_spec)) if base.model_with_hints else base.model(model_spec["adapter"], model_spec["model"])
        declared = {item["name"]: item["binding"] for item in agent_cfg.get("tools") or []}
        scope_spec = agent_cfg["governance"]["toolScope"]
        if scope_spec["mode"] == "named":
            scope_names = list(scope_spec.get("names") or [])
        elif scope_spec["mode"] == "all-registered":
            scope_names = list(declared)
        else:
            scope_names = []
        tools = []
        for name in scope_names:
            if name not in declared:
                raise ValueError("scoped tool is not bound in configuration")
            tools.append(base.tool(name, declared[name]))
        policy_spec = agent_cfg["governance"]["policy"]
        policy = _DenyPolicy()
        if policy_spec["mode"] == "required":
            policy = base.policy(policy_spec["binding"])
        root = new_root(model, tools, delegable, ceiling if ceiling is not None else scope_names, policy, limits)
        manager = CandidateDelegationManager(root, workers=workers, capacity=capacity)
        host = CandidateHost(agent=created, report=report, delegation=manager)
        return host
    except BaseException:
        await report.release(timeout=5.0)
        raise


def _hints(model_spec):
    from .portable_config import ModelHints
    return ModelHints(
        base_url=model_spec.get("baseUrl"),
        credential_env=(model_spec.get("credentials") or {}).get("apiKeyEnv"),
        timeout_ms=model_spec.get("timeoutMs"),
    )
