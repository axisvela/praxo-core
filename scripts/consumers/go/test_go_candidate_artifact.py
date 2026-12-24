import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
import unittest
import zipfile


ROOT = Path(__file__).resolve().parents[3]
GO_SRC = ROOT / "language" / "go"
MODULE = "github.com/axisvela/praxo-core-go/v2"


def _force_remove(func, path, _exc):
    os.chmod(path, 0o755 if os.path.isdir(path) else 0o644)
    func(path)


def _copy_writable(source: Path, destination: Path):
    shutil.copytree(source, destination, copy_function=shutil.copyfile, ignore=shutil.ignore_patterns(".git"))
    for dirpath, dirnames, filenames in os.walk(destination):
        os.chmod(dirpath, 0o755)
        for name in dirnames:
            os.chmod(Path(dirpath) / name, 0o755)
        for name in filenames:
            os.chmod(Path(dirpath) / name, 0o644)


class GoCandidateArtifactTests(unittest.TestCase):
    def setUp(self):
        self.go = os.environ.get("PRAXO_GO") or shutil.which("go")
        if not self.go and os.name == "nt" and Path(r"D:\dev\Go\bin\go.exe").is_file():
            self.go = r"D:\dev\Go\bin\go.exe"
        if not self.go:
            self.skipTest("go toolchain is not available")
        self.go = self._select_toolchain_go(self.go)
        self.version = "v" + (GO_SRC / "VERSION").read_text(encoding="utf-8").strip()
        self.temp_root = r"D:\Users\hanhw1\AppData\Local\Temp\opencode" if os.name == "nt" and Path(r"D:\Users\hanhw1\AppData\Local\Temp\opencode").is_dir() else None

    def _select_toolchain_go(self, bootstrap):
        import re
        match = re.search(r"^go (\d+)\.(\d+)", (GO_SRC / "go.mod").read_text(encoding="utf-8"), re.M)
        required = (int(match.group(1)), int(match.group(2)))

        def satisfies(candidate):
            out = subprocess.run([str(candidate), "version"], stdin=subprocess.DEVNULL,
                                 capture_output=True, text=True, timeout=30).stdout
            found = re.search(r"go(\d+)\.(\d+)", out)
            return found is not None and (int(found.group(1)), int(found.group(2))) >= required

        if satisfies(bootstrap):
            return str(bootstrap)
        cache_out = subprocess.run([str(bootstrap), "env", "GOMODCACHE"], stdin=subprocess.DEVNULL,
                                   capture_output=True, text=True, timeout=30).stdout.strip()
        toolchains = sorted(Path(cache_out).glob("golang.org/toolchain@v0.0.1-go*"))
        for folder in reversed(toolchains):
            exe = folder / "bin" / ("go.exe" if os.name == "nt" else "go")
            if exe.is_file() and satisfies(exe):
                return str(exe)
        return str(bootstrap)

    def _run(self, args, cwd, env_extra=None, timeout=180):
        env = dict(os.environ, GOWORK="off", GOTOOLCHAIN="local")
        env.pop("GOFLAGS", None)
        env.update(env_extra or {})
        return subprocess.run(args, cwd=str(cwd), env=env, stdin=subprocess.DEVNULL,
                              capture_output=True, text=True, timeout=timeout)

    def _write_proxy(self, proxy_dir: Path, omit=()):
        files = {}
        for name in ("go.mod", "go.sum", "VERSION"):
            files[name] = (GO_SRC / name).read_bytes()
        for sub, include_tests in (("pkg", False), ("internal", False),
                                   ("internal/governeddelegation", True), ("internal/portableconfig", True),
                                   ("internal/praxohost", True)):
            base = GO_SRC / sub
            for path in sorted(base.rglob("*.go")):
                if not include_tests and path.name.endswith("_test.go"):
                    continue
                relative = path.relative_to(GO_SRC).as_posix()
                if relative in omit:
                    continue
                files[relative] = path.read_bytes()

        mod_dir = proxy_dir / MODULE / "@v"
        mod_dir.mkdir(parents=True, exist_ok=True)
        (mod_dir / "list").write_text(self.version + "\n", encoding="utf-8")
        (mod_dir / f"{self.version}.mod").write_bytes((GO_SRC / "go.mod").read_bytes())
        (mod_dir / f"{self.version}.info").write_text(json.dumps({"Version": self.version, "Time": "2026-12-24T00:00:00Z"}), encoding="utf-8")
        zip_path = mod_dir / f"{self.version}.zip"
        prefix = f"{MODULE}@{self.version}/"
        with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED) as archive:
            for name, content in sorted(files.items()):
                info = zipfile.ZipInfo(prefix + name, date_time=(2026, 12, 24, 0, 0, 0))
                info.compress_type = zipfile.ZIP_DEFLATED
                info.create_system = 3
                info.external_attr = (0o100644 << 16)
                archive.writestr(info, content.replace(b"\r\n", b"\n"))
        return proxy_dir.resolve().as_uri()

    def _download_and_unpack(self, tag: str, proxy_uri: str) -> Path:
        work = self.work / tag
        gomodcache = work / "gomodcache"
        download_cwd = work / "download-cwd"
        download_cwd.mkdir(parents=True)
        result = self._run(
            [self.go, "mod", "download", "-json", f"{MODULE}@{self.version}"],
            download_cwd, {"GOMODCACHE": str(gomodcache), "GOPROXY": proxy_uri, "GONOSUMDB": MODULE},
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        info = json.loads(result.stdout)
        self.assertNotIn("Error", info, info)
        unpacked = Path(info["Dir"]).resolve()
        self.assertTrue(unpacked.is_relative_to(work.resolve()), info)
        module_dir = work / "language" / "go"
        module_dir.parent.mkdir(parents=True)
        try:
            _copy_writable(unpacked, module_dir)
        finally:
            shutil.rmtree(gomodcache, onerror=_force_remove, ignore_errors=True)
        self.assertEqual((module_dir / "go.mod").read_bytes(), (GO_SRC / "go.mod").read_bytes())
        return module_dir

    def _stage_fixtures(self, tag: str):
        spec_root = self.work / tag / "spec" / "proposals"
        shutil.copytree(ROOT / "spec/proposals/portable-config", spec_root / "portable-config",
                        ignore=shutil.ignore_patterns("*.py", "__pycache__"))
        spec04 = spec_root / "0.4.0"
        spec04.mkdir(parents=True, exist_ok=True)
        for name in ("delegation.json", "configuration.json", "config-manifest.json"):
            shutil.copy2(ROOT / "spec/proposals/0.4.0" / name, spec04 / name)
        gov_dir = spec_root / "governance"
        gov_dir.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT / "spec/proposals/governance/v1.json", gov_dir / "v1.json")

    def test_module_zip_candidate_passes_and_omissions_fail_to_compile(self):
        with tempfile.TemporaryDirectory(prefix="praxo-go-candidate-artifact-", dir=self.temp_root) as directory:
            self.work = Path(directory)
            proxy_uri = self._write_proxy(self.work / "proxy-full")
            module_dir = self._download_and_unpack("full", proxy_uri)
            self.assertNotEqual(module_dir.resolve(), GO_SRC.resolve())
            self.assertTrue((module_dir / "internal/governeddelegation/ledger.go").is_file())
            self.assertTrue((module_dir / "internal/portableconfig/candidate.go").is_file())
            self._stage_fixtures("full")

            gomod = self._run([self.go, "list", "-m", "-f", "{{.Dir}}"], module_dir, {"GOPROXY": "off"})
            self.assertEqual(gomod.returncode, 0, gomod.stdout + gomod.stderr)
            self.assertEqual(Path(gomod.stdout.strip()).resolve(), module_dir.resolve())

            positive = self._run(
                [self.go, "test", "-count=1", "./internal/praxohost", "./internal/governeddelegation", "./internal/portableconfig"],
                module_dir, {"GOPROXY": "off"}, timeout=240,
            )
            self.assertEqual(positive.returncode, 0, positive.stdout + positive.stderr)

            proxy_missing_ledger = self._write_proxy(self.work / "proxy-no-ledger", omit=("internal/governeddelegation/ledger.go",))
            missing_ledger_dir = self._download_and_unpack("missing-ledger", proxy_missing_ledger)
            missing_ledger = self._run(
                [self.go, "test", "-count=1", "./internal/governeddelegation"],
                missing_ledger_dir, {"GOPROXY": "off"}, timeout=120,
            )
            combined = missing_ledger.stdout + missing_ledger.stderr
            self.assertNotEqual(missing_ledger.returncode, 0, "candidate delegation tests passed without ledger.go")
            self.assertIn("undefined:", combined, combined)

            proxy_missing_candidate = self._write_proxy(self.work / "proxy-no-candidate", omit=("internal/portableconfig/candidate.go",))
            missing_candidate_dir = self._download_and_unpack("missing-candidate", proxy_missing_candidate)
            missing_candidate = self._run(
                [self.go, "test", "-count=1", "-run", "TestCandidateContractIsolationAndNativeRun", "./internal/portableconfig"],
                missing_candidate_dir, {"GOPROXY": "off"}, timeout=120,
            )
            combined = missing_candidate.stdout + missing_candidate.stderr
            self.assertNotEqual(missing_candidate.returncode, 0, "candidate config tests passed without candidate.go")
            self.assertIn("undefined: AssembleCandidateWithReport", combined, combined)


if __name__ == "__main__":
    unittest.main()
