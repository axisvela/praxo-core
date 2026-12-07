import json
import tempfile
import unittest
from pathlib import Path

from scripts.checks import audit_registry_versions as audit


class RegistryAuditTests(unittest.TestCase):
    def test_recorded_version_present_and_latest_reported(self):
        metadata = {"Python": {"published_version": "0.14.0"}}
        data = {"releases": {"0.14.0": [], "0.15.0": []}}
        rows = audit.audit(metadata, lambda _url: data, {"Python"})
        self.assertEqual(rows, [{
            "language": "Python", "registry": "PyPI", "recorded": "0.14.0",
            "latest": "0.15.0", "status": "recorded-present",
        }])

    def test_missing_recorded_version_is_a_check_failure(self):
        metadata = {"Ruby": {"published_version": "0.14.0"}}
        rows = audit.audit(metadata, lambda _url: [{"number": "0.15.0"}], {"Ruby"})
        self.assertEqual(rows[0]["status"], "recorded-missing")
        self.assertEqual(audit.failures(rows), rows)

    def test_network_error_is_unknown_and_not_a_claim(self):
        def broken(_url):
            raise OSError("offline")

        rows = audit.audit({"Dart": {"published_version": "0.11.0"}}, broken, {"Dart"})
        self.assertEqual(rows[0]["status"], "unknown")
        self.assertEqual(audit.failures(rows), rows)

    def test_unpublished_entries_and_filters(self):
        metadata = {"Python": {"published_version": ""}, "Ruby": {"published_version": "0.14.0"}}
        rows = audit.audit(metadata, lambda _url: [], {"Python", "Ruby"})
        self.assertEqual([row["status"] for row in rows], ["unpublished", "recorded-missing"])

    def test_cli_check_exit_and_json(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "language").mkdir()
            (root / "language/registry-metadata.json").write_text(
                json.dumps({"Python": {"published_version": "0.14.0"}}), encoding="utf-8")
            fetch = lambda _url: {"releases": {"0.14.0": []}}
            self.assertEqual(audit.main(["--check", "--only", "Python"], root, fetch), 0)
            missing = lambda _url: {"releases": {"0.15.0": []}}
            self.assertEqual(audit.main(["--check", "--only", "Python"], root, missing), 1)


if __name__ == "__main__":
    unittest.main()
