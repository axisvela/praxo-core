from pathlib import Path
import tempfile
import unittest
import zipfile

from scripts.release.java_service_desk_candidate import prepare_repository


class JavaServiceDeskCandidateTests(unittest.TestCase):
    def test_release_checks_sealed_candidate_in_host(self):
        root = Path(__file__).resolve().parents[2]
        workflow = (root / ".github/workflows/release-java.yml").read_text(encoding="utf-8")
        seal = workflow.index("scripts.release.artifact_digest seal dist/java")
        host = workflow.index("scripts.release.java_service_desk_candidate")
        verify = workflow.index("scripts.release.artifact_digest verify dist/java")
        self.assertLess(seal, host)
        self.assertLess(host, verify)

    def test_repository_keeps_final_jar_bytes_and_pom_identity(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            jar = root / "candidate.jar"
            pom = (
                '<project xmlns="http://maven.apache.org/POM/4.0.0">'
                "<groupId>com.axisvela</groupId><artifactId>praxo-core</artifactId>"
                "<version>0.25.0</version></project>"
            )
            with zipfile.ZipFile(jar, "w") as archive:
                archive.writestr("META-INF/maven/com.axisvela/praxo-core/pom.xml", pom)
            repository = root / "repo"
            digest = prepare_repository(jar, repository, "0.25.0")
            self.assertEqual(len(digest), 64)
            installed = repository / "com/axisvela/praxo-core/0.25.0/praxo-core-0.25.0.jar"
            self.assertEqual(installed.read_bytes(), jar.read_bytes())
            with self.assertRaisesRegex(ValueError, "identity"):
                prepare_repository(jar, root / "wrong", "0.20.0")
            with self.assertRaisesRegex(ValueError, "exact release"):
                prepare_repository(jar, root / "escape", "../0.25.0")

    def test_missing_embedded_pom_is_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            jar = root / "candidate.jar"
            with zipfile.ZipFile(jar, "w") as archive:
                archive.writestr("unrelated", "value")
            with self.assertRaises(KeyError):
                prepare_repository(jar, root / "repo", "0.25.0")


if __name__ == "__main__":
    unittest.main()
