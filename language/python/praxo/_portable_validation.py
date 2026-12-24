"""Experimental portable configuration validation (proposal, not active contract).

Parses and validates ``praxo.config/v1`` without resolving bindings or running
anything. It never imports code, commands, URLs, or paths from the configuration.
Not part of the declared stable API snapshot yet.
"""

from __future__ import annotations

import json
import math
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any

API_VERSION = "praxo.config/v1"
MAX_PORTABLE_INT = 2147483647
MAX_INPUT_BYTES = 1 << 20
MAX_DEPTH = 64

_SEMVER = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+$")
_ENV_NAME = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
_REQUIREMENT = re.compile(r"^[a-z0-9][a-z0-9.-]*$")
_EXTENSION_ID = re.compile(r"^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+$")
_MCP_ID = re.compile(r"^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)*\.v[0-9]+$")

_STAGE_ORDER = {"parse": 0, "schema": 1, "semantics": 2, "binding": 3, "run": 4}


@dataclass(frozen=True)
class Diagnostic:
    stage: str
    code: str
    path: tuple[Any, ...] = ()
    message: str = ""

    def as_dict(self) -> dict[str, object]:
        return {
            "stage": self.stage,
            "code": self.code,
            "path": list(self.path),
            "message": self.message,
        }


class PortableConfigError(ValueError):
    """Raised when a definition cannot be validated or assembled."""

    def __init__(self, diagnostics: list[Diagnostic]) -> None:
        super().__init__("; ".join(item.code for item in diagnostics) or "invalid configuration")
        self.diagnostics = diagnostics


class ConfigParseError(ValueError):
    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.message = message


def _reject_duplicate_keys(pairs):
    seen = set()
    for key, _ in pairs:
        if key in seen:
            raise ConfigParseError("CONFIG_JSON_DUPLICATE_KEY", "duplicate JSON key")
        seen.add(key)
    return dict(pairs)


def _reject_nonfinite(_value: str):
    raise ConfigParseError("CONFIG_JSON_INVALID", "non-finite numbers are not allowed")


def _finite_float(value: str) -> float:
    number = float(value)
    if not math.isfinite(number):
        _reject_nonfinite(value)
    return number


def load_bytes(data: bytes | str) -> dict:
    if len(data) > MAX_INPUT_BYTES:
        raise ConfigParseError("CONFIG_JSON_TOO_LARGE", "configuration exceeds the input limit")
    try:
        raw = data.encode("utf-8") if isinstance(data, str) else data
        if len(raw) > MAX_INPUT_BYTES:
            raise ConfigParseError("CONFIG_JSON_TOO_LARGE", "configuration exceeds the input limit")
        text = raw.decode("utf-8")
    except UnicodeError:
        raise ConfigParseError("CONFIG_JSON_INVALID_UTF8", "configuration is not valid UTF-8") from None
    depth = 0
    quoted = escaped = False
    for char in text:
        if quoted:
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == '"':
                quoted = False
        elif char == '"':
            quoted = True
        elif char in "[{":
            depth += 1
            if depth > MAX_DEPTH:
                raise ConfigParseError("CONFIG_JSON_TOO_DEEP", "configuration exceeds the nesting limit")
        elif char in "]}":
            depth -= 1
    try:
        document = json.loads(
            text,
            object_pairs_hook=_reject_duplicate_keys,
            parse_constant=_reject_nonfinite,
            parse_float=_finite_float,
        )
    except ConfigParseError:
        raise
    except json.JSONDecodeError as error:
        code = "CONFIG_JSON_TRAILING" if error.msg == "Extra data" else "CONFIG_JSON_INVALID"
        raise ConfigParseError(code, "configuration is not valid JSON") from None
    except (RecursionError, ValueError):
        raise ConfigParseError("CONFIG_JSON_INVALID", "configuration is not valid JSON") from None
    if not isinstance(document, dict):
        raise ConfigParseError("CONFIG_JSON_NOT_OBJECT", "configuration must be a JSON object")
    return document


def _diagnostic(stage: str, code: str, path=(), message: str = "") -> Diagnostic:
    if isinstance(path, (list, tuple)):
        parts = tuple(path)
    elif path is None:
        parts = ()
    else:
        parts = (path,)
    return Diagnostic(stage, code, parts, message)


def _has_null(value: Any) -> bool:
    if value is None:
        return True
    if isinstance(value, dict):
        return any(_has_null(item) for item in value.values())
    if isinstance(value, list):
        return any(_has_null(item) for item in value)
    return False


