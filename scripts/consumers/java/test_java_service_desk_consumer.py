from pathlib import Path
import os
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[3]
FIXTURE = Path(__file__).resolve().parent / "service_desk"


def maven_command():
    mvn = os.environ.get("PRAXO_MVN") or shutil.which("mvn")
    if mvn is None:
        raise AssertionError("Maven is required for the Java service-desk consumer test")
    if os.name == "nt" and mvn.lower().endswith((".cmd", ".bat")):
        return ["cmd", "/d", "/c", mvn]
    return [mvn]


class JavaServiceDeskConsumerTests(unittest.TestCase):
    def test_published_package_reviews_and_denies_without_effects(self):
        build = ROOT / "build"
        build.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="praxo-java-desk-", dir=build) as directory:
            app = Path(directory)
            shutil.copy2(FIXTURE / "pom.xml", app)
            shutil.copytree(FIXTURE / "src", app / "src")
            command = [*maven_command(), "-B", "-q", "compile",
                       "org.codehaus.mojo:exec-maven-plugin:3.5.0:java"]
            result = subprocess.run(
                command, cwd=app, stdin=subprocess.DEVNULL, capture_output=True, text=True,
                encoding="utf-8", errors="replace", timeout=600,
            )
            output = (result.stdout or "") + (result.stderr or "")
            self.assertEqual(result.returncode, 0, str(command) + "\n" + output)
            lines = [line.strip() for line in output.splitlines()
                     if line.strip().startswith(("allow:", "deny:"))]
            self.assertEqual(lines[-2:], [
                "allow: draft=review_only; state=approved; effects=0",
                "deny: policy rejected; effects=0",
            ])


if __name__ == "__main__":
    unittest.main()
