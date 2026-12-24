from __future__ import annotations

import asyncio
import hashlib
import inspect
import math
from dataclasses import dataclass, field
from typing import Callable

from ._candidate_resources import Lease, PartialResourceError, Resources, invoke
from ._portable_validation import MAX_INPUT_BYTES, MAX_PORTABLE_INT, Diagnostic, PortableConfigError, load_bytes, validate
from .agent import Agent, AgentOptions, ToolScope, ToolScopeMode
from .portable_config import AssemblyReport, Bindings, ExtensionInstaller, MCPServerBinding, ModelHints
from .tool import Registry


class MCPBindingAbsent(Exception):
    pass


@dataclass(frozen=True)
class MCPPlan:
    binding: MCPServerBinding
    open: Callable | None = None


@dataclass(frozen=True)
class CandidateBindings:
    base: Bindings
    mcp_planner: Callable[[str, str], MCPPlan] | None = None


@dataclass
class CandidateReport(AssemblyReport):
    revision: str = ""
    _resources: Resources | None = field(default=None, repr=False, compare=False)

    async def release(self, timeout: float | None = None) -> list[Diagnostic]:
        return await self._resources.release(timeout) if self._resources is not None else []


class CandidateError(PortableConfigError):
    def __init__(self, diagnostics, report):
        super().__init__(diagnostics)
        self.report = report


def refusal(code: str, path=(), stage="binding") -> PortableConfigError:
    return PortableConfigError([Diagnostic(stage, code, tuple(path), "candidate preparation rejected the definition or host binding")])


def _pure(operation, *args):
    result = operation(*args)
    if inspect.isawaitable(result):
        if inspect.iscoroutine(result):
            result.close()
        raise ValueError("preflight bindings must be synchronous and side-effect-free")
    return result


def _mcp(config, bindings, report):
    plans = []
    for index, server in enumerate(config.get("mcpServers", [])):
        path = ("mcpServers", index)
        absent = False
        if bindings.mcp_planner is not None:
            try:
                plan = _pure(bindings.mcp_planner, server["id"], server["binding"])
            except MCPBindingAbsent:
                absent = True
                plan = None
            except Exception:
                raise refusal("CONFIG_BINDING_UNRESOLVED", path) from None
        else:
            absent = server["binding"] not in bindings.base.mcp_servers
            plan = MCPPlan(bindings.base.mcp_servers.get(server["binding"]))
        if absent:
            if server.get("required", True):
                raise refusal("CONFIG_BINDING_UNRESOLVED", path)
            report.skipped_mcp_servers.append(server["id"])
            continue
        if not isinstance(plan, MCPPlan) or not isinstance(plan.binding, MCPServerBinding):
            raise refusal("CONFIG_BINDING_UNRESOLVED", path)
        instance = plan.binding
        if instance.id != server["id"] or instance.binding != server["binding"]:
            raise refusal("CONFIG_BINDING_UNRESOLVED", path)
        if not set(server.get("capabilities", [])).issubset(instance.capabilities):
            raise refusal("CONFIG_BINDING_UNRESOLVED", path + ("capabilities",))
        if plan.open is not None and not callable(plan.open):
            raise refusal("CONFIG_BINDING_UNRESOLVED", path)
        plans.append((path, plan))
        report.mcp_servers.append(server["id"])
    return plans


def _extensions(config, bindings, report):
    installer = bindings.extension_installer
    plans = []
    for extension in config.get("extensions", []):
        identifier = extension["id"]
        if installer is None:
            if identifier not in bindings.extensions:
                if extension.get("required", True):
                    raise refusal("CONFIG_EXTENSION_UNSUPPORTED", ("extensions",), "semantics")
                report.skipped_extensions.append(identifier)
                continue
            raise refusal("CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED", ("extensions",))
        if not all(callable(getattr(installer, name, None)) for name in ("plan", "verify", "install", "activate", "cleanup")):
            raise refusal("CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED", ("extensions",))
        if isinstance(installer, ExtensionInstaller) and type(installer).cleanup is ExtensionInstaller.cleanup:
            raise refusal("CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED", ("extensions",))
        try:
            plan = _pure(installer.plan, identifier, extension.get("config", {}))
        except Exception:
            if not extension.get("required", True):
                report.skipped_extensions.append(identifier)
                continue
            raise refusal("CONFIG_EXTENSION_UNSUPPORTED", ("extensions",), "semantics") from None
        if getattr(plan, "id", None) != identifier:
            raise refusal("CONFIG_EXTENSION_UNRESOLVED", ("extensions",))
        try:
            if _pure(installer.verify, plan) is False:
                raise ValueError("extension verification denied")
        except Exception:
            raise refusal("CONFIG_EXTENSION_UNRESOLVED", ("extensions",)) from None
        plans.append(plan)
    return installer, plans


