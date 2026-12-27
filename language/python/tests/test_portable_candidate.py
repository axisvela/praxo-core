from __future__ import annotations

import copy
import hashlib
import json
import unittest

from praxo.contract04 import Bindings as CandidateBindings, MCPPlan, load as load_candidate
from praxo.agent import Session
from praxo.portable_config import MCPServerBinding, PortableConfigError, load_with_report
from tests.candidate_support import PROPOSAL, SPEC04, Model, Policy, Tool, definition, make_bindings


class PortableCandidateTests(unittest.IsolatedAsyncioTestCase):
    async def test_shared_eight_configuration_cases_use_native_assembly(self):
        fixture = json.loads((SPEC04 / "configuration.json").read_text(encoding="utf-8"))
        self.assertEqual(len(fixture["cases"]), 8)
        decisions = {
            "CONFIG_CONTRACT_UNSUPPORTED": "contract-denied",
            "CONFIG_CAPABILITY_UNSUPPORTED": "capability-denied",
            "CONFIG_BINDING_UNRESOLVED": "binding-denied",
            "CONFIG_SCHEMA_INVALID": "schema-denied",
        }
        for case in fixture["cases"]:
            with self.subTest(case=case["id"]):
                document = copy.deepcopy(fixture["document"])
                server = document["mcpServers"][0]
                if "required" in case:
                    server["required"] = case["required"]
                if "inlineCommand" in case:
                    server["command"] = case["inlineCommand"]
                base, model, _, factories = make_bindings(capabilities=case.get("hostCapabilities"))
                instance = copy.deepcopy(fixture["binding"])
                if case["bindings"] == "mismatched":
                    instance["id"] = "wrong.server.v1"
                elif case["bindings"] == "missing-capability":
                    instance["capabilities"] = ["tools.list"]
                elif case["bindings"] not in ("absent", "matching"):
                    self.fail("unhandled binding mode")
                if case["bindings"] != "absent":
                    base.mcp_servers = {instance["binding"]: MCPServerBinding(
                        instance["id"], instance["binding"], frozenset(instance["capabilities"]),
                    )}
                try:
                    raw = json.dumps(document).encode()
                    if case.get("installedContract") == "0.3.0":
                        created, report = load_with_report(raw, bindings=base)
                    else:
                        created, report = await load_candidate(raw, bindings=CandidateBindings(base))
                    actual = {"decision": "accepted", "skipped": report.skipped_mcp_servers}
                    self.assertEqual(model.calls, 0)
                    self.assertEqual((await created.run(Session(case["id"]), "run")).output, "done")
                    self.assertEqual(model.calls, 1)
                    self.assertEqual(await report.release(), [])
                except PortableConfigError as error:
                    self.assertEqual(model.calls, 0)
                    self.assertEqual(factories, [])
                    actual = {"decision": decisions[error.diagnostics[0].code], "skipped": []}
                self.assertEqual(actual, case["expect"])

    async def test_candidate_consumes_full_version_isolated_manifest(self):
        from praxo.portable_config import ExtensionPlan

        manifest = json.loads((SPEC04 / "config-manifest.json").read_text(encoding="utf-8"))
        self.assertEqual(manifest["targetSpecVersion"], "0.4.0")
        self.assertEqual(len(manifest["cases"]), 40)
        sources = {}
        for case in manifest["cases"]:
            sources[case["source"]] = sources.get(case["source"], 0) + 1
            with self.subTest(case=case["source"] + "/" + case["file"]):
                raw = (PROPOSAL / case["file"]).read_bytes().replace(
                    b'"contractVersion": "0.3.0"', b'"contractVersion": "0.4.0"'
                )
                try:
                    document = json.loads(raw)
                except Exception:
                    document = {}
                agent = document.get("agent", {}) if isinstance(document, dict) else {}
                requirements = agent.get("requirements") if isinstance(agent, dict) else None
                extensions = document.get("extensions", []) if isinstance(document, dict) else []

                class FullInstaller:
                    def plan(self, identifier, config):
                        return ExtensionPlan(identifier, "1.0.0", "sha256:fixture")

                    def verify(self, plan):
                        return True

                    def install(self, plan):
                        return plan.id

                    def activate(self, installed):
                        return None

                    def cleanup(self, installed):
                        return None

                base, _, _, _ = make_bindings(capabilities=requirements or None, installer=FullInstaller())
                if isinstance(agent, dict):
                    tool_names = {item["name"] for item in (agent.get("tools") or []) if isinstance(item, dict) and "name" in item}
                    if tool_names:
                        base.tool = lambda name, binding, known=tool_names: Tool(name) if name in known else (_ for _ in ()).throw(ValueError(name))
                    policy_binding = (agent.get("governance", {}).get("policy") or {}).get("binding")
                    if policy_binding:
                        base.policy = lambda binding: Policy()
                if isinstance(document, dict):
                    servers = document.get("mcpServers") or []
                    if isinstance(servers, list):
                        base.mcp_servers = {
                            s["binding"]: MCPServerBinding(s["id"], s["binding"], frozenset(s.get("capabilities") or []))
                            for s in servers if isinstance(s, dict) and "id" in s and "binding" in s
                        }
                created, report = None, None
                try:
                    created, report = await load_candidate(
                        raw, bindings=CandidateBindings(base),
                        allow_no_policy=case.get("hostAllowNoPolicy", False),
                    )
                    if not case["valid"]:
                        self.fail(f"invalid manifest case accepted: {case['file']}")
                    await report.release()
                except PortableConfigError as error:
                    if case["valid"]:
                        self.fail(f"valid manifest case rejected: {case['file']} {error.diagnostics}")
                    actual = {(item.stage, item.code) for item in error.diagnostics}
                    expected = {(item["stage"], item["code"]) for item in case["expect"]}
                    self.assertTrue(expected <= actual, (case["file"], expected, actual))
        self.assertEqual(sources, {"fixtures/manifest.json": 32, "fixtures/mcp-manifest.json": 6, "strict-numeric/manifest.json": 2})

    async def test_version_routes_remain_isolated(self):
        old = (PROPOSAL / "example.catalog-read.json").read_bytes()
        base, _, _, _ = make_bindings()
        load_with_report(old, bindings=base)
        with self.assertRaises(PortableConfigError) as raised:
            await load_candidate(old, bindings=CandidateBindings(base))
        self.assertEqual(raised.exception.diagnostics[0].code, "CONFIG_CONTRACT_UNSUPPORTED")
        with self.assertRaises(PortableConfigError) as raised:
            load_with_report(old.replace(b"0.3.0", b"0.4.0"), bindings=base)
        self.assertEqual(raised.exception.diagnostics[0].code, "CONFIG_CONTRACT_UNSUPPORTED")

    async def test_strict_numeric_manifest_rejects_before_host_resolution(self):
        fixture = json.loads((PROPOSAL / "strict-numeric/manifest.json").read_text(encoding="utf-8"))
        for case in fixture["cases"]:
            with self.subTest(file=case["file"]):
                base, _, _, factories = make_bindings()
                raw = (PROPOSAL / case["file"]).read_bytes().replace(b"0.3.0", b"0.4.0")
                with self.assertRaises(PortableConfigError) as raised:
                    await load_candidate(raw, bindings=CandidateBindings(base), allow_no_policy=case["allowNoPolicy"])
                self.assertEqual(factories, [])
                actual = {(item.stage, item.code) for item in raised.exception.diagnostics}
                self.assertTrue({(item["stage"], item["code"]) for item in case["expect"]} <= actual)

    async def test_optional_present_none_and_capability_mismatch_are_not_absence(self):
        document = json.loads(definition())
        document["mcpServers"][0]["required"] = False
        for instance in (None, MCPServerBinding("calendar.calendar-read.v1", "calendar.remote.v1", frozenset())):
            base, _, _, factories = make_bindings()
            base.mcp_servers = {"calendar.remote.v1": instance}
            with self.assertRaises(PortableConfigError) as raised:
                await load_candidate(json.dumps(document), bindings=CandidateBindings(base))
            self.assertEqual(raised.exception.diagnostics[0].code, "CONFIG_BINDING_UNRESOLVED")
            self.assertEqual(factories, [])

    async def test_real_agent_keeps_scope_policy_and_frozen_tool_identity(self):
        document = json.loads((PROPOSAL / "example.catalog-read.json").read_bytes())
        document["contractVersion"] = "0.4.0"
        raw = json.dumps(document).encode()
        for allowed in (True, False):
            source, original = Model("catalog.lookup"), Tool()
            base, _, _, _ = make_bindings(model=source, tool=original, policy=Policy(allowed))
            created, report = await load_candidate(raw, bindings=CandidateBindings(base))
            replacement = Tool()
            base.tool = lambda name, binding: replacement
            if allowed:
                self.assertEqual((await created.run(Session("allowed"), "read")).output, "done")
                self.assertEqual(len(original.calls), 1)
            else:
                with self.assertRaises(Exception):
                    await created.run(Session("denied"), "read")
                self.assertEqual(original.calls, [])
            self.assertEqual(replacement.calls, [])
            self.assertEqual(report.revision, hashlib.sha256(raw).hexdigest())
            await report.release()


if __name__ == "__main__":
    unittest.main()
