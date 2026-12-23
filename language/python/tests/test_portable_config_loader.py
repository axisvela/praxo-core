from __future__ import annotations

import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo.agent import Session
from praxo.errors import PolicyDeniedError
from praxo.model import Message, Response, ToolCall
from praxo.policy import Decision
from praxo.portable_config import (
    MAX_DEPTH,
    MAX_INPUT_BYTES,
    Bindings,
    ExtensionPlan,
    MCPServerBinding,
    PortableConfigError,
    load,
    load_with_report,
    validate,
    validate_file,
)

ROOT = Path(__file__).resolve().parents[3]
PROPOSAL = ROOT / "spec/proposals/portable-config"
MANIFEST = PROPOSAL / "fixtures/manifest.json"


def codes(diagnostics) -> set[tuple[str, str]]:
    return {(item.stage, item.code) for item in diagnostics}


class ScriptModel:
    def __init__(self, responses):
        self.responses = list(responses)

    async def generate(self, request):
        return self.responses.pop(0)


class RecordingTool:
    def __init__(self, name):
        self.name = name
        self.description = name
        self.calls = []

    async def invoke(self, arguments):
        self.calls.append(arguments)
        return {"ok": True}


class AllowPolicy:
    async def authorize(self, action):
        return Decision(True)


class DenyToolPolicy:
    async def authorize(self, action):
        return Decision(action.kind != "tool.invoke", "tool denied")


def content(text: str) -> Response:
    return Response(message=Message(role="assistant", content=text))


def tool_call(name: str) -> Response:
    return Response(
        message=Message(
            role="assistant",
            tool_calls=[ToolCall(id="c1", name=name, arguments={"value": "x"})],
        )
    )


def make_bindings(*, model, tools=None, policy=None, capabilities=(), extensions=None):
    tools = tools or {}

    def model_factory(adapter, name):
        return model

    def tool_factory(name, binding):
        if name not in tools:
            raise ValueError("unknown tool")
        return tools[name]

    return Bindings(
        model=model_factory,
        tool=tool_factory,
        policy=(lambda binding: policy) if policy is not None else None,
        capabilities=frozenset(capabilities),
        extensions=extensions or {},
    )


class RecordingInstaller:
    def __init__(self, supported, fail_install=None, fail_activate=None, cleanup_error=False):
        self.supported = set(supported)
        self.fail_install = fail_install
        self.fail_activate = fail_activate
        self.cleanup_error = cleanup_error
        self.events = []

    def plan(self, extension_id, config):
        self.events.append(("plan", extension_id))
        if extension_id not in self.supported:
            raise ValueError("unsupported")
        return ExtensionPlan(id=extension_id, version="1.0.0", digest="sha256:test")

    def install(self, plan):
        self.events.append(("install", plan.id))
        if plan.id == self.fail_install:
            raise ValueError("install failed")
        return plan.id

    def activate(self, installed):
        self.events.append(("activate", installed))
        if installed == self.fail_activate:
            raise ValueError("activate failed")

    def cleanup(self, installed):
        self.events.append(("cleanup", installed))
        if self.cleanup_error:
            raise ValueError("cleanup failed")
