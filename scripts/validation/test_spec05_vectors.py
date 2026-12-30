from __future__ import annotations

import contextlib
import copy
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from scripts.validation import spec05_runner as runner

ROOT = Path(__file__).resolve().parents[2]
PROPOSAL = ROOT / "spec/proposals/0.5.0"


class Spec05VectorTests(unittest.TestCase):
    def setUp(self):
        self.fixtures = {
            path.name: json.loads(path.read_text(encoding="utf-8"))
            for path in runner.fixture_paths(PROPOSAL)
        }

    def test_proposal_vectors_pass_and_cover_required_operations(self):
        self.assertEqual(set(self.fixtures), {"correlation.json", "propagation.json", "mapping.json"})
        total = runner.run_directory(PROPOSAL)
        self.assertEqual(total, sum(len(item["cases"]) for item in self.fixtures.values()))
        self.assertGreaterEqual(total, 50)
        ops = {
            case["op"]
            for fixture in self.fixtures.values()
            for case in fixture["cases"]
        }
        required = {
            "validate", "start_run", "start_action", "start_attempt", "authorize_retry",
            "resume_run", "add_causal_link", "resolve_context", "project",
            "validate_traceparent", "validate_tracestate", "encode_observation",
            "decode_observation", "encode_envelope", "decode_envelope", "encode_worker",
            "decode_worker", "encode_mcp_meta", "decode_mcp_meta",
            "adopt_worker_context", "adopt_mcp_context",
            "map_ref", "map_nomivela_evidence", "map_eidovela_context",
            "map_symbivela_record", "map_rheovela_record", "map_aegivela_record",
            "map_harmovela_envelope", "map_ontovela_assertion", "map_ontovela_effect",
            "map_kelivela_record",
        }
        self.assertTrue(required <= ops, sorted(required - ops))

    def test_failure_vectors_use_frozen_error_codes_and_unique_ids(self):
        codes = {entry["code"] for entry in runner.types.PROFILE["errors"].values()}
        for name, fixture in self.fixtures.items():
            with self.subTest(fixture=name):
                self.assertEqual(fixture["specVersion"], "0.5.0")
                ids = [case["id"] for case in fixture["cases"]]
                self.assertEqual(len(ids), len(set(ids)))
                for case in fixture["cases"]:
                    if not case["expect"]["ok"]:
                        self.assertIn(case["expect"]["code"], codes)

    def test_mapping_vectors_cover_all_products(self):
        text = json.dumps(self.fixtures["mapping.json"])
        for product in (
            "nomivela", "eidovela", "symbivela", "rheovela",
            "aegivela", "harmovela", "kelivela", "ontovela",
        ):
            self.assertIn(f'"{product}"', text)
        self.assertIn("tenantId", text)
        self.assertIn("observed", text)

    def test_runner_negative_self_checks_reject_mutated_expectations(self):
        fixture = copy.deepcopy(self.fixtures["correlation.json"])
        fixture["cases"][0]["expect"]["result"]["runId"] = "run-wrong"
        with self.assertRaisesRegex(AssertionError, "expected"):
            runner.run_fixture(fixture, "mutated")

        fixture = copy.deepcopy(self.fixtures["propagation.json"])
        fixture["cases"][0]["expect"] = {"ok": False, "code": "AGENT_CORRELATION_INVALID"}
        with self.assertRaisesRegex(AssertionError, "expected"):
            runner.run_fixture(fixture, "wrong-ok")

        fixture = copy.deepcopy(self.fixtures["mapping.json"])
        fixture["cases"][0]["expect"] = {"ok": True}
        with self.assertRaisesRegex(ValueError, "success expect"):
            runner.run_fixture(fixture, "missing-result")

    def test_runner_rejects_malformed_inputs(self):
        fixture = copy.deepcopy(self.fixtures["correlation.json"])
        fixture["cases"].append(copy.deepcopy(fixture["cases"][0]))
        with self.assertRaisesRegex(ValueError, "duplicate case id"):
            runner.run_fixture(fixture, "duplicate")

        fixture = copy.deepcopy(self.fixtures["correlation.json"])
        fixture["specVersion"] = "0.4.0"
        with self.assertRaisesRegex(ValueError, "specVersion"):
            runner.run_fixture(fixture, "version")

        fixture = copy.deepcopy(self.fixtures["correlation.json"])
        fixture["cases"][0].pop("expect")
        with self.assertRaisesRegex(ValueError, "expect.ok"):
            runner.run_fixture(fixture, "missing-expect")

        fixture = copy.deepcopy(self.fixtures["correlation.json"])
        fixture["cases"][0]["expect"] = {"ok": False, "code": ""}
        with self.assertRaisesRegex(ValueError, "failure expect"):
            runner.run_fixture(fixture, "bad-code")

        with self.assertRaisesRegex(ValueError, "must not be empty"):
            runner.run_fixture({"specVersion": "0.5.0", "cases": []}, "empty")

        with self.assertRaisesRegex(ValueError, "fixture root"):
            runner.run_fixture([], "root")

    def test_unknown_operation_is_rejected_not_silently_passed(self):
        fixture = {
            "specVersion": "0.5.0",
            "cases": [{
                "id": "unknown-op",
                "op": "not-a-real-op",
                "input": {},
                "expect": {"ok": True, "result": None},
            }],
        }
        with self.assertRaisesRegex(ValueError, "unknown vector op"):
            runner.run_fixture(fixture, "unknown")

    def test_cli_runs_files_and_reports_failures(self):
        stdout = io.StringIO()
        with contextlib.redirect_stdout(stdout):
            self.assertEqual(runner.main([str(PROPOSAL / "correlation.json")]), 0)
        self.assertIn("0.5.0 vectors passed", stdout.getvalue())

        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "bad.json"
            path.write_text("{bad", encoding="utf-8")
            stderr = io.StringIO()
            with contextlib.redirect_stderr(stderr):
                self.assertEqual(runner.main([str(path)]), 1)
            self.assertIn("vector failure", stderr.getvalue())

        result = subprocess.run(
            [sys.executable, "-m", "scripts.validation.spec05_runner"],
            cwd=ROOT, capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=60,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("0.5.0 vectors passed", result.stdout)

    def test_default_directory_prefers_contract_when_present(self):
        self.assertEqual(runner.default_directory(), PROPOSAL)


if __name__ == "__main__":
    unittest.main()
