from pathlib import Path
import os

from scripts.consumers.go.versions import published_go_version
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[3]
RECIPE = ROOT / "language/go/examples/recipes/context-budget-go"


class GoContextBudgetRecipeTests(unittest.TestCase):
    def test_fresh_application_uses_published_package(self):
        go = shutil.which("go")
        self.assertIsNotNone(go, "Go is required for the context budget recipe test")
        env = dict(os.environ, GOWORK="off")
        version = published_go_version(ROOT)
        with tempfile.TemporaryDirectory(prefix="praxo-context-budget-") as directory:
            for source in RECIPE.glob("*.go"):
                shutil.copy2(source, directory)
            commands = [
                ["mod", "init", "example.com/praxo-context-budget"],
                ["get", "github.com/axisvela/praxo-core-go/v2@v" + version],
                ["mod", "tidy"],
                ["test", "-mod=readonly", "-run", "Budget|Summarizer", "-v", "./..."],
                ["vet", "-mod=readonly", "./..."],
            ]
            for args in commands:
                with self.subTest(command=args):
                    result = subprocess.run(
                        [go, *args], cwd=directory, env=env,
                        capture_output=True, text=True, timeout=180,
                    )
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                    if args[0] == "test":
                        for name in (
                            "TestBudgetUnderLimitIsUnchanged",
                            "TestBudgetDropsOldMessagesAndKeepsSystem",
                            "TestBudgetFailsWhenSystemCannotFit",
                            "TestModelSummarizerCreatesSummary",
                            "TestModelSummarizerFallsBackOnError",
                        ):
                            self.assertIn(name, result.stdout)


if __name__ == "__main__":
    unittest.main()
