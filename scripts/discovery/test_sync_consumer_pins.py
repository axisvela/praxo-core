import contextlib
import io
import json
from pathlib import Path
import tempfile
import unittest

from scripts.discovery.sync_consumer_pins import main, synchronize


class ConsumerPinSyncTests(unittest.TestCase):
    def fixture(self, directory):
        root = Path(directory)
        path = root / "docs/getting-started/agent-integration.json"
        path.parent.mkdir(parents=True)
        path.write_text(json.dumps({"languages": [
            {"language": "Python", "version": "0.28.0"},
            {"language": "C#", "version": "0.25.0"},
            {"language": "Rust", "version": "0.27.0"},
        ]}), encoding="utf-8")
        files = {
            "language/python/examples/consumer/requirements.txt": "praxo-core==0.27.0\nother==0.27.0\n",
            "language/csharp/examples/service/Service.csproj": '<PackageReference Include="Praxo.Core" Version="0.24.0" />\n',
            "language/csharp/examples/service/README.md": "Praxo.Core==0.24.0\nPraxo.Core --version 0.24.0\n",
            "language/rust/examples/service/Cargo.toml": 'praxo-core = "0.26.0"\nother = "0.26.0"\n',
        }
        for name, text in files.items():
            target = root / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(text, encoding="utf-8")
        return root, files

    def test_check_is_nonwriting_and_main_reports_drift(self):
        with tempfile.TemporaryDirectory() as directory:
            root, files = self.fixture(directory)
            self.assertEqual(len(synchronize(root, check=True)), 4)
            with contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(main(["--check"], root), 1)
            for name, text in files.items():
                self.assertEqual((root / name).read_text(encoding="utf-8"), text)

    def test_sync_is_scoped_and_idempotent(self):
        with tempfile.TemporaryDirectory() as directory:
            root, _ = self.fixture(directory)
            self.assertEqual(len(synchronize(root)), 4)
            self.assertEqual(synchronize(root), [])
            self.assertIn("praxo-core==0.28.0", (root / "language/python/examples/consumer/requirements.txt").read_text())
            self.assertIn("other==0.27.0", (root / "language/python/examples/consumer/requirements.txt").read_text())
            self.assertIn('other = "0.26.0"', (root / "language/rust/examples/service/Cargo.toml").read_text())
            self.assertIn("Praxo.Core --version 0.25.0", (root / "language/csharp/examples/service/README.md").read_text())
            with contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(main(["--check"], root), 0)

    def test_go_guides_sync_both_prose_and_install_commands(self):
        with tempfile.TemporaryDirectory() as directory:
            root, _ = self.fixture(directory)
            metadata = root / "docs/getting-started/agent-integration.json"
            data = json.loads(metadata.read_text(encoding="utf-8"))
            data["languages"].append({"language": "Go", "version": "2.27.0"})
            metadata.write_text(json.dumps(data), encoding="utf-8")
            for prefix, prose in (("", "published Core"), ("zh-CN/", "已发布的 Core")):
                path = root / "docs" / prefix / "getting-started/consumer-go.md"
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(
                    f"{prose} `2.26.0`\n"
                    "go get github.com/axisvela/praxo-core-go/v2@v2.26.0\n",
                    encoding="utf-8",
                )
            synchronize(root)
            for prefix in ("", "zh-CN/"):
                text = (root / "docs" / prefix / "getting-started/consumer-go.md").read_text(encoding="utf-8")
                self.assertIn("`2.27.0`", text)
                self.assertIn("@v2.27.0", text)
                self.assertNotIn("2.26.0", text)
            self.assertEqual(synchronize(root), [])


if __name__ == "__main__":
    unittest.main()
