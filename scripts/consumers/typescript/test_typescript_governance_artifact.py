import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[3]
TS_DIR = ROOT / "language" / "typescript"


class TypeScriptGovernanceArtifactTests(unittest.TestCase):
    def test_npm_tarball_runs_common_governance_vectors_in_isolated_consumer(self):
        tsc_bin = TS_DIR / "node_modules" / ".bin" / ("tsc.cmd" if os.name == "nt" else "tsc")
        if not tsc_bin.is_file():
            self.skipTest("TypeScript devDependencies (tsc) not installed; typescript-conformance CI job runs this check")
        node_dir = r"D:\dev\nvm4w\nodejs" if os.name == "nt" and Path(r"D:\dev\nvm4w\nodejs").is_dir() else None
        env = dict(os.environ)
        if node_dir:
            env["PATH"] = node_dir + os.pathsep + env.get("PATH", "")
        npm = "npm.cmd" if os.name == "nt" else "npm"
        node = "node.exe" if os.name == "nt" else "node"

        temp_root = r"D:\Users\hanhw1\AppData\Local\Temp\opencode" if os.name == "nt" and Path(r"D:\Users\hanhw1\AppData\Local\Temp\opencode").is_dir() else None
        with tempfile.TemporaryDirectory(prefix="praxo-ts-gov-artifact-", dir=temp_root) as directory:
            work = Path(directory)
            build = subprocess.run([npm, "run", "build"], cwd=str(TS_DIR), env=env, stdin=subprocess.DEVNULL,
                                   capture_output=True, text=True, timeout=180)
            self.assertEqual(build.returncode, 0, build.stdout + build.stderr)
            pack = subprocess.run([npm, "pack", "--pack-destination", str(work)], cwd=str(TS_DIR), env=env,
                                  stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120)
            self.assertEqual(pack.returncode, 0, pack.stdout + pack.stderr)
            tarballs = list(work.glob("*.tgz"))
            self.assertEqual(len(tarballs), 1, tarballs)

            consumer = work / "consumer"
            consumer.mkdir()
            init = subprocess.run([npm, "init", "-y"], cwd=str(consumer), env=env, stdin=subprocess.DEVNULL,
                                  capture_output=True, text=True, timeout=60)
            self.assertEqual(init.returncode, 0, init.stdout + init.stderr)
            install = subprocess.run(
                [npm, "install", "--no-save", "--no-audit", "--no-fund", "--offline", "--omit=peer", str(tarballs[0])],
                cwd=str(consumer), env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120,
            )
            self.assertEqual(install.returncode, 0, install.stdout + install.stderr)

            vectors_copy = consumer / "governance-v1.json"
            shutil.copy2(ROOT / "spec/contract-0.4.0/governance.json", vectors_copy)
            run_env = dict(env, PRAXO_CONSUMER_ROOT=str(consumer), PRAXO_GOVERNANCE_VECTORS=str(vectors_copy))
            run = subprocess.run(
                [node, str(Path(__file__).resolve().with_name("governance_artifact_consumer.cjs"))],
                cwd=str(consumer), env=run_env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60,
            )
            self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
            self.assertIn("typescript-governance-artifact-ok", run.stdout)


if __name__ == "__main__":
    unittest.main()
