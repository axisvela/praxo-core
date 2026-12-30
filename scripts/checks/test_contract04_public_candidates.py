import ast
import json
import re
from subprocess import CompletedProcess
import unittest

from scripts.checks.check_contract04_public_candidates import ROOT, checked_negative


class CandidateControlTests(unittest.TestCase):
    def test_candidate_documentation_does_not_select_runtime_portfolio(self):
        from scripts.ci.test_ci_changes import classify

        for name in ("language/typescript/docs/contract04.md", "language/python/docs/contract04.md"):
            values = classify([name])
            self.assertEqual(values["full"], "false")
            self.assertEqual(values["docs"], "true")
            self.assertEqual(values["core"], "false")
            self.assertEqual(values["languages"], "[]")

    def test_candidate_paths_select_owners_without_full_portfolio(self):
        from scripts.ci.test_ci_changes import classify

        for name in (
            "scripts/checks/check_contract04_public_candidates.py",
            "scripts/checks/test_contract04_public_candidates.py",
            "language/go/contract04/configuration.go",
        ):
            values = classify([name])
            self.assertEqual(values["full"], "false")
            self.assertEqual(values["core"], "true")
            if name.startswith("scripts/"):
                self.assertEqual(json.loads(values["languages"]),
                                 ["clojure", "groovy", "java", "javascript", "kotlin",
                                  "python", "scala", "typescript"])

    def test_omission_requires_failure_for_expected_reason(self):
        result = CompletedProcess([], 1, "", "No module named 'praxo._candidate_host'")
        self.assertEqual(checked_negative(result, "praxo._candidate_host")["returncode"], 1)
        for result in (
            CompletedProcess([], 0, "praxo._candidate_host", ""),
            CompletedProcess([], 1, "", "unrelated build error"),
        ):
            with self.assertRaises(RuntimeError):
                checked_negative(result, "praxo._candidate_host")

    def test_public_candidate_surfaces_have_parity_inventory(self):
        text = (ROOT / "spec/parity.md").read_text(encoding="utf-8")
        section = re.split(r"\n#{2,3} ", text.split("## 0.4.0 Public Facade Inventory\n", 1)[1], maxsplit=1)[0]
        self.assertNotIn("staged", section)
        ts_exports = {
            line for line in (ROOT / "language/typescript/api/contract04.txt").read_text(encoding="utf-8").splitlines()
            if line and not line.startswith("#")
        }
        java_names = {
            line.removeprefix("portableconfig.")
            for line in (ROOT / "language/java/api/contract04.txt").read_text(encoding="utf-8").splitlines()
            if line.startswith("portableconfig.")
        }
        rows = [
            line for line in section.splitlines()
            if line.startswith("| ") and not line.startswith("| ---") and not line.startswith("| Go contract04")
        ]
        for row in rows:
            cells = [cell.strip() for cell in row.strip("|").split("|")]
            self.assertEqual(len(cells), 4)
            self.assertEqual(cells[3], "public")
            ts_part, java_part = cells[2].split("; Java: ", 1)
            self.assertTrue(ts_part.startswith("TS: "))
            for name in re.findall(r"`([^`]+)`", ts_part):
                self.assertIn(name, ts_exports)
            for name in re.findall(r"`([^`]+)`", java_part):
                self.assertIn(name, java_names)
        for path in (ROOT / "language/go/contract04").glob("*.go"):
            if path.name.endswith("_test.go"):
                continue
            names = re.findall(r"^(?:type|func|var|const) ([A-Z]\w*)", path.read_text(encoding="utf-8"), re.M)
            for name in names:
                self.assertIn(f"| `{name}` |", section)
        source = ast.parse((ROOT / "language/python/praxo/contract04.py").read_text(encoding="utf-8"))
        exports = next(
            ast.literal_eval(node.value)
            for node in source.body if isinstance(node, ast.Assign)
            and any(isinstance(target, ast.Name) and target.id == "__all__" for target in node.targets)
        )
        for name in exports:
            self.assertIn(f"| `{name}` |", section)

    def test_typescript_candidate_exports_have_staged_parity_rows(self):
        section = (ROOT / "spec/parity.md").read_text(encoding="utf-8")
        section = re.split(r"\n#{2,3} ", section.split("### TypeScript Public Facade\n", 1)[1], maxsplit=1)[0]
        snapshot = (ROOT / "language/typescript/api/contract04.txt").read_text(encoding="utf-8")
        exports = [line for line in snapshot.splitlines() if line and not line.startswith("#")]
        self.assertGreater(len(exports), 20)
        rows = [line for line in section.splitlines() if line.startswith("| `")]
        self.assertEqual({row.split("|")[1].strip().strip("`") for row in rows}, set(exports))
        for row in rows:
            self.assertTrue(row.endswith("| public |"))

    def test_java_candidate_types_and_entrypoints_have_staged_parity_rows(self):
        section = (ROOT / "spec/parity.md").read_text(encoding="utf-8")
        section = re.split(r"\n#{2,3} ", section.split("### Java Public Facade\n", 1)[1], maxsplit=1)[0]
        snapshot = (ROOT / "language/java/api/contract04.txt").read_text(encoding="utf-8")
        public = [line.removeprefix("portableconfig.") for line in snapshot.splitlines()
                  if line.startswith("portableconfig.")]
        expected_types = {
            "Contract04", "Contract04.AssemblyReport", "Contract04.Bindings",
            "Contract04.ConfigurationError", "Contract04.DelegationError", "Contract04.Diagnostic",
            "Contract04.ExtensionInstaller", "Contract04.ExtensionPlan", "Contract04.Launch",
            "Contract04.Limits", "Contract04.LoadOptions", "Contract04.LoadResult",
            "Contract04.MCPBindingAbsent", "Contract04.MCPOpener", "Contract04.MCPPlan",
            "Contract04.MCPServerBinding", "Contract04.MCPTransport", "Contract04.ModelHints",
            "Contract04.PartialResourceError", "Contract04.Reservation", "Contract04Host",
            "Contract04Host.Options", "Contract04Manager", "Contract04Manager.Handle",
            "Contract04Manager.Task", "Contract04Node",
        }
        self.assertTrue(expected_types.issubset(set(public)))
        for name in sorted(expected_types):
            self.assertIn(f"| `{name}` |", section)
        for name in ("Contract04.SPEC_VERSION", "Contract04.load", "Contract04.parseLaunch",
                     "Contract04.parseLimits", "Contract04Host.build", "Contract04Node.newRoot",
                     "Contract04Node.reserve", "Contract04Node.run", "Contract04Node.cancel",
                     "Contract04Node.drain"):
            self.assertIn(name, public)
            self.assertIn(f"| `{name}` |", section)


if __name__ == "__main__":
    unittest.main()
