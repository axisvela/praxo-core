import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

from scripts.consumers.java.test_java_consumer import maven_command
from scripts.consumers.upgrade_baseline import select_baseline


ROOT = Path(__file__).resolve().parents[3]
SOURCE = ROOT / "language/java/application/service-desk"
IDENTITY_TEST = """package com.axisvela.desk;
import com.axisvela.praxo.Version;
import org.junit.jupiter.api.Test;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.HexFormat;
import static org.junit.jupiter.api.Assertions.assertEquals;
class ArtifactIdentityTest {
    @Test void publishedJarIdentity() throws Exception {
        String expected = System.getProperty("praxo.expected.version");
        assertEquals(expected, Version.SDK_VERSION);
        var location = Version.class.getProtectionDomain().getCodeSource().getLocation();
        assertEquals("praxo-core-" + expected + ".jar",
            Path.of(location.toURI()).getFileName().toString());
        String digest = System.getProperty("praxo.expected.sha256");
        if (digest != null) {
            assertEquals(digest, HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256")
                .digest(Files.readAllBytes(Path.of(location.toURI())))));
        }
    }
}
"""


class JavaServiceDeskUpgradeTests(unittest.TestCase):
    def test_same_host_upgrades_between_published_artifacts(self):
        metadata = json.loads((ROOT / "language/registry-metadata.json").read_text(encoding="utf-8"))
        current = metadata["Java"]["published_version"]
        baseline = select_baseline("0.14.0")
        self.assertNotEqual(baseline, current)
        pom = (SOURCE / "pom.xml").read_text(encoding="utf-8")
        marker = f"<artifactId>praxo-core</artifactId><version>{current}</version>"
        self.assertEqual(pom.count(marker), 1)
        with tempfile.TemporaryDirectory(prefix="praxo-spring-upgrade-") as directory:
            app = Path(directory)
            shutil.copytree(SOURCE / "src", app / "src")
            identity = app / "src/test/java/com/axisvela/desk/ArtifactIdentityTest.java"
            identity.write_text(IDENTITY_TEST, encoding="utf-8")
            sources = {path.relative_to(app): path.read_bytes() for path in (app / "src").rglob("*")
                       if path.is_file()}
            for version in (baseline, current):
                with self.subTest(version=version):
                    (app / "pom.xml").write_text(pom.replace(
                        marker, f"<artifactId>praxo-core</artifactId><version>{version}</version>"
                    ), encoding="utf-8")
                    command = [*maven_command(), "-B", "-ntp", "clean", "test",
                               f"-Dpraxo.expected.version={version}"]
                    result = subprocess.run(
                        command, cwd=app, stdin=subprocess.DEVNULL, capture_output=True,
                        text=True, encoding="utf-8", errors="replace", timeout=600
                    )
                    output = (result.stdout or "") + (result.stderr or "")
                    self.assertEqual(result.returncode, 0, output)
                    for name in ("DeskTests", "LiveProviderTest", "ArtifactIdentityTest"):
                        self.assertIn(name, output)
                    self.assertIn("Tests run: 9, Failures: 0, Errors: 0, Skipped: 0", output)
                    self.assertEqual(sources, {
                        path.relative_to(app): path.read_bytes() for path in (app / "src").rglob("*")
                        if path.is_file()
                    })
            print(f"Spring Boot published upgrade {baseline} -> {current}: "
                  "unchanged host, 9 checks per version; loopback provider only")


if __name__ == "__main__":
    unittest.main()
