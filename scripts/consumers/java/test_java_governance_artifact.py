import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[3]
JAVA_DIR = ROOT / "language" / "java"
HERE = Path(__file__).resolve().parent


class JavaGovernanceArtifactTests(unittest.TestCase):
    def test_jar_runs_common_governance_vectors_on_isolated_classpath(self):
        jdk_home = os.environ.get("JAVA_HOME")
        local_jdk = Path(r"D:\dev\Eclipse Adoptium\jdk-25.0.5.8-hotspot")
        if not jdk_home and local_jdk.is_dir():
            jdk_home = str(local_jdk)
        launcher = None
        if jdk_home:
            candidate = Path(jdk_home) / "bin" / ("jdiagtest.exe" if os.name == "nt" else "java")
            if candidate.is_file():
                launcher = str(candidate)
        if not launcher:
            launcher = shutil.which("java")
        self.assertIsNotNone(launcher, "java launcher not found")
        java_bin_dir = str(Path(launcher).parent)
        javac = str(Path(launcher).with_name("javac.exe" if os.name == "nt" else "javac"))
        if not Path(javac).is_file():
            javac = shutil.which("javac")
        self.assertTrue(javac and Path(javac).is_file(), "javac not found")

        env = dict(os.environ)
        if jdk_home:
            env["JAVA_HOME"] = jdk_home
        env["PATH"] = java_bin_dir + os.pathsep + env.get("PATH", "")

        temp_root = r"D:\Users\hanhw1\AppData\Local\Temp\opencode" if os.name == "nt" and Path(r"D:\Users\hanhw1\AppData\Local\Temp\opencode").is_dir() else None
        with tempfile.TemporaryDirectory(prefix="praxo-java-gov-artifact-", dir=temp_root) as directory:
            work = Path(directory)
            local_mvn_jdiag = Path(r"D:\dev\apache-maven-3.9.10\bin\mvn-jdiag.cmd")
            if os.name == "nt" and local_mvn_jdiag.is_file():
                cmd = ["cmd", "/d", "/c", str(local_mvn_jdiag), "-q", "-o", "-DskipTests", "package"]
            else:
                mvn = shutil.which("mvn") or "mvn"
                cmd = [mvn, "-B", "-q", "-DskipTests", "package"]
            build = subprocess.run(cmd, cwd=str(JAVA_DIR), env=env, stdin=subprocess.DEVNULL,
                                   capture_output=True, text=True, timeout=300)
            self.assertEqual(build.returncode, 0, build.stdout + build.stderr)

            ns = {"m": "http://maven.apache.org/POM/4.0.0"}
            version = ET.parse(JAVA_DIR / "pom.xml").getroot().find("m:version", ns).text
            jar = JAVA_DIR / "target" / f"praxo-core-{version}.jar"
            self.assertTrue(jar.is_file(), f"expected jar missing: {jar}")
            self.assertTrue(jar.stat().st_size > 100_000, jar.stat().st_size)

            classes = work / "classes"
            classes.mkdir()
            compile_result = subprocess.run(
                [javac, "-encoding", "UTF-8", "-cp", str(jar), "-d", str(classes), str(HERE / "GovernanceArtifactConsumer.java")],
                cwd=str(work), env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120,
            )
            self.assertEqual(compile_result.returncode, 0, compile_result.stdout + compile_result.stderr)

            vectors = work / "governance-v1.json"
            shutil.copy2(ROOT / "spec/contract-0.4.0/governance.json", vectors)
            cp = str(jar) + os.pathsep + str(classes)
            run = subprocess.run(
                [launcher, "-cp", cp, "GovernanceArtifactConsumer", str(jar), str(vectors)],
                cwd=str(work), env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120,
            )
            self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
            self.assertIn("java-governance-artifact-ok", run.stdout)


if __name__ == "__main__":
    unittest.main()
