import json
import tempfile
import unittest
from pathlib import Path

from scripts.checks import audit_registry_versions as audit


class RegistryAuditTests(unittest.TestCase):
    def test_java_uses_central_metadata_not_search_index(self):
        registry, url, _parse = audit.SOURCES["Java"]
        self.assertEqual(registry, "Maven Central")
        self.assertEqual(url, "https://repo1.maven.org/maven2/com/axisvela/praxo-core/maven-metadata.xml")
        payload = b"<metadata><versioning><versions><version>0.17.1</version><version>0.20.0</version></versions></versioning></metadata>"
        rows = audit.audit(
            {"Java": {"published_version": "0.20.0"}},
            lambda source: audit.decode_metadata(source, payload), {"Java"}
        )
        self.assertEqual(rows[0]["latest"], "0.20.0")
        self.assertEqual(rows[0]["status"], "recorded-present")

    def test_java_malformed_metadata_is_unknown(self):
        rows = audit.audit(
            {"Java": {"published_version": "0.20.0"}},
            lambda source: audit.decode_metadata(source, b"<metadata>"), {"Java"}
        )
        self.assertEqual(rows[0]["status"], "unknown")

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

    def test_fail_on_newer_reports_newer_registry_release(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "language").mkdir()
            (root / "language/registry-metadata.json").write_text(
                json.dumps({"Python": {"published_version": "0.14.0"}}), encoding="utf-8")
            same = lambda _url: {"releases": {"0.14.0": []}}
            self.assertEqual(audit.main(["--fail-on-newer", "--only", "Python"], root, same), 0)
            newer = lambda _url: {"releases": {"0.14.0": [], "0.15.0": []}}
            self.assertEqual(audit.main(["--fail-on-newer", "--only", "Python"], root, newer), 1)
            rows = audit.audit({"Python": {"published_version": "0.14.0"}}, newer, {"Python"})
            self.assertEqual(audit.newer_available(rows), rows)


if __name__ == "__main__":
    unittest.main()