class PortableConfigLoaderTests(unittest.IsolatedAsyncioTestCase):
    def test_manifest_matches_package_validator(self):
        cases = json.loads(MANIFEST.read_text(encoding="utf-8"))["cases"]
        for case in cases:
            with self.subTest(file=case["file"]):
                diagnostics = validate_file(
                    PROPOSAL / case["file"],
                    allow_no_policy=case.get("hostAllowNoPolicy", False),
                )
                self.assertEqual(not diagnostics, case["valid"], diagnostics)
                for expected in case.get("expect", []):
                    self.assertIn((expected["stage"], expected["code"]), codes(diagnostics))

    def test_mcp_manifest_matches_package_validator(self):
        manifest = json.loads(
            (PROPOSAL / "fixtures/mcp-manifest.json").read_text(encoding="utf-8")
        )
        for case in manifest["cases"]:
            with self.subTest(file=case["file"]):
                diagnostics = validate_file(
                    PROPOSAL / case["file"],
                    allow_no_policy=case.get("hostAllowNoPolicy", False),
                )
                self.assertEqual(not diagnostics, case["valid"], diagnostics)
                for expected in case.get("expect", []):
                    self.assertIn((expected["stage"], expected["code"]), codes(diagnostics))

    def test_strict_numeric_profile(self):
        manifest = json.loads(
            (PROPOSAL / "strict-numeric/manifest.json").read_text(encoding="utf-8"))
        for case in manifest["cases"]:
            with self.subTest(file=case["file"]):
                diagnostics = validate_file(
                    PROPOSAL / case["file"],
                    allow_no_policy=case.get("allowNoPolicy", False),
                )
                found = codes(diagnostics)
                for expected in case["expect"]:
                    self.assertIn((expected["stage"], expected["code"]), found)

    async def test_load_executes_declared_tool_once(self):
        tool = RecordingTool("catalog.lookup")
        agent = load(
            (PROPOSAL / "example.catalog-read.json").read_bytes(),
            bindings=make_bindings(
                model=ScriptModel([tool_call("catalog.lookup"), content("done")]),
                tools={"catalog.lookup": tool},
                policy=AllowPolicy(),
                capabilities={"final-tool-reauthorization"},
            ),
        )
        result = await agent.run(Session(id="s"), "go")
        self.assertEqual(result.output, "done")
        self.assertEqual(len(tool.calls), 1)

    async def test_policy_denial_has_zero_effects(self):
        tool = RecordingTool("catalog.lookup")
        agent = load(
            (PROPOSAL / "example.catalog-read.json").read_bytes(),
            bindings=make_bindings(
                model=ScriptModel([tool_call("catalog.lookup"), content("done")]),
                tools={"catalog.lookup": tool},
                policy=DenyToolPolicy(),
                capabilities={"final-tool-reauthorization"},
            ),
        )
        with self.assertRaises(PolicyDeniedError):
            await agent.run(Session(id="s"), "go")
        self.assertEqual(tool.calls, [])

    def test_required_extension_rejected_without_binding(self):
        with self.assertRaises(PortableConfigError) as raised:
            load(
                (PROPOSAL / "valid/with-extensions.json").read_bytes(),
                bindings=make_bindings(
                    model=ScriptModel([content("done")]),
                    policy=AllowPolicy(),
                ),
            )
        self.assertIn("CONFIG_EXTENSION_UNSUPPORTED", {item.code for item in raised.exception.diagnostics})

    def test_optional_extension_is_skipped(self):
        _, report = load_with_report(
            (PROPOSAL / "valid/with-extensions.json").read_bytes(),
            bindings=make_bindings(
                model=ScriptModel([content("done")]),
                policy=AllowPolicy(),
                extensions={"middleware.pii-redaction.v1": lambda config: config},
            ),
        )
        self.assertEqual(report.extensions, ["middleware.pii-redaction.v1"])
        self.assertEqual(report.skipped_extensions, ["memory.vector.v1"])

    def test_required_extension_is_resolved(self):
        _, report = load_with_report(
            (PROPOSAL / "valid/with-extensions.json").read_bytes(),
            bindings=make_bindings(
                model=ScriptModel([content("done")]),
                policy=AllowPolicy(),
                extensions={
                    "middleware.pii-redaction.v1": lambda config: config,
                    "memory.vector.v1": lambda config: config,
                },
            ),
        )
        self.assertEqual(report.skipped_extensions, [])
        self.assertIn("memory.vector.v1", report.extensions)

    def test_unknown_contract_is_rejected(self):
        data = (PROPOSAL / "example.catalog-read.json").read_bytes().replace(b'"0.3.0"', b'"9.9.9"')
        with self.assertRaises(PortableConfigError) as raised:
            load(
                data,
                bindings=make_bindings(
                    model=ScriptModel([content("done")]),
                    tools={"catalog.lookup": RecordingTool("catalog.lookup")},
                    policy=AllowPolicy(),
                    capabilities={"final-tool-reauthorization"},
                ),
            )
        self.assertIn("CONFIG_CONTRACT_UNSUPPORTED", {item.code for item in raised.exception.diagnostics})

    def test_default_steps_respect_host_ceiling_without_binding(self):
        calls = []

        def model_factory(adapter, name):
            calls.append((adapter, name))
            return ScriptModel([content("done")])

        document = json.loads((PROPOSAL / "example.catalog-read.json").read_bytes())
        del document["agent"]["limits"]
        with self.assertRaises(PortableConfigError) as raised:
            load(
                json.dumps(document),
                bindings=Bindings(
                    model=model_factory,
                    tool=lambda name, binding: RecordingTool(name),
                    policy=lambda binding: AllowPolicy(),
                    capabilities=frozenset({"final-tool-reauthorization"}),
                ),
                max_steps_ceiling=4,
            )
        self.assertIn("CONFIG_LIMIT_EXCEEDS_CEILING", {item.code for item in raised.exception.diagnostics})
        self.assertEqual(calls, [])

    def test_model_hints_are_forwarded(self):
        seen = []

        def hinted(adapter, name, hints):
            seen.append((adapter, name, hints.base_url, hints.credential_env, hints.timeout_ms))
            return ScriptModel([content("done")])

        load(
            (PROPOSAL / "example.catalog-read.json").read_bytes(),
            bindings=Bindings(
                model=lambda adapter, name: ScriptModel([content("done")]),
                model_with_hints=hinted,
                tool=lambda name, binding: RecordingTool(name),
                policy=lambda binding: AllowPolicy(),
                capabilities=frozenset({"final-tool-reauthorization"}),
            ),
        )
        self.assertEqual(
            seen,
            [("openai-compatible", "example-model",
              "https://models.example.com/v1", "PRAXO_API_KEY", 30000)],
        )



    def test_extension_installer_order(self):
        installer = RecordingInstaller({"middleware.pii-redaction.v1", "memory.vector.v1"})
        _, report = load_with_report(
            (PROPOSAL / "valid/with-extensions.json").read_bytes(),
            bindings=Bindings(
                model=lambda adapter, name: ScriptModel([content("done")]),
                tool=lambda name, binding: RecordingTool(name),
                policy=lambda binding: AllowPolicy(),
                extension_installer=installer,
            ),
        )
        self.assertEqual(report.extensions, ["middleware.pii-redaction.v1", "memory.vector.v1"])
        self.assertEqual(installer.events, [
            ("plan", "middleware.pii-redaction.v1"),
            ("plan", "memory.vector.v1"),
            ("install", "middleware.pii-redaction.v1"),
            ("activate", "middleware.pii-redaction.v1"),
            ("install", "memory.vector.v1"),
            ("activate", "memory.vector.v1"),
        ])

    def test_failed_extension_runs_cleanup_without_replacing_error(self):
        for mode in ("install", "activate"):
            for cleanup_error in (False, True):
                with self.subTest(mode=mode, cleanup_error=cleanup_error):
                    installer = RecordingInstaller(
                        {"middleware.pii-redaction.v1", "memory.vector.v1"},
                        fail_install="memory.vector.v1" if mode == "install" else None,
                        fail_activate="memory.vector.v1" if mode == "activate" else None,
                        cleanup_error=cleanup_error,
                    )
                    with self.assertRaises(PortableConfigError) as raised:
                        load_with_report(
                            (PROPOSAL / "valid/with-extensions.json").read_bytes(),
                            bindings=Bindings(
                                model=lambda adapter, name: ScriptModel([content("done")]),
                                tool=lambda name, binding: RecordingTool(name),
                                policy=lambda binding: AllowPolicy(),
                                extension_installer=installer,
                            ),
                        )
                    self.assertIn("CONFIG_EXTENSION_UNRESOLVED",
                                  {item.code for item in raised.exception.diagnostics})
                    self.assertIn(("cleanup", "middleware.pii-redaction.v1"), installer.events)
                    if mode == "activate":
                        self.assertIn(("cleanup", "memory.vector.v1"), installer.events)

    def test_input_size_and_depth_are_bounded(self):
        too_large = b" " * (MAX_INPUT_BYTES + 1)
        self.assertIn("CONFIG_JSON_TOO_LARGE", {item.code for item in validate(too_large)})
        deep = ('{"agent":' + "[" * MAX_DEPTH + "]" * MAX_DEPTH + "}").encode()
        self.assertIn("CONFIG_JSON_TOO_DEEP", {item.code for item in validate(deep)})

    def test_missing_bindings_do_not_install_extensions(self):
        document = json.loads((PROPOSAL / "example.catalog-read.json").read_bytes())
        document["extensions"] = [{"id": "middleware.pii-redaction.v1"}]
        for missing in ("model", "tool", "policy"):
            with self.subTest(missing=missing):
                installer = RecordingInstaller({"middleware.pii-redaction.v1"})
                bindings = Bindings(
                    model=lambda adapter, name: ScriptModel([content("done")]),
                    tool=lambda name, binding: RecordingTool(name),
                    policy=lambda binding: AllowPolicy(),
                    capabilities=frozenset({"final-tool-reauthorization"}),
                    extension_installer=installer,
                )
                setattr(bindings, missing, lambda *args: None)
                with self.assertRaises(PortableConfigError) as raised:
                    load(json.dumps(document), bindings=bindings)
                self.assertIn("CONFIG_BINDING_UNRESOLVED", {d.code for d in raised.exception.diagnostics})
                self.assertFalse(any(event[0] in {"install", "activate"} for event in installer.events))

    def test_later_required_extension_rejects_before_extension_effects(self):
        document = json.loads((PROPOSAL / "valid/with-extensions.json").read_bytes())
        document["extensions"][1]["required"] = True
        for mode in ("installer", "resolver", "mismatched-plan"):
            with self.subTest(mode=mode):
                effects = []
                installer = RecordingInstaller({"middleware.pii-redaction.v1"})
                if mode == "mismatched-plan":
                    installer.plan = lambda extension_id, config: ExtensionPlan(
                        id=extension_id if extension_id == "middleware.pii-redaction.v1" else "wrong.id.v1")
                bindings = Bindings(
                    model=lambda adapter, name: ScriptModel([content("done")]),
                    tool=lambda name, binding: RecordingTool(name),
                    policy=lambda binding: AllowPolicy(),
                    extension_installer=installer if mode != "resolver" else None,
                    extensions={"middleware.pii-redaction.v1": lambda config: effects.append(config)},
                )
                with self.assertRaises(PortableConfigError):
                    load(json.dumps(document), bindings=bindings)
                self.assertEqual(effects, [])
                self.assertFalse(any(event[0] in {"install", "activate"} for event in installer.events))

    def test_mcp_server_declarations_and_binding_rejection(self):
        data = (PROPOSAL / "valid/with-mcp-servers.json").read_bytes()
        self.assertEqual(validate(data), [])
        with self.assertRaises(PortableConfigError) as raised:
            load(
                data,
                bindings=make_bindings(
                    model=ScriptModel([content("done")]),
                    tools={"catalog.lookup": RecordingTool("catalog.lookup")},
                    policy=AllowPolicy(),
                    capabilities={"final-tool-reauthorization"},
                ),
            )
        self.assertIn("CONFIG_BINDING_UNRESOLVED", {item.code for item in raised.exception.diagnostics})
        bound = make_bindings(
            model=ScriptModel([content("done")]),
            tools={"catalog.lookup": RecordingTool("catalog.lookup")},
            policy=AllowPolicy(),
            capabilities={"final-tool-reauthorization"},
        )
        bound = Bindings(
            model=bound.model,
            tool=bound.tool,
            policy=bound.policy,
            capabilities=bound.capabilities,
            mcp_servers={
                "calendar.remote.v1": MCPServerBinding(
                    id="calendar.calendar-read.v1",
                    binding="calendar.remote.v1",
                    capabilities=frozenset({"tools.list", "tools.call"}),
                )
            },
        )
        _, report = load_with_report(data, bindings=bound)
        self.assertEqual(report.mcp_servers, ["calendar.calendar-read.v1"])
        insufficient = Bindings(
            model=bound.model,
            tool=bound.tool,
            policy=bound.policy,
            capabilities=bound.capabilities,
            mcp_servers={
                "calendar.remote.v1": MCPServerBinding(
                    id="calendar.calendar-read.v1",
                    binding="calendar.remote.v1",
                    capabilities=frozenset({"tools.list"}),
                )
            },
        )
        with self.assertRaises(PortableConfigError) as raised:
            load_with_report(data, bindings=insufficient)
        self.assertIn("CONFIG_BINDING_UNRESOLVED", {item.code for item in raised.exception.diagnostics})
        optional = json.loads(data)
        optional["mcpServers"][0]["required"] = False
        _, optional_report = load_with_report(
            json.dumps(optional),
            bindings=make_bindings(
                model=ScriptModel([content("done")]),
                tools={"catalog.lookup": RecordingTool("catalog.lookup")},
                policy=AllowPolicy(),
                capabilities={"final-tool-reauthorization"},
            ),
        )
        self.assertEqual(optional_report.skipped_mcp_servers, ["calendar.calendar-read.v1"])
        self.assertEqual(optional_report.mcp_servers, [])
        document = json.loads(data)
        document["mcpServers"][0]["transport"] = "stdio"
        self.assertIn(("schema", "CONFIG_SCHEMA_INVALID"), codes(validate(json.dumps(document))))
        document = json.loads(data)
        document["mcpServers"][0]["binding"] = "https://example.test/mcp"
        self.assertIn(("semantics", "CONFIG_BINDING_INVALID"), codes(validate(json.dumps(document))))
        document = json.loads(data)
        document["mcpServers"].append(document["mcpServers"][0])
        self.assertIn(("semantics", "CONFIG_DUPLICATE_MCP_SERVER"), codes(validate(json.dumps(document))))
        document = json.loads(data)
        document["mcpServers"][0]["capabilities"] = ["tools.call"]
        self.assertEqual(validate(json.dumps(document)), [])

    def test_nested_nonfinite_numbers_reject_before_binding(self):
        document = json.loads((PROPOSAL / "valid/with-extensions.json").read_bytes())
        document["extensions"][0]["config"] = {"nested": [{"value": 1234567}]}
        for number in ("1e999", "-1e999", "NaN", "Infinity", "-Infinity"):
            with self.subTest(number=number):
                data = json.dumps(document).replace("1234567", number)
                self.assertEqual(codes(validate(data)), {("parse", "CONFIG_JSON_INVALID")})
                calls = []
                with self.assertRaises(PortableConfigError):
                    load(data, bindings=Bindings(
                        model=lambda *args: calls.append("model"), tool=lambda *args: calls.append("tool")))
                self.assertEqual(calls, [])
        self.assertEqual(validate(json.dumps(document).replace("1234567", "1e100")), [])


if __name__ == "__main__":
    unittest.main()
