from __future__ import annotations

import contextlib
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from scripts.ci import ci_changes, evaluate_pr_gate as gate

ROOT = Path(__file__).resolve().parents[2]


def routing_for(files, event="pull_request"):
    return ci_changes.classify(files, event=event, ref_type="branch", workflow_file=".github/workflows/pr-gate.yml")


def results_for(required, conclusion="success"):
    return {key: conclusion for key in required}


class EvaluatePrGateTests(unittest.TestCase):
    def test_docs_and_metadata_only_require_no_runtime_jobs(self):
        cases = [
            ["docs/getting-started/index.md"],
            ["README.md"],
            ["docs/releases/2.26.0.md", "README.md"],
            ["spec/languages.md", "spec/implementation-bindings.json", "language/registry-metadata.json"],
            ["spec/published-package-bindings.json"],
            ["language/php/README.md", "scripts/discovery/docs_hooks.py"],
        ]
        for files in cases:
            with self.subTest(files=files):
                values = routing_for(files)
                report = gate.evaluate_gate(values, results_for(["changes", "docs-build"]))
                self.assertTrue(report["ok"], report)
                self.assertEqual(report["required"], ["changes", "docs-build"])
                self.assertEqual(report["failures"], [])

    def test_single_language_selects_only_its_own_runtime(self):
        cases = [
            (["language/python/praxo/agent.py"], ["changes", "docs-build", "python-runtime"]),
            (["language/typescript/src/index.ts"], ["changes", "docs-build", "typescript-runtime"]),
            (["language/java/src/main/java/Agent.java"], ["changes", "docs-build", "java-runtime"]),
            (["language/go/pkg/agent/agent.go"], ["changes", "docs-build", "core-runtime"]),
            (["spec/parity.md"], ["changes", "docs-build", "core-runtime"]),
            (["language/rust/src/agent.rs"], ["changes", "docs-build"]),
        ]
        for files, expected in cases:
            with self.subTest(files=files):
                self.assertEqual(gate.required_jobs_for_routing(routing_for(files)), expected)

    def test_shared_contract_selects_all_core_runtimes(self):
        for files in (["spec/vectors/agent.json"], ["spec/wire.md"], ["spec/contract-versions.json"]):
            with self.subTest(files=files):
                values = routing_for(files)
                required = gate.required_jobs_for_routing(values)
                self.assertEqual(required, [
                    "changes", "docs-build", "core-runtime",
                    "python-runtime", "typescript-runtime", "java-runtime",
                ])

    def test_boolean_and_native_routing_values_are_accepted(self):
        routing = {"full": True, "core": True, "docs": True, "languages": ["python"]}
        self.assertEqual(gate.required_jobs_for_routing(routing), [
            "changes", "docs-build", "core-runtime", "python-runtime",
            "typescript-runtime", "java-runtime",
        ])

    def test_selected_jobs_pass_only_on_success(self):
        values = routing_for(["spec/vectors/toolcall.json"])
        required = gate.required_jobs_for_routing(values)
        passing = results_for(required)
        self.assertTrue(gate.evaluate_gate(values, passing)["ok"])
        for conclusion in ("skipped", "cancelled", "failure", "timed_out", "neutral", "queued"):
            for job in required:
                with self.subTest(job=job, conclusion=conclusion):
                    results = dict(passing, **{job: conclusion})
                    report = gate.evaluate_gate(values, results)
                    self.assertFalse(report["ok"])
                    self.assertEqual(len(report["failures"]), 1)
                    self.assertIn(job, report["failures"][0])
                    self.assertIn(conclusion, report["failures"][0])
                    if conclusion == "skipped":
                        self.assertIn("skipped is not runtime acceptance", report["failures"][0])

    def test_missing_selected_job_results_fail_closed(self):
        values = routing_for(["language/python/praxo/agent.py"])
        report = gate.evaluate_gate(values, {"changes": "success"})
        self.assertFalse(report["ok"])
        joined = "\n".join(report["failures"])
        self.assertIn("docs-build: missing result", joined)
        self.assertIn("python-runtime: missing result", joined)

    def test_github_needs_shape_supports_result_objects(self):
        needs = {
            "changes": {"result": "success", "outputs": routing_for(["language/java/src/main/java/Agent.java"])},
            "docs-build": {"result": "success", "outputs": {}},
            "java-runtime": {"result": "success"},
            "python-runtime": {"result": "skipped"},
        }
        report = gate.evaluate_gate(needs=needs)
        self.assertTrue(report["ok"], report)
        self.assertEqual(report["required"], ["changes", "docs-build", "java-runtime"])

        needs["java-runtime"]["result"] = "skipped"
        report = gate.evaluate_gate(needs=needs)
        self.assertFalse(report["ok"])
        self.assertIn("java-runtime", report["failures"][0])

        needs["java-runtime"] = {}
        report = gate.evaluate_gate(needs=needs)
        self.assertFalse(report["ok"])
        self.assertIn("missing result", report["failures"][0])

    def test_unselected_jobs_ignore_skips_and_absence_but_block_on_failure(self):
        values = routing_for(["docs/index.md"])
        base = results_for(["changes", "docs-build"])
        for unselected in ({"python-runtime": "skipped"}, {"core-runtime": "cancelled"},
                           {"python-runtime": "neutral"}, {}, {"java-runtime": None}):
            with self.subTest(unselected=unselected):
                report = gate.evaluate_gate(values, {**base, **unselected})
                self.assertTrue(report["ok"], report)

        report = gate.evaluate_gate(values, {**base, "python-runtime": "failure"})
        self.assertFalse(report["ok"])
        self.assertIn("python-runtime: unselected job reported 'failure'", report["failures"][0])

    def test_invalid_routing_or_results_fail_closed(self):
        for bad_routing in (None, {}, {"full": "false"}, {"full": "false", "core": "false", "languages": "oops"},
                            {"full": "maybe", "core": "false", "languages": "[not-json"}, []):
            with self.subTest(bad_routing=bad_routing):
                report = gate.evaluate_gate(bad_routing, results_for(["changes", "docs-build"]))
                self.assertFalse(report["ok"])
                self.assertTrue(report["failures"])
        report = gate.evaluate_gate(routing_for([]), None)
        self.assertFalse(report["ok"])

    def test_extra_required_jobs_are_enforced(self):
        report = gate.evaluate_gate(routing_for(["README.md"]), results_for(["changes", "docs-build"]),
                                    extra_required=["extra-runtime"])
        self.assertFalse(report["ok"])
        report = gate.evaluate_gate(
            routing_for(["README.md"]),
            {**results_for(["changes", "docs-build"]), "extra-runtime": "success"},
            extra_required=["extra-runtime"],
        )
        self.assertTrue(report["ok"], report)

    def test_files_input_classifies_without_explicit_routing(self):
        report = gate.evaluate_gate(files=["language/typescript/src/index.ts"], job_results={
            "changes": "success", "docs-build": "success", "typescript-runtime": "success",
        })
        self.assertTrue(report["ok"], report)

    def test_cli_inline_file_and_env_inputs(self):
        values = routing_for(["language/python/praxo/agent.py"])
        required = gate.required_jobs_for_routing(values)
        needs = {"changes": {"result": "success", "outputs": values}}
        for job in required:
            if job != "changes":
                needs[job] = {"result": "success"}
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(gate.main(["--needs-json", json.dumps(needs)]), 0)
            self.assertEqual(gate.main(["--routing-json", json.dumps(values),
                                       "--job-results", json.dumps({j: "success" for j in required})]), 0)

        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "needs.json"
            path.write_text(json.dumps(needs), encoding="utf-8")
            stdout = io.StringIO()
            with contextlib.redirect_stdout(stdout):
                self.assertEqual(gate.main([f"--needs-json=@{path}", "--output", str(Path(temp) / "out.json")]), 0)
            saved = json.loads((Path(temp) / "out.json").read_text(encoding="utf-8"))
            self.assertTrue(saved["ok"])
            self.assertTrue(json.loads(stdout.getvalue())["ok"])

        needs["python-runtime"] = {"result": "skipped"}
        stdout, stderr = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            with patch.dict(os.environ, {"NEEDS_JSON": json.dumps(needs)}, clear=True):
                code = gate.main([])
        self.assertEqual(code, 1)
        self.assertFalse(json.loads(stdout.getvalue())["ok"])
        self.assertIn("::error::", stderr.getvalue())
        self.assertIn("python-runtime", stderr.getvalue())

    def test_cli_malformed_json_and_subprocess_exit_codes(self):
        stdout = io.StringIO()
        with contextlib.redirect_stdout(stdout):
            code = gate.main(["--needs-json", "{broken"])
        self.assertEqual(code, 1)
        self.assertIn("input error", json.loads(stdout.getvalue())["failures"][0])

        values = routing_for([])
        needs = {"changes": {"result": "success", "outputs": values},
                 "docs-build": {"result": "success"}}
        env = dict(os.environ, PYTHONPATH=str(ROOT))
        ok = subprocess.run(
            [sys.executable, "-m", "scripts.ci.evaluate_pr_gate", "--needs-json", json.dumps(needs)],
            cwd=ROOT, env=env, text=True, capture_output=True, stdin=subprocess.DEVNULL, timeout=30,
        )
        self.assertEqual(ok.returncode, 0, ok.stderr)
        self.assertTrue(json.loads(ok.stdout)["ok"])

        needs["docs-build"]["result"] = "skipped"
        bad = subprocess.run(
            [sys.executable, "-m", "scripts.ci.evaluate_pr_gate", "--needs-json", json.dumps(needs)],
            cwd=ROOT, env=env, text=True, capture_output=True, stdin=subprocess.DEVNULL, timeout=30,
        )
        self.assertEqual(bad.returncode, 1, bad.stdout)
        self.assertFalse(json.loads(bad.stdout)["ok"])


if __name__ == "__main__":
    unittest.main()
