import json
from pathlib import Path
import unittest

from scripts.consumers.java.test_java_service_desk_upgrade import IDENTITY_TEST


ROOT = Path(__file__).resolve().parents[2]


class ServiceDeskUpgradeTests(unittest.TestCase):
    def test_host_dependency_tracks_published_artifact(self):
        metadata = json.loads((ROOT / "language/registry-metadata.json").read_text(encoding="utf-8"))
        pom = (ROOT / "language/java/application/service-desk/pom.xml").read_text(encoding="utf-8")
        self.assertIn(
            f"<artifactId>praxo-core</artifactId><version>{metadata['Java']['published_version']}</version>",
            pom
        )
        self.assertNotIn("<scope>system</scope>", pom)

    def test_identity_checks_runtime_location_and_version(self):
        self.assertIn("getProtectionDomain().getCodeSource().getLocation()", IDENTITY_TEST)
        self.assertIn("Version.SDK_VERSION", IDENTITY_TEST)
        self.assertIn('System.getProperty("praxo.expected.version")', IDENTITY_TEST)


if __name__ == "__main__":
    unittest.main()
