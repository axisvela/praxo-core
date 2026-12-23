"""Reference validator for the proposed portable configuration schema.

Proposal stage only. This module parses and validates data; it does not create
an Agent, call a model, invoke a tool, start a process, or perform network I/O.
It is a development-time reference, not an SDK runtime and not an active
contract. See ``spec/proposals/portable-config`` and the public design page
``docs/reference/portable-configuration.md``.
"""

from __future__ import annotations

import argparse
import json
import math
from dataclasses import dataclass
from pathlib import Path

from jsonschema import Draft202012Validator, FormatChecker

ROOT = Path(__file__).resolve().parents[2]
SCHEMA_PATH = ROOT / "spec/proposals/portable-config/v1.schema.json"

STAGE_ORDER = {"parse": 0, "schema": 1, "semantics": 2}
MAX_INPUT_BYTES = 1 << 20


class ConfigParseError(ValueError):
    """Raised for input that cannot be decoded as one JSON object."""

    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.message = message


@dataclass(frozen=True)
class Diagnostic:
    stage: str
    code: str
    path: tuple[object, ...]
    message: str

    def as_dict(self) -> dict[str, object]:
        return {
            "stage": self.stage,
            "code": self.code,
            "path": list(self.path),
            "message": self.message,
        }


def _diagnostic(stage: str, code: str, path: object, message: str) -> Diagnostic:
    if isinstance(path, (list, tuple)):
        parts = tuple(path)
    elif path is None:
        parts = ()
    else:
        parts = (path,)
    return Diagnostic(stage, code, parts, message)


def _reject_duplicate_keys(pairs):
    seen = set()
    for key, _ in pairs:
        if key in seen:
            raise ConfigParseError("CONFIG_JSON_DUPLICATE_KEY", f"duplicate JSON key {key!r}")
        seen.add(key)
    return dict(pairs)


def _reject_nonfinite(value: str):
    raise ConfigParseError("CONFIG_JSON_INVALID", "non-finite numbers are not allowed")


def _finite_float(value: str) -> float:
    number = float(value)
    if not math.isfinite(number):
        _reject_nonfinite(value)
    return number


def load_document(path: str | Path) -> dict:
    """Load one JSON object without side effects or duplicate keys."""
    with open(path, "rb") as source:
        data = source.read(MAX_INPUT_BYTES + 1)
    if len(data) > MAX_INPUT_BYTES:
        raise ConfigParseError("CONFIG_JSON_TOO_LARGE", "configuration exceeds the input limit")
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError as error:
        raise ConfigParseError("CONFIG_JSON_INVALID_UTF8", "configuration is not valid UTF-8") from error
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
        raise ConfigParseError(code, f"invalid JSON at line {error.lineno}") from error
    if not isinstance(document, dict):
        raise ConfigParseError("CONFIG_JSON_NOT_OBJECT", "configuration must be a JSON object")
    return document


def _validator() -> Draft202012Validator:
    schema = json.loads(SCHEMA_PATH.read_text(encoding="utf-8"))
    return Draft202012Validator(schema, format_checker=FormatChecker())


def _mapping(value) -> dict:
    return value if isinstance(value, dict) else {}


def _sequence(value) -> list:
    return value if isinstance(value, list) else []


def _binding_is_safe(value: object) -> bool:
    if not isinstance(value, str) or not value or value.startswith("."):
        return False
    return not any(token in value for token in ("://", "/", "\\", " ", "\t", "\n"))


