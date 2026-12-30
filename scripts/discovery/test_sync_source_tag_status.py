import contextlib
import io
import json
from pathlib import Path
import tempfile
import unittest

from scripts.discovery.sync_source_tag_status import main, synchronize


class SourceTagStatusTests(unittest.TestCase):
    def fixture(self, folder, status="pushed-source-tag"):
        root = Path(folder)
        paths = {
            "spec/implementation-bindings.json": {
                "releaseGroups": [{"releases": {"C": "c/v0.30.1"}}],
            },
            "spec/release-records/0.4.0/runners.json": {
                "runners": [
                    {"language": "C", "releaseTag": "c/v0.30.1", "sourceTagStatus": status},
                ],
            },
        }
        for name, data in paths.items():
            path = root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(json.dumps(data), encoding="utf-8")
        parity = root / "spec/parity/c.md"
        parity.parent.mkdir()
        parity.write_text(
            "Source tag `c/v0.30.1` (staged tag not created on\norigin).\n\n"
            "The staged packaged consumer remains scoped evidence.\n\n"
            "Historical `c/v0.29.0` was a staged tag not created on origin.\n",
            encoding="utf-8",
        )
        return root, parity

    def test_reconciles_only_current_tag_blocks_and_is_idempotent(self):
        with tempfile.TemporaryDirectory() as folder:
            root, parity = self.fixture(folder)
            before = parity.read_bytes()
            self.assertEqual(synchronize(root, check=True), ["spec/parity/c.md"])
            self.assertEqual(parity.read_bytes(), before)
            with contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(main(["--check"], root), 1)
            self.assertEqual(synchronize(root), ["spec/parity/c.md"])
            text = parity.read_text(encoding="utf-8")
            self.assertIn("source tag pushed to origin", text)
            self.assertIn("The staged packaged consumer", text)
            self.assertIn("Historical `c/v0.29.0` was a staged tag not created", text)
            self.assertEqual(synchronize(root), [])
            with contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(main(["--check"], root), 0)

    def test_does_not_promote_a_planned_tag(self):
        with tempfile.TemporaryDirectory() as folder:
            root, _ = self.fixture(folder, "planned-source-tag-not-created")
            self.assertEqual(synchronize(root), [])


if __name__ == "__main__":
    unittest.main()
