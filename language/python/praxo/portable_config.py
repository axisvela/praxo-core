from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any, Callable, Mapping

from ._portable_validation import (
    API_VERSION, MAX_DEPTH, MAX_INPUT_BYTES, MAX_PORTABLE_INT,
    ConfigParseError, Diagnostic, PortableConfigError, load_bytes, validate, validate_file,
)
from .agent import Agent, AgentOptions, ToolScope, ToolScopeMode
from .model import Model
from .policy import Hook
from .tool import Registry, Tool

SUPPORTED_CONTRACT = "0.3.0"


@dataclass
class AssemblyReport:
    extensions: list[str] = field(default_factory=list)
    skipped_extensions: list[str] = field(default_factory=list)
    mcp_servers: list[str] = field(default_factory=list)
    skipped_mcp_servers: list[str] = field(default_factory=list)


@dataclass(frozen=True)
class MCPServerBinding:
    id: str
    binding: str
    capabilities: frozenset[str] = frozenset()
    value: Any = None


@dataclass(frozen=True)
class ModelHints:
    base_url: str | None = None
    credential_env: str | None = None
    timeout_ms: int | None = None


@dataclass(frozen=True)
class ExtensionPlan:
    id: str
    version: str = ""
    digest: str = ""
    permissions: tuple[str, ...] = ()


class ExtensionInstaller:
    def plan(self, extension_id: str, config: dict) -> ExtensionPlan:
        raise NotImplementedError

    def install(self, plan: ExtensionPlan) -> Any:
        raise NotImplementedError

    def activate(self, installed: Any) -> None:
        raise NotImplementedError

    def cleanup(self, installed: Any) -> None:
        """Optional failure cleanup for an activated extension."""
        return None


@dataclass
class Bindings:
    model: Callable[[str, str], Model]
    tool: Callable[[str, str], Tool]
    policy: Callable[[str], Hook] | None = None
    capabilities: frozenset[str] = frozenset()
    extensions: Mapping[str, Callable[[dict], Any]] = field(default_factory=dict)
    model_with_hints: Callable[[str, str, ModelHints], Model] | None = None
    extension_installer: ExtensionInstaller | None = None
    mcp_servers: Mapping[str, MCPServerBinding] = field(default_factory=dict)