def _semantic_diagnostics(document: dict, host_allow_no_policy: bool) -> list[Diagnostic]:
    diagnostics: list[Diagnostic] = []
    agent = _mapping(document.get("agent"))
    governance = _mapping(agent.get("governance"))

    if governance.get("policy") is None:
        diagnostics.append(_diagnostic(
            "semantics",
            "CONFIG_POLICY_REQUIRED",
            ("agent", "governance", "policy"),
            "policy must be explicitly configured or explicitly opted out",
        ))
    policy = _mapping(governance.get("policy"))
    if policy.get("mode") == "none" and not host_allow_no_policy:
        diagnostics.append(_diagnostic(
            "semantics",
            "CONFIG_POLICY_NOT_PERMITTED",
            ("agent", "governance", "policy", "mode"),
            "no-policy mode requires a trusted host opt-in",
        ))
    policy_binding = policy.get("binding")
    if isinstance(policy_binding, str) and not _binding_is_safe(policy_binding):
        diagnostics.append(_diagnostic(
            "semantics",
            "CONFIG_BINDING_INVALID",
            ("agent", "governance", "policy", "binding"),
            "binding must be a stable identifier, not a URL or path",
        ))

    tools = _sequence(agent.get("tools"))
    declarations: dict[str, int] = {}
    duplicate_names: set[str] = set()
    for index, tool in enumerate(tools):
        entry = _mapping(tool)
        name = entry.get("name")
        if isinstance(name, str):
            if name in declarations:
                duplicate_names.add(name)
            else:
                declarations[name] = index
        binding = entry.get("binding")
        if isinstance(binding, str) and not _binding_is_safe(binding):
            diagnostics.append(_diagnostic(
                "semantics",
                "CONFIG_BINDING_INVALID",
                ("agent", "tools", index, "binding"),
                "binding must be a stable identifier, not a URL or path",
            ))
    for name in sorted(duplicate_names):
        diagnostics.append(_diagnostic(
            "semantics",
            "CONFIG_DUPLICATE_TOOL",
            ("agent", "tools"),
            f"duplicate tool name {name!r}",
        ))

    scope = _mapping(governance.get("toolScope"))
    if scope.get("mode") == "named":
        for index, name in enumerate(_sequence(scope.get("names"))):
            if isinstance(name, str) and name not in declarations:
                diagnostics.append(_diagnostic(
                    "semantics",
                    "CONFIG_SCOPE_UNKNOWN_TOOL",
                    ("agent", "governance", "toolScope", "names", index),
                    f"named scope references undeclared tool {name!r}",
                ))

    declared_extensions: set[str] = set()
    duplicate_extensions: set[str] = set()
    for entry in _sequence(document.get("extensions")):
        extension_id = _mapping(entry).get("id")
        if isinstance(extension_id, str):
            if extension_id in declared_extensions:
                duplicate_extensions.add(extension_id)
            else:
                declared_extensions.add(extension_id)
    if duplicate_extensions:
        diagnostics.append(_diagnostic(
            "semantics",
            "CONFIG_DUPLICATE_EXTENSION",
            ("extensions",),
            "duplicate extension id",
        ))
    declared_servers: set[str] = set()
    duplicate_servers: set[str] = set()
    for index, entry in enumerate(_sequence(document.get("mcpServers"))):
        server = _mapping(entry)
        server_id = server.get("id")
        if isinstance(server_id, str):
            if server_id in declared_servers:
                duplicate_servers.add(server_id)
            else:
                declared_servers.add(server_id)
        binding = server.get("binding")
        if isinstance(binding, str) and binding and not _binding_is_safe(binding):
            diagnostics.append(_diagnostic(
                "semantics",
                "CONFIG_BINDING_INVALID",
                ("mcpServers", index, "binding"),
                "binding must be a stable identifier, not a URL or path",
            ))
    if duplicate_servers:
        diagnostics.append(_diagnostic(
            "semantics",
            "CONFIG_DUPLICATE_MCP_SERVER",
            ("mcpServers",),
            "duplicate MCP server id",
        ))
    return diagnostics


def validate(document: dict, *, host_allow_no_policy: bool = False) -> list[Diagnostic]:
    """Return deterministic diagnostics; no execution or external access."""
    diagnostics: list[Diagnostic] = []
    for error in _validator().iter_errors(document):
        diagnostics.append(_diagnostic(
            "schema",
            "CONFIG_SCHEMA_INVALID",
            list(error.absolute_path),
            f"schema constraint {error.validator!r} failed",
        ))
    diagnostics.extend(_semantic_diagnostics(document, host_allow_no_policy))
    return sorted(
        diagnostics,
        key=lambda item: (STAGE_ORDER.get(item.stage, 9), item.path, item.code),
    )


def validate_file(path: str | Path, *, host_allow_no_policy: bool = False) -> list[Diagnostic]:
    try:
        document = load_document(path)
    except ConfigParseError as error:
        return [Diagnostic("parse", error.code, (), error.message)]
    return validate(document, host_allow_no_policy=host_allow_no_policy)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("file")
    parser.add_argument(
        "--allow-no-policy",
        action="store_true",
        help="treat an explicit no-policy mode as permitted by the trusted host",
    )
    args = parser.parse_args(argv)
    diagnostics = validate_file(args.file, host_allow_no_policy=args.allow_no_policy)
    print(json.dumps(
        {"valid": not diagnostics, "diagnostics": [item.as_dict() for item in diagnostics]},
        indent=2,
        sort_keys=True,
    ))
    return 0 if not diagnostics else 1


if __name__ == "__main__":
    raise SystemExit(main())
