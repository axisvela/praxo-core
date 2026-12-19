import importlib.util
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[2]


class CandidateSnapshotAliases(unittest.TestCase):
    def test_released_candidate_checks_use_current_source(self):
        for language in ("dart", "cpp"):
            with self.subTest(language=language):
                path = ROOT / "language" / language / "api-snapshot.py"
                spec = importlib.util.spec_from_file_location(language + "_api", path)
                module = importlib.util.module_from_spec(spec)
                spec.loader.exec_module(module)
                self.assertEqual(module.snapshot(True), module.snapshot(False))


if __name__ == "__main__":
    unittest.main()