def load_with_report(
    data: bytes | str,
    *,
    bindings: Bindings,
    allow_no_policy: bool = False,
    max_steps_ceiling: int | None = None,
) -> tuple[Agent, AssemblyReport]:
    diagnostics = validate(data, allow_no_policy=allow_no_policy)
    if diagnostics:
        raise PortableConfigError(diagnostics)
    config = load_bytes(data)
    if config["contractVersion"] != SUPPORTED_CONTRACT:
        raise PortableConfigError([Diagnostic("semantics", "CONFIG_CONTRACT_UNSUPPORTED", ("contractVersion",), "execution contract is not supported by this implementation")])
    agent_spec = config["agent"]
    limit = agent_spec.get("limits", {}).get("maxSteps", 8)
    if max_steps_ceiling is not None:
        if type(max_steps_ceiling) is not int or not 1 <= max_steps_ceiling <= MAX_PORTABLE_INT:
            raise PortableConfigError([Diagnostic("semantics", "CONFIG_HOST_LIMIT_INVALID", ("agent", "limits", "maxSteps"), "host ceiling is outside the supported range")])
        if limit > max_steps_ceiling:
            raise PortableConfigError([Diagnostic("semantics", "CONFIG_LIMIT_EXCEEDS_CEILING", ("agent", "limits", "maxSteps"), "maxSteps exceeds the host ceiling")])
    report = AssemblyReport()
    for index, server in enumerate(config.get("mcpServers", [])):
        required = server.get("required", True)
        instance = bindings.mcp_servers.get(server["binding"])
        if (
            instance is None
            or instance.id != server["id"]
            or instance.binding != server["binding"]
        ):
            if required:
                raise PortableConfigError([Diagnostic("binding", "CONFIG_BINDING_UNRESOLVED", ("mcpServers", index), "MCP server binding is not supplied by the host")])
            report.skipped_mcp_servers.append(server["id"])
            continue
        if not set(server.get("capabilities", [])).issubset(instance.capabilities):
            if required:
                raise PortableConfigError([Diagnostic("binding", "CONFIG_BINDING_UNRESOLVED", ("mcpServers", index, "capabilities"), "MCP server capability is not supplied by the host")])
            report.skipped_mcp_servers.append(server["id"])
            continue
        report.mcp_servers.append(server["id"])
    installer = bindings.extension_installer
    extension_plans: list[ExtensionPlan] = []
    extension_resolvers: list[tuple[str, Callable[[dict], Any], dict]] = []
    for requirement in agent_spec.get("requirements", []):
        if requirement not in bindings.capabilities:
            raise PortableConfigError([Diagnostic("semantics", "CONFIG_CAPABILITY_UNSUPPORTED", ("agent", "requirements"), "mandatory capability is not supported by the selected implementation")])
    for extension in config.get("extensions", []):
        extension_id = extension["id"]
        extension_config = dict(extension.get("config", {}))
        if installer is not None:
            try:
                plan = installer.plan(extension_id, extension_config)
            except Exception:
                if extension.get("required", True):
                    raise PortableConfigError([Diagnostic("semantics", "CONFIG_EXTENSION_UNSUPPORTED", ("extensions",), "required extension is not supported by the selected implementation")]) from None
                report.skipped_extensions.append(extension_id)
                continue
            if getattr(plan, "id", None) != extension_id:
                raise PortableConfigError([Diagnostic("binding", "CONFIG_EXTENSION_UNRESOLVED", ("extensions",), "extension plan does not match the declared identifier")])
            extension_plans.append(plan)
        else:
            resolver = bindings.extensions.get(extension_id)
            if resolver is None:
                if extension.get("required", True):
                    raise PortableConfigError([Diagnostic("semantics", "CONFIG_EXTENSION_UNSUPPORTED", ("extensions",), "required extension is not supported by the selected implementation")])
                report.skipped_extensions.append(extension_id)
                continue
            extension_resolvers.append((extension_id, resolver, extension_config))

    model_spec = agent_spec["model"]
    credentials = model_spec.get("credentials")
    hints = ModelHints(
        base_url=model_spec.get("baseUrl"),
        credential_env=(credentials or {}).get("apiKeyEnv") if isinstance(credentials, dict) else None,
        timeout_ms=model_spec.get("timeoutMs"),
    )
    try:
        if bindings.model_with_hints is not None:
            model = bindings.model_with_hints(model_spec["adapter"], model_spec["model"], hints)
        else:
            model = bindings.model(model_spec["adapter"], model_spec["model"])
        if not callable(getattr(model, "generate", None)):
            raise ValueError()
    except Exception:
        raise PortableConfigError([Diagnostic("binding", "CONFIG_BINDING_UNRESOLVED", ("agent", "model"), "model binding is not supplied by the host")]) from None
    registry = Registry()
    for item in agent_spec.get("tools", []):
        try:
            tool = bindings.tool(item["name"], item["binding"])
            if getattr(tool, "name", None) != item["name"] or not callable(getattr(tool, "invoke", None)):
                raise ValueError()
            registry.register(tool)
        except Exception:
            raise PortableConfigError([Diagnostic("binding", "CONFIG_BINDING_UNRESOLVED", ("agent", "tools"), "declared tool binding is not supplied by the host")]) from None
    governance = agent_spec["governance"]
    policy_spec = governance["policy"]
    policy: Hook | None = None
    if policy_spec["mode"] == "required":
        try:
            policy = bindings.policy(policy_spec["binding"]) if bindings.policy else None
            if not callable(getattr(policy, "authorize", None)):
                raise ValueError()
        except Exception:
            raise PortableConfigError([Diagnostic("binding", "CONFIG_BINDING_UNRESOLVED", ("agent", "governance", "policy"), "policy binding is not supplied by the host")]) from None
    scope_spec = governance["toolScope"]
    scope_mode = {"none": ToolScopeMode.NONE, "named": ToolScopeMode.NAMED, "all-registered": ToolScopeMode.ALL_REGISTERED}[scope_spec["mode"]]
    try:
        created = Agent(AgentOptions(
            model=model, tools=registry, policy=policy,
            scope=ToolScope(scope_mode, list(scope_spec.get("names", []))),
            governed=True, allow_no_policy=policy_spec["mode"] == "none", max_steps=limit,
        ))
    except (TypeError, ValueError):
        raise PortableConfigError([Diagnostic("binding", "CONFIG_ASSEMBLY_FAILED", ("agent",), "governed assembly rejected the resolved configuration")]) from None
    installed_values: list[Any] = []
    for plan in extension_plans:
        try:
            installed = installer.install(plan)
        except Exception:
            _cleanup_extensions(installer, installed_values)
            raise PortableConfigError([Diagnostic("binding", "CONFIG_EXTENSION_UNRESOLVED", ("extensions",), "extension installation or activation failed")]) from None
        try:
            installer.activate(installed)
        except Exception:
            _cleanup_extensions(installer, installed_values + [installed])
            raise PortableConfigError([Diagnostic("binding", "CONFIG_EXTENSION_UNRESOLVED", ("extensions",), "extension installation or activation failed")]) from None
        installed_values.append(installed)
        report.extensions.append(plan.id)
    for extension_id, resolver, extension_config in extension_resolvers:
        try:
            resolver(extension_config)
        except Exception:
            _cleanup_extensions(installer, installed_values)
            raise PortableConfigError([Diagnostic("binding", "CONFIG_EXTENSION_UNRESOLVED", ("extensions",), "extension binding is not supplied by the host")]) from None
        report.extensions.append(extension_id)
    return created, report


def _cleanup_extensions(installer: ExtensionInstaller | None, installed: list[Any]) -> None:
    if installer is None:
        return
    cleanup = getattr(installer, "cleanup", None)
    if not callable(cleanup):
        return
    for value in reversed(installed):
        try:
            cleanup(value)
        except Exception:
            continue


def load(
    data: bytes | str,
    *,
    bindings: Bindings,
    allow_no_policy: bool = False,
    max_steps_ceiling: int | None = None,
) -> Agent:
    created, _ = load_with_report(data, bindings=bindings, allow_no_policy=allow_no_policy, max_steps_ceiling=max_steps_ceiling)
    return created