def _is_int(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def _binding_is_safe(value: Any) -> bool:
    if not isinstance(value, str) or not value or value.startswith("."):
        return False
    return not any(token in value for token in ("://", "/", "\\", " ", "\t", "\n"))


def _schema_diagnostics(document: dict) -> list[Diagnostic]:
    out: list[Diagnostic] = []
    add = lambda path, message: out.append(_diagnostic("schema", "CONFIG_SCHEMA_INVALID", path, message))

    def unknown(obj, allowed, path):
        if isinstance(obj, dict):
            for key in obj:
                if key not in allowed:
                    add(tuple(path) + (key,), "unknown field")

    unknown(document, {"apiVersion", "contractVersion", "agent", "extensions", "mcpServers"}, ())
    if _has_null(document):
        add((), "null is not a supported value")
    if document.get("apiVersion") != API_VERSION:
        add(("apiVersion",), "unsupported apiVersion")
    if not isinstance(document.get("contractVersion"), str) or not _SEMVER.match(document["contractVersion"]):
        add(("contractVersion",), "contractVersion must be a semantic version")

    agent = document.get("agent")
    if not isinstance(agent, dict):
        add(("agent",), "agent is required")
        return out
    unknown(agent, {"model", "governance", "tools", "limits", "requirements"}, ("agent",))

    model = agent.get("model")
    if not isinstance(model, dict):
        add(("agent", "model"), "model is required")
        model = {}
    unknown(model, {"adapter", "model", "baseUrl", "credentials", "timeoutMs"}, ("agent", "model"))
    if not isinstance(model.get("adapter"), str) or not model.get("adapter"):
        add(("agent", "model", "adapter"), "adapter is required")
    if not isinstance(model.get("model"), str) or not model.get("model"):
        add(("agent", "model", "model"), "model is required")
    base_url = model.get("baseUrl")
    if base_url is not None and not (
        isinstance(base_url, str) and base_url.startswith(("http://", "https://"))
    ):
        add(("agent", "model", "baseUrl"), "baseUrl must be an HTTP(S) URL")
    credentials = model.get("credentials")
    if credentials is not None:
        if not isinstance(credentials, dict):
            add(("agent", "model", "credentials"), "credentials must be an object")
        else:
            unknown(credentials, {"apiKeyEnv"}, ("agent", "model", "credentials"))
            api_key_env = credentials.get("apiKeyEnv")
            if not isinstance(api_key_env, str) or not _ENV_NAME.match(api_key_env):
                add(("agent", "model", "credentials", "apiKeyEnv"), "apiKeyEnv must be an environment variable name")
    timeout = model.get("timeoutMs")
    if timeout is not None and (not _is_int(timeout) or timeout < 1 or timeout > MAX_PORTABLE_INT):
        add(("agent", "model", "timeoutMs"), "timeoutMs is outside the portable range")

    governance = agent.get("governance")
    if not isinstance(governance, dict):
        add(("agent", "governance"), "governance is required")
        governance = {}
    unknown(governance, {"policy", "toolScope"}, ("agent", "governance"))
    policy = governance.get("policy")
    if policy is not None:
        if not isinstance(policy, dict):
            add(("agent", "governance", "policy"), "policy must be an object")
        else:
            unknown(policy, {"mode", "binding"}, ("agent", "governance", "policy"))
            mode = policy.get("mode")
            binding = policy.get("binding")
            if mode == "required":
                if not isinstance(binding, str) or not binding:
                    add(("agent", "governance", "policy", "binding"), "required policy needs a binding")
            elif mode == "none":
                if binding:
                    add(("agent", "governance", "policy", "binding"), "no-policy mode must not set a binding")
            else:
                add(("agent", "governance", "policy", "mode"), "unsupported policy mode")

    scope = governance.get("toolScope")
    if not isinstance(scope, dict):
        add(("agent", "governance", "toolScope"), "toolScope is required")
        scope = {}
    unknown(scope, {"mode", "names"}, ("agent", "governance", "toolScope"))
    mode = scope.get("mode")
    names = scope.get("names")
    if mode in ("none", "all-registered"):
        if names:
            add(("agent", "governance", "toolScope", "names"), "names are not valid for this scope mode")
    elif mode == "named":
        if not isinstance(names, list) or not names or not all(isinstance(name, str) and name for name in names):
            add(("agent", "governance", "toolScope", "names"), "named scope needs non-empty names")
        elif len(set(names)) != len(names):
            add(("agent", "governance", "toolScope", "names"), "named scope names must be unique")
    else:
        add(("agent", "governance", "toolScope", "mode"), "unsupported tool scope mode")

    tools = agent.get("tools")
    if tools is not None:
        if not isinstance(tools, list):
            add(("agent", "tools"), "tools must be an array")
        else:
            for index, item in enumerate(tools):
                if not isinstance(item, dict):
                    add(("agent", "tools", index), "tool entry must be an object")
                    continue
                unknown(item, {"name", "binding"}, ("agent", "tools", index))
                if not isinstance(item.get("name"), str) or not item.get("name"):
                    add(("agent", "tools", index, "name"), "tool name is required")
                if not isinstance(item.get("binding"), str) or not item.get("binding"):
                    add(("agent", "tools", index, "binding"), "tool binding is required")

    limits = agent.get("limits")
    if limits is not None:
        if not isinstance(limits, dict):
            add(("agent", "limits"), "limits must be an object")
        else:
            unknown(limits, {"maxSteps"}, ("agent", "limits"))
            max_steps = limits.get("maxSteps")
            if max_steps is not None and (
                not _is_int(max_steps) or max_steps < 1 or max_steps > MAX_PORTABLE_INT
            ):
                add(("agent", "limits", "maxSteps"), "maxSteps is outside the portable range")

    requirements = agent.get("requirements")
    if requirements is not None:
        if not isinstance(requirements, list):
            add(("agent", "requirements"), "requirements must be an array")
        else:
            seen: set[str] = set()
            for index, requirement in enumerate(requirements):
                if not isinstance(requirement, str) or not _REQUIREMENT.match(requirement):
                    add(("agent", "requirements", index), "invalid capability identifier")
                    continue
                if requirement in seen:
                    add(("agent", "requirements", index), "duplicate capability identifier")
                seen.add(requirement)

    extensions = document.get("extensions")
    if extensions is not None:
        if not isinstance(extensions, list):
            add(("extensions",), "extensions must be an array")
        else:
            for index, extension in enumerate(extensions):
                if not isinstance(extension, dict):
                    add(("extensions", index), "extension entry must be an object")
                    continue
                unknown(extension, {"id", "required", "config"}, ("extensions", index))
                extension_id = extension.get("id")
                if not isinstance(extension_id, str) or not _EXTENSION_ID.match(extension_id):
                    add(("extensions", index, "id"), "extension id must be a versioned stable identifier")
                required = extension.get("required")
                if "required" in extension and not isinstance(required, bool):
                    add(("extensions", index, "required"), "required must be a boolean")
                config = extension.get("config")
                if "config" in extension and not isinstance(config, dict):
                    add(("extensions", index, "config"), "extension config must be a JSON object")

    mcp_servers = document.get("mcpServers")
    if mcp_servers is not None:
        if not isinstance(mcp_servers, list):
            add(("mcpServers",), "mcpServers must be an array")
        else:
            for index, server in enumerate(mcp_servers):
                if not isinstance(server, dict):
                    add(("mcpServers", index), "MCP server entry must be an object")
                    continue
                unknown(server, {"id", "transport", "required", "capabilities", "binding"}, ("mcpServers", index))
                server_id = server.get("id")
                if not isinstance(server_id, str) or not _MCP_ID.match(server_id):
                    add(("mcpServers", index, "id"), "MCP server id must be a versioned stable identifier")
                if server.get("transport") != "host-bound":
                    add(("mcpServers", index, "transport"), "only host-bound MCP transport is supported")
                if "required" in server and not isinstance(server.get("required"), bool):
                    add(("mcpServers", index, "required"), "required must be a boolean")
                binding = server.get("binding")
                if not isinstance(binding, str) or not binding:
                    add(("mcpServers", index, "binding"), "MCP server binding is required")
                if "capabilities" in server:
                    capabilities = server.get("capabilities")
                    if not isinstance(capabilities, list):
                        add(("mcpServers", index, "capabilities"), "capabilities must be an array")
                    else:
                        seen_caps: set[str] = set()
                        for cap_index, capability in enumerate(capabilities):
                            if capability not in {"tools.list", "tools.call", "tools.read"}:
                                add(("mcpServers", index, "capabilities", cap_index), "unsupported MCP capability")
                            elif capability in seen_caps:
                                add(("mcpServers", index, "capabilities", cap_index), "duplicate MCP capability")
                            if isinstance(capability, str):
                                seen_caps.add(capability)
    return out


def _semantic_diagnostics(document: dict, allow_no_policy: bool) -> list[Diagnostic]:
    out: list[Diagnostic] = []
    add = lambda code, path, message: out.append(_diagnostic("semantics", code, path, message))
    agent = document.get("agent") if isinstance(document.get("agent"), dict) else {}
    governance = agent.get("governance") if isinstance(agent.get("governance"), dict) else {}

    policy = governance.get("policy")
    if policy is None:
        add("CONFIG_POLICY_REQUIRED", ("agent", "governance", "policy"), "policy must be explicitly configured or explicitly opted out")
    elif isinstance(policy, dict):
        if policy.get("mode") == "none" and not allow_no_policy:
            add("CONFIG_POLICY_NOT_PERMITTED", ("agent", "governance", "policy", "mode"), "no-policy mode requires a trusted host opt-in")
        binding = policy.get("binding")
        if isinstance(binding, str) and binding and not _binding_is_safe(binding):
            add("CONFIG_BINDING_INVALID", ("agent", "governance", "policy", "binding"), "binding must be a stable identifier, not a URL or path")

    declared: dict[str, int] = {}
    duplicate_names: set[str] = set()
    tools = agent.get("tools") if isinstance(agent.get("tools"), list) else []
    for index, item in enumerate(tools):
        if not isinstance(item, dict):
            continue
        name = item.get("name")
        binding = item.get("binding")
        if isinstance(name, str):
            if name in declared:
                duplicate_names.add(name)
            else:
                declared[name] = index
        if isinstance(binding, str) and binding and not _binding_is_safe(binding):
            add("CONFIG_BINDING_INVALID", ("agent", "tools", index, "binding"), "binding must be a stable identifier, not a URL or path")
    for _name in sorted(duplicate_names):
        add("CONFIG_DUPLICATE_TOOL", ("agent", "tools"), "duplicate tool name")

    scope = governance.get("toolScope") if isinstance(governance.get("toolScope"), dict) else {}
    if scope.get("mode") == "named":
        for index, name in enumerate(scope.get("names") if isinstance(scope.get("names"), list) else []):
            if isinstance(name, str) and name not in declared:
                add("CONFIG_SCOPE_UNKNOWN_TOOL", ("agent", "governance", "toolScope", "names", index), "named scope references an undeclared tool")

    declared_extensions: set[str] = set()
    duplicate_extensions: set[str] = set()
    extensions = document.get("extensions") if isinstance(document.get("extensions"), list) else []
    for extension in extensions:
        if not isinstance(extension, dict):
            continue
        extension_id = extension.get("id")
        if isinstance(extension_id, str):
            if extension_id in declared_extensions:
                duplicate_extensions.add(extension_id)
            else:
                declared_extensions.add(extension_id)
    if duplicate_extensions:
        add("CONFIG_DUPLICATE_EXTENSION", ("extensions",), "duplicate extension id")
    declared_servers: set[str] = set()
    duplicate_servers: set[str] = set()
    servers = document.get("mcpServers") if isinstance(document.get("mcpServers"), list) else []
    for index, server in enumerate(servers):
        if not isinstance(server, dict):
            continue
        server_id = server.get("id")
        if isinstance(server_id, str):
            if server_id in declared_servers:
                duplicate_servers.add(server_id)
            else:
                declared_servers.add(server_id)
        binding = server.get("binding")
        if isinstance(binding, str) and binding and not _binding_is_safe(binding):
            add("CONFIG_BINDING_INVALID", ("mcpServers", index, "binding"), "binding must be a stable identifier, not a URL or path")
    if duplicate_servers:
        add("CONFIG_DUPLICATE_MCP_SERVER", ("mcpServers",), "duplicate MCP server id")
    return out


def validate(data: bytes | str, *, allow_no_policy: bool = False) -> list[Diagnostic]:
    """Return deterministic diagnostics; no execution or external access."""
    try:
        document = load_bytes(data)
    except ConfigParseError as error:
        return [Diagnostic("parse", error.code, (), error.message)]
    diagnostics = _schema_diagnostics(document) + _semantic_diagnostics(document, allow_no_policy)
    return sorted(
        diagnostics,
        key=lambda item: (_STAGE_ORDER.get(item.stage, 9), tuple(str(part) for part in item.path), item.code),
    )


def validate_file(path: str | Path, *, allow_no_policy: bool = False) -> list[Diagnostic]:
    with Path(path).open("rb") as source:
        return validate(source.read(MAX_INPUT_BYTES + 1), allow_no_policy=allow_no_policy)
