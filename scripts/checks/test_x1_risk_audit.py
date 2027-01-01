import contextlib
import io
import json
import tempfile
import unittest
from pathlib import Path

from scripts.checks import x1_risk_audit as audit


class X1RiskAuditTests(unittest.TestCase):
    def test_matrix_shape_and_render(self):
        report = audit.audit(audit.ROOT, ["go"])
        self.assertEqual(report["schema"], 1)
        self.assertEqual(report["probe"], "x1_risk_audit")
        self.assertEqual(report["mode"], "static_repository_scan")
        self.assertEqual(report["runtime_verification"], "not_run")
        self.assertEqual(report["languages"], ["go"])
        self.assertEqual(report["classes"], list(audit.CLASSES))
        self.assertEqual(report["summary"]["cells"], len(audit.CLASSES))
        rendered = audit.render_text(report)
        self.assertIn("X1 risk audit (static)", rendered)
        self.assertIn("go", rendered)
        for cls in audit.CLASSES:
            self.assertIn(cls, report["matrix"]["go"])
            self.assertIn(report["matrix"]["go"][cls]["status"], {"PASS", "FAIL", "UNVERIFIED"})
        self.assertEqual(report["summary"]["confirmed_findings"], 0)

    def test_truthiness_finding_is_confirmed(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "language" / "python" / "praxo" / "agent.py"
            source.parent.mkdir(parents=True)
            source.write_text('result = decision.get("allowed")\n', encoding="utf-8")
            report = audit.audit(root, ["python"])
            self.assertEqual(report["matrix"]["python"]["policy_hitl"]["status"], "FAIL")
            confirmed = [f for f in report["findings"] if f["severity"] == "confirmed" and f["class"] == "policy_hitl"]
            self.assertTrue(confirmed)
            self.assertEqual(confirmed[0]["path"], "language/python/praxo/agent.py")
            self.assertEqual(confirmed[0]["line"], 1)

    def test_cli_fail_on_fail_and_json_output(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "language" / "python" / "praxo" / "agent.py"
            source.parent.mkdir(parents=True)
            source.write_text('allowed = decision.get("allowed")\n', encoding="utf-8")
            output = root / "report.json"
            stdout = io.StringIO()
            with contextlib.redirect_stdout(stdout):
                code = audit.main([
                    "--root", str(root), "--languages", "python",
                    "--format", "json", "--output", str(output), "--fail-on-fail",
                ])
            self.assertEqual(code, 1)
            parsed = json.loads(output.read_text(encoding="utf-8"))
            self.assertEqual(parsed["summary"]["languages"], 1)
            self.assertGreaterEqual(parsed["summary"]["confirmed_findings"], 1)
            self.assertIn("x1_risk_audit", stdout.getvalue())

    def test_language_and_class_constants_cover_core_matrix(self):
        self.assertEqual(len(audit.LANGUAGES), 31)
        self.assertEqual(len(set(audit.LANGUAGES)), 31)
        self.assertEqual(len(audit.CLASSES), 6)
        self.assertIn("go", audit.LANGUAGES)
        self.assertIn("cobol", audit.LANGUAGES)
        self.assertIn("policy_hitl", audit.CLASSES)
        self.assertIn("artifact_ci_license", audit.CLASSES)

    def test_risky_network_and_read_patterns_fail(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "language" / "python" / "praxo" / "adapter.py"
            source.parent.mkdir(parents=True)
            source.write_text("response.read()\nctx = ssl._create_unverified_context()\n", encoding="utf-8")
            report = audit.audit(root, ["python"])
            self.assertEqual(report["matrix"]["python"]["path_ssrf_leak"]["status"], "FAIL")
            confirmed = [f for f in report["findings"] if f["severity"] == "confirmed" and f["class"] == "path_ssrf_leak"]
            self.assertTrue(any("TLS certificate verification disabled" in f["message"] for f in confirmed))
            self.assertTrue(any("unbounded HTTP response read site" in f["message"] for f in confirmed))

    def test_missing_manifest_file_and_forbidden_license_fail(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            manifest = root / "language" / "typescript" / "package.json"
            manifest.parent.mkdir(parents=True)
            manifest.write_text(json.dumps({"files": ["missing.js"], "license": "AGPL-3.0"}), encoding="utf-8")
            report = audit.audit(root, ["typescript"])
            self.assertEqual(report["matrix"]["typescript"]["artifact_ci_license"]["status"], "FAIL")
            rules = {r["id"]: r["status"] for r in report["matrix"]["typescript"]["artifact_ci_license"]["rules"]}
            self.assertEqual(rules["artifact.manifest_paths"], "FAIL")
            self.assertEqual(rules["artifact.license_declaration"], "FAIL")
            confirmed = [f for f in report["findings"] if f["severity"] == "confirmed"]
            self.assertTrue(any(f["path"] == "language/typescript/package.json" for f in confirmed))

    def test_missing_required_runtime_manifest_fails(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "language" / "go" / "pkg" / "agent" / "agent.go"
            source.parent.mkdir(parents=True)
            source.write_text("package agent\n", encoding="utf-8")
            report = audit.audit(root, ["go"])
            rules = {r["id"]: r["status"] for r in report["matrix"]["go"]["artifact_ci_license"]["rules"]}
            self.assertEqual(rules["artifact.runtime_files_secrets"], "FAIL")


if __name__ == "__main__":
    unittest.main()
