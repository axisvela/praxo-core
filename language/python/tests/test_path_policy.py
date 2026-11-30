import os
import tempfile
import unittest
from pathlib import Path

from praxo.policy import PathChecker, PathGrant


class PathBoundaryTests(unittest.TestCase):
    def test_filesystem_root_allows_descendant(self):
        root = Path.cwd().anchor
        checker = PathChecker([PathGrant(root, "read")])
        self.assertTrue(checker.check(str(Path.cwd())).allowed)

    def test_root_grant_with_trailing_separator_allows_descendant(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            target = base / "child.txt"
            target.write_text("x", encoding="utf-8")
            checker = PathChecker([PathGrant(str(base) + os.sep, "read")])
            self.assertTrue(checker.check(str(target)).allowed)

    def test_sibling_prefix_is_denied(self):
        checker = PathChecker([PathGrant("/tmp/allowed", "read")])
        self.assertFalse(checker.check("/tmp/allowed-sibling/secret").allowed)

    def test_parent_traversal_is_denied(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            inside = base / "allowed"
            inside.mkdir()
            checker = PathChecker([PathGrant(str(inside), "read")])
            self.assertFalse(
                checker.check(str(inside / ".." / "secret.txt")).allowed
            )

    def test_insufficient_grant_is_denied(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            target = base / "file.txt"
            target.write_text("x", encoding="utf-8")
            checker = PathChecker([PathGrant(str(base), "read")])
            decision = checker.check(str(target), "write")
            self.assertFalse(decision.allowed)
            self.assertIn("insufficient", decision.reason)


if __name__ == "__main__":
    unittest.main()
