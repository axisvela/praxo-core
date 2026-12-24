import os
import unittest
from unittest.mock import patch

from scripts.consumers.upgrade_baseline import select_baseline


class UpgradeBaselineTests(unittest.TestCase):
    def test_historical_default_is_preserved(self):
        with patch.dict(os.environ, {}, clear=True):
            self.assertEqual(select_baseline("0.3.0"), "0.3.0")
            self.assertEqual(select_baseline("v2.5.0", go=True), "v2.5.0")

    def test_recent_baseline_is_exact(self):
        with patch.dict(os.environ, {"PRAXO_UPGRADE_BASELINE": "0.24.0"}, clear=True):
            self.assertEqual(select_baseline("0.3.0"), "0.24.0")
        with patch.dict(os.environ, {"PRAXO_UPGRADE_BASELINE": "2.22.0"}, clear=True):
            self.assertEqual(select_baseline("v2.5.0", go=True), "v2.22.0")

    def test_nonrelease_versions_are_rejected(self):
        for value in ("", "latest", "0.24", "0.24.0-beta", "../0.24.0", "0.24.0 "):
            with self.subTest(value=value):
                with patch.dict(os.environ, {"PRAXO_UPGRADE_BASELINE": value}, clear=True):
                    with self.assertRaises(ValueError):
                        select_baseline("0.3.0")


if __name__ == "__main__":
    unittest.main()
