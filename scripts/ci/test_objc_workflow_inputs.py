from pathlib import Path
import unittest

import yaml


ROOT = Path(__file__).resolve().parents[2]


class ObjcWorkflowInputTests(unittest.TestCase):
    def test_agent_examples_link_execution_correlation(self):
        checked = 0
        for name in ("ci-examples-objc.yml", "ci-tutorial-objc.yml"):
            document = yaml.safe_load(
                (ROOT / ".github/workflows" / name).read_text(encoding="utf-8")
            )
            for job in document["jobs"].values():
                for step in job.get("steps", []):
                    command = step.get("run", "")
                    if "clang " not in command:
                        continue
                    if "language/objc/src/PraxoAgent.m" not in command:
                        continue
                    with self.subTest(workflow=name, command=command):
                        self.assertIn(
                            "language/objc/src/PraxoExecutionCorrelation.m",
                            command,
                        )
                        if "language/objc/src/PraxoOtel.m" in command:
                            self.assertIn(
                                "language/objc/src/PraxoCandidateErrors.m",
                                command,
                            )
                    checked += 1
        self.assertEqual(checked, 3)


if __name__ == "__main__":
    unittest.main()
