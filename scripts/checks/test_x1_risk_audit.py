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


if __name__ == "__main__":
    unittest.main()