def _agent(config, bindings, limit):
    agent = config["agent"]
    spec = agent["model"]
    hints = ModelHints(
        base_url=spec.get("baseUrl"), credential_env=spec.get("credentials", {}).get("apiKeyEnv"),
        timeout_ms=spec.get("timeoutMs"),
    )
    try:
        model = _pure(bindings.model_with_hints, spec["adapter"], spec["model"], hints) if bindings.model_with_hints else _pure(bindings.model, spec["adapter"], spec["model"])
        if not callable(getattr(model, "generate", None)):
            raise ValueError()
    except Exception:
        raise refusal("CONFIG_BINDING_UNRESOLVED", ("agent", "model")) from None
    registry = Registry()
    for item in agent.get("tools", []):
        try:
            tool = _pure(bindings.tool, item["name"], item["binding"])
            if getattr(tool, "name", None) != item["name"] or not callable(getattr(tool, "invoke", None)):
                raise ValueError()
            registry.register(tool)
        except Exception:
            raise refusal("CONFIG_BINDING_UNRESOLVED", ("agent", "tools")) from None
    governance = agent["governance"]
    policy_spec = governance["policy"]
    policy = None
    if policy_spec["mode"] == "required":
        try:
            policy = _pure(bindings.policy, policy_spec["binding"]) if bindings.policy else None
            if not callable(getattr(policy, "authorize", None)):
                raise ValueError()
        except Exception:
            raise refusal("CONFIG_BINDING_UNRESOLVED", ("agent", "governance", "policy")) from None
    scope = governance["toolScope"]
    modes = {"none": ToolScopeMode.NONE, "named": ToolScopeMode.NAMED, "all-registered": ToolScopeMode.ALL_REGISTERED}
    try:
        return Agent(AgentOptions(
            model=model, tools=registry, policy=policy, governed=True,
            scope=ToolScope(modes[scope["mode"]], list(scope.get("names", []))),
            allow_no_policy=policy_spec["mode"] == "none", max_steps=limit,
        ))
    except (TypeError, ValueError):
        raise refusal("CONFIG_ASSEMBLY_FAILED", ("agent",)) from None


async def _open(plans, resources, timeout):
    for path, plan in plans:
        if plan.open is None:
            continue
        lease = Lease(plan.open)
        resources.own(path, lease.release)
        done, _ = await asyncio.wait([lease.opened], timeout=timeout)
        if not done:
            raise refusal("CONFIG_BINDING_UNRESOLVED", path)
        outcome = lease.opened.result()
        if outcome.error is not None or not callable(getattr(outcome.value, "close", None)):
            raise refusal("CONFIG_BINDING_UNRESOLVED", path)


async def _install(installer, plans, resources, report, timeout):
    for plan in plans:
        async def prepare(plan=plan):
            installed = await invoke(installer.install, plan)
            if installed is None:
                raise ValueError("candidate extension installation returned no owned resource")
            try:
                await invoke(installer.activate, installed)
            except (Exception, asyncio.CancelledError):
                raise PartialResourceError(installed) from None
            return installed

        lease = Lease(prepare, installer.cleanup)
        resources.own(("extensions",), lease.release)
        done, _ = await asyncio.wait([lease.opened], timeout=timeout)
        if not done or lease.opened.result().error is not None:
            raise refusal("CONFIG_EXTENSION_UNRESOLVED", ("extensions",))
        report.extensions.append(plan.id)


async def load_candidate(
    data: bytes | str, *, bindings: CandidateBindings, allow_no_policy=False,
    max_steps_ceiling: int | None = None, open_timeout=5.0, cleanup_timeout=1.0,
) -> tuple[Agent, CandidateReport]:
    for bound in (open_timeout, cleanup_timeout):
        if isinstance(bound, bool) or not isinstance(bound, (int, float)) or not math.isfinite(bound) or bound <= 0:
            raise refusal("CONFIG_BINDING_UNRESOLVED")
    if not isinstance(data, (str, bytes, bytearray)):
        raise refusal("CONFIG_JSON_INVALID", stage="parse")
    if len(data) > MAX_INPUT_BYTES:
        raise refusal("CONFIG_JSON_TOO_LARGE", stage="parse")
    snapshot = bytes(data) if isinstance(data, bytearray) else data
    diagnostics = validate(snapshot, allow_no_policy=allow_no_policy)
    if diagnostics:
        raise PortableConfigError(diagnostics)
    raw = snapshot.encode("utf-8") if isinstance(snapshot, str) else snapshot
    config = load_bytes(raw)
    resources = Resources(cleanup_timeout)
    report = CandidateReport(revision=hashlib.sha256(raw).hexdigest(), _resources=resources)
    try:
        if config["contractVersion"] != "0.4.0":
            raise refusal("CONFIG_CONTRACT_UNSUPPORTED", ("contractVersion",), "semantics")
        spec = config["agent"]
        limit = spec.get("limits", {}).get("maxSteps", 8)
        if max_steps_ceiling is not None:
            if type(max_steps_ceiling) is not int or not 1 <= max_steps_ceiling <= MAX_PORTABLE_INT:
                raise refusal("CONFIG_HOST_LIMIT_INVALID", ("agent", "limits", "maxSteps"), "semantics")
            if limit > max_steps_ceiling:
                raise refusal("CONFIG_LIMIT_EXCEEDS_CEILING", ("agent", "limits", "maxSteps"), "semantics")
        plans = _mcp(config, bindings, report)
        if not set(spec.get("requirements", [])).issubset(bindings.base.capabilities):
            raise refusal("CONFIG_CAPABILITY_UNSUPPORTED", ("agent", "requirements"), "semantics")
        installer, extensions = _extensions(config, bindings.base, report)
        created = _agent(config, bindings.base, limit)
        await _open(plans, resources, open_timeout)
        await _install(installer, extensions, resources, report, open_timeout)
        return created, report
    except PortableConfigError as error:
        cleanup = await resources.release()
        raise CandidateError(list(error.diagnostics) + cleanup, report) from None
    except asyncio.CancelledError as error:
        error.candidate_report = report
        error.cleanup_diagnostics = await resources.release()
        raise
