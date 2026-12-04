from copy import deepcopy
import json
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[2]
CATEGORIES = set("configuration governance model tool resource transport lifecycle internal".split())
OPERATIONS = set("""run.validate run.execute policy.authorize tool.authorize approval.decide
model.generate model.stream tool.resolve tool.validate tool.invoke tool.result context.prepare
subagent.update evaluation.grade middleware.invoke hook.invoke sink.emit stream.deliver
run.cleanup checkpoint.decode checkpoint.store http.read plugin.validate plugin.transition
plugin.drain plugin.release mcp.call""".split())
BOUNDARIES = dict(
    (name, (code, operation)) for name, code, operation in (
        line.split() for line in """
missing-model AGENT_MODEL_REQUIRED run.validate
missing-policy AGENT_POLICY_REQUIRED run.validate
omitted-scope AGENT_TOOL_SCOPE_REQUIRED run.validate
invalid-options AGENT_INVALID_OPTIONS run.validate
policy-denial AGENT_POLICY_DENIED policy.authorize
policy-failure AGENT_POLICY_FAILED policy.authorize
out-of-scope AGENT_TOOL_NOT_ALLOWED tool.authorize
approval-denial AGENT_APPROVAL_DENIED approval.decide
approval-handler-missing AGENT_INTERRUPT_UNHANDLED approval.decide
approval-invalid AGENT_INTERRUPT_DECISION_INVALID approval.decide
model-failure AGENT_MODEL_FAILED model.generate
model-invalid-response MODEL_RESPONSE model.generate
model-unsupported MODEL_OPERATION_UNSUPPORTED model.stream
tool-missing TOOL_NOT_FOUND tool.resolve
tool-invalid-arguments TOOL_ARGUMENTS_INVALID tool.validate
tool-failure TOOL_INVOCATION_FAILED tool.invoke
tool-result-failure TOOL_RESULT tool.result
step-limit AGENT_MAX_STEPS run.execute
token-limit AGENT_MAX_TOKENS run.execute
context-limit AGENT_CONTEXT_BUDGET context.prepare
model-call-limit AGENT_MODEL_CALL_LIMIT model.generate
tool-call-limit AGENT_TOOL_CALL_LIMIT tool.invoke
cancel AGENT_CANCELLED run.execute
abort AGENT_ABORTED run.execute
deadline AGENT_DEADLINE_EXCEEDED run.execute
middleware-failure MIDDLEWARE_FAILED middleware.invoke
hook-failure HOOK_FAILED hook.invoke
sink-failure SINK_DELIVERY_FAILED sink.emit
provider-stream-failure MODEL_STREAM model.stream
stream-delivery-failure STREAM_DELIVERY_FAILED stream.deliver
cleanup-failure EXECUTION_CLEANUP_FAILED run.cleanup
internal-failure EXECUTION_INTERNAL run.execute
""".strip().splitlines()
    )
)
NEW_CODES = set("""AGENT_MODEL_REQUIRED AGENT_POLICY_REQUIRED AGENT_TOOL_SCOPE_REQUIRED
AGENT_POLICY_FAILED AGENT_MODEL_FAILED MODEL_OPERATION_UNSUPPORTED TOOL_ARGUMENTS_INVALID
TOOL_INVOCATION_FAILED AGENT_DEADLINE_EXCEEDED MIDDLEWARE_FAILED HOOK_FAILED
SINK_DELIVERY_FAILED STREAM_DELIVERY_FAILED EXECUTION_CLEANUP_FAILED EXECUTION_INTERNAL""".split())


def validate_catalog(catalog, active):
    errors = []
    if catalog.get("status") != "proposed" or catalog.get("baseSpecVersion") != "0.2.0":
        errors.append("proposal status/base version")
    for field, allowed in (("categories", CATEGORIES), ("operations", OPERATIONS)):
        values = catalog[field]
        if len(values) != len(set(values)) or set(values) != allowed:
            errors.append(f"duplicate/unknown {field}")
    rows = catalog["codes"]
    codes = {row["code"]: row for row in rows}
    if len(codes) != len(rows):
        errors.append("duplicate code")
    for row in rows:
        if not re.fullmatch(r"[A-Z][A-Z0-9_]*", row["code"]) or not row["meaning"]:
            errors.append("invalid code/meaning")
        if row["category"] not in CATEGORIES:
            errors.append("unknown category")
        operations = row["operations"]
        if not operations or len(operations) != len(set(operations)) or not set(operations) <= OPERATIONS:
            errors.append("duplicate/unknown code operations")
        if row["origin"] not in {"active-sentinel", "existing-sdk", "new-candidate"}:
            errors.append("unknown origin")
    sentinels = {row["code"] for row in active["sentinels"]}
    if {row["code"] for row in rows if row["origin"] == "active-sentinel"} != sentinels:
        errors.append("active sentinel preservation")
    if {row["code"] for row in rows if row["origin"] == "new-candidate"} != NEW_CODES:
        errors.append("limited new codes")
    if set(codes) & set(active["pluginCallErrorCodes"]):
        errors.append("plugin envelope namespace")
    mappings = set()
    targets = set()
    for mapping in catalog["sdkMappings"]:
        source, target = mapping["source"], mapping["target"]
        if target not in codes:
            errors.append("unknown mapping target")
        elif codes[target]["origin"] != "existing-sdk" or source != target:
            errors.append("SDK identity changed")
        targets.add(target)
        if not mapping["sdks"]:
            errors.append("empty SDK mapping")
        for sdk in mapping["sdks"]:
            key = (sdk, source)
            if key in mappings:
                errors.append("duplicate SDK mapping")
            if sdk not in {"python", "typescript", "java", "rust"}:
                errors.append("unknown SDK")
            mappings.add(key)
    if targets != {row["code"] for row in rows if row["origin"] == "existing-sdk"}:
        errors.append("incomplete SDK mappings")
    if ("rust", "AGENT_ABORTED") not in mappings:
        errors.append("missing Rust abort mapping")
    boundaries = {}
    for row in catalog["boundaries"]:
        name, code, operation = row["boundary"], row["code"], row["operation"]
        if name in boundaries:
            errors.append("duplicate boundary")
        boundaries[name] = (code, operation)
        if code not in codes or operation not in OPERATIONS:
            errors.append("unknown boundary target/operation")
        elif operation not in codes[code]["operations"]:
            errors.append("incompatible boundary operation")
    if boundaries != BOUNDARIES:
        errors.append("incomplete minimal boundaries")
    if set(catalog["causeRules"]) != {
        "known", "unclassified", "nativeCancellation", "nativeDeadline",
        "precedence", "unknownRemote", "effects",
    } or not all(catalog["causeRules"].values()):
        errors.append("incomplete cause rules")
    projection = catalog["projection"]
    for field in ("defaultFields", "metricLabels"):
        if projection[field] != ["code", "category", "operation"]:
            errors.append("unsafe projection")
    if set(projection["localOnly"]) != {
        "cause", "stack", "message", "details", "arguments", "credentials", "providerBody", "remoteCode",
    }:
        errors.append("unsafe diagnostics")
    text = json.dumps(catalog)
    if re.search(r"(?i)(?:api[_-]?key|password|secret|authorization)\s*[=:]\s*\S+|"
                 r"Bearer\s+[A-Za-z0-9._-]+|-----BEGIN [A-Z ]*PRIVATE KEY-----|"
                 r"[\w.-]+@[\w.-]+|https?://[^\s\"]+|[\w-]+\.internal\b", text):
        errors.append("secret/private endpoint")
    return errors


class ExecutionErrorCatalogTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = json.loads((ROOT / "spec/proposals/execution-errors.json").read_text(encoding="utf-8"))
        cls.active = json.loads((ROOT / "spec/wire/errors.json").read_text(encoding="utf-8"))

    def test_real_catalog(self):
        self.assertEqual(validate_catalog(self.catalog, self.active), [])

    def test_mapping_evidence_exists_in_actual_sdk_sources(self):
        sources = {}
        for sdk, paths in self.catalog["evidence"].items():
            if sdk == "active":
                self.assertTrue((ROOT / paths).is_file())
            else:
                sources[sdk] = "\n".join((ROOT / path).read_text(encoding="utf-8") for path in paths)
        for mapping in self.catalog["sdkMappings"]:
            for sdk in mapping["sdks"]:
                with self.subTest(sdk=sdk, code=mapping["source"]):
                    self.assertIn('"' + mapping["source"] + '"', sources[sdk])

    def test_malformed_copies(self):
        mutations = {
            "active sentinel preservation": lambda c: c["codes"].pop(0),
            "duplicate code": lambda c: c["codes"].append(deepcopy(c["codes"][0])),
            "unknown category": lambda c: c["codes"][0].update(category="unknown"),
            "duplicate/unknown categories": lambda c: c["categories"].append("unknown"),
            "duplicate/unknown operations": lambda c: c["operations"].append(c["operations"][0]),
            "duplicate/unknown code operations": lambda c: c["codes"][0]["operations"].append("unknown"),
            "unknown mapping target": lambda c: c["sdkMappings"][0].update(target="UNKNOWN"),
            "SDK identity changed": lambda c: c["sdkMappings"][1].update(target="AGENT_CANCELLED"),
            "duplicate SDK mapping": lambda c: c["sdkMappings"].append(deepcopy(c["sdkMappings"][0])),
            "unknown SDK": lambda c: c["sdkMappings"][0]["sdks"].append("unknown"),
            "incomplete SDK mappings": lambda c: c["sdkMappings"].pop(),
            "missing Rust abort mapping": lambda c: c["sdkMappings"][1]["sdks"].remove("rust"),
            "duplicate boundary": lambda c: c["boundaries"].append(deepcopy(c["boundaries"][0])),
            "unknown boundary target/operation": lambda c: c["boundaries"][0].update(operation="unknown"),
            "incompatible boundary operation": lambda c: c["boundaries"][0].update(operation="sink.emit"),
            "incomplete minimal boundaries": lambda c: c["boundaries"].pop(),
            "limited new codes": lambda c: c["codes"][-1].update(origin="existing-sdk"),
            "proposal status/base version": lambda c: c.update(status="active"),
            "incomplete cause rules": lambda c: c["causeRules"].pop("nativeDeadline"),
            "unsafe projection": lambda c: c["projection"]["defaultFields"].append("cause"),
            "unsafe diagnostics": lambda c: c["projection"]["localOnly"].remove("credentials"),
            "secret/private endpoint": lambda c: c.update(example="password=" + "synthetic-test-only"),
        }
        for expected, mutate in mutations.items():
            with self.subTest(expected=expected):
                catalog = deepcopy(self.catalog)
                mutate(catalog)
                self.assertIn(expected, validate_catalog(catalog, self.active))

    def test_every_minimal_boundary_is_required(self):
        for index, row in enumerate(self.catalog["boundaries"]):
            with self.subTest(boundary=row["boundary"]):
                catalog = deepcopy(self.catalog)
                catalog["boundaries"].pop(index)
                self.assertIn("incomplete minimal boundaries", validate_catalog(catalog, self.active))


if __name__ == "__main__":
    unittest.main()
