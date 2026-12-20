"""Staged source-payload acceptance, not a public-registry installation check."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
import zipfile


ROOT = Path(__file__).resolve().parents[3]
CORE = "github.com/axisvela/praxo-core-go/v2"
WORKSPACE = "github.com/axisvela/praxo-core-go/adapters/workspace"
KELIVELA = "github.com/axisvela/praxo-core-go/adapters/kelivela"
MODULES = (
    (CORE, "v2.16.0", ROOT / "language/go"),
    (WORKSPACE, "v0.1.0", ROOT / "language/go/adapters/workspace"),
    (KELIVELA, "v0.1.0", ROOT / "language/go/adapters/kelivela"),
)
EXCLUDED_DIRS = {
    "build", "dist", "target", "vendor", "node_modules", "__pycache__",
    "coverage", "secrets", "credentials", "bin", "obj", "out",
}


def payload_files(source, core=False):
    for directory, dirs, files in os.walk(source, followlinks=False):
        directory = Path(directory)
        dirs[:] = sorted(
            name for name in dirs
            if not name.startswith(".") and name.lower() not in EXCLUDED_DIRS
            and not (directory / name).is_symlink()
            and not (directory / name / "go.mod").is_file()
            and (not core or directory != source or name in {"pkg", "internal", "cmd"})
        )
        for name in sorted(files):
            path = directory / name
            lower = name.lower()
            if path.is_symlink() or name.startswith("."):
                continue
            if lower.startswith(("credentials", "secret", "id_rsa", "id_ed25519")):
                continue
            if path.suffix.lower() in {
                ".env", ".pem", ".key", ".p12", ".pfx", ".exe", ".dll",
                ".so", ".a", ".o", ".obj", ".pyc", ".test", ".out", ".log",
            }:
                continue
            if core and directory == source and name not in {"go.mod", "go.sum", "LICENSE", "NOTICE"}:
                continue
            yield path.relative_to(source).as_posix(), path.read_bytes()


def stage_module(proxy, module, version, source, omit=None, core=False):
    target = proxy / module / "@v"
    target.mkdir(parents=True, exist_ok=True)
    files = dict(payload_files(source, core=core))
    manifest = files["go.mod"]
    if manifest.decode().splitlines()[0] != f"module {module}":
        raise ValueError(f"unexpected module manifest: {source}")
    if omit:
        del files[omit]
    if "LICENSE" not in files:
        files["LICENSE"] = (ROOT / "LICENSE").read_bytes()
    (target / f"{version}.mod").write_bytes(manifest)
    (target / f"{version}.info").write_text(json.dumps({
        "Version": version, "Time": "2000-01-01T00:00:00Z",
    }), encoding="utf-8")
    (target / "list").write_text(version + "\n", encoding="utf-8")
    with zipfile.ZipFile(target / f"{version}.zip", "w", zipfile.ZIP_DEFLATED) as archive:
        for name, content in sorted(files.items()):
            archive.writestr(f"{module}@{version}/{name}", content)
    return set(files)


class GoSandboxCandidateTests(unittest.TestCase):
    def run_go(self, go, args, cwd, env, success=True):
        result = subprocess.run(
            [str(go), *args], cwd=cwd, env=env, stdin=subprocess.DEVNULL,
            capture_output=True, text=True, timeout=240,
        )
        if success:
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        else:
            self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        return result

    def test_payload_excludes_nested_modules_secrets_and_outputs(self):
        with tempfile.TemporaryDirectory(prefix="praxo-payload-filter-") as temporary:
            source = Path(temporary)
            for name in (
                "go.mod", "pkg/runtime.go", "pkg/data.json", "pkg/.env",
                "pkg/token.key", "pkg/credentials.json", "pkg/secrets/value.go",
                "pkg/build/generated.go", "pkg/runtime.exe", "pkg/.cache/data",
                "pkg/nested/go.mod", "pkg/nested/runtime.go", "other/runtime.go",
            ):
                path = source / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text("fixture", encoding="utf-8")
            self.assertEqual(
                set(dict(payload_files(source, core=True))),
                {"go.mod", "pkg/runtime.go", "pkg/data.json"},
            )

    def check_consumer(self, omit_runtime=False):
        go = shutil.which("go")
        self.assertIsNotNone(go, "Go is required for candidate consumer acceptance")
        base_env = dict(os.environ, GOWORK="off", GOFLAGS="", GOENV="off")
        toolchain = self.run_go(
            go, ["env", "GOROOT"], ROOT,
            dict(base_env, GOPROXY="off"),
        ).stdout.strip()
        go = Path(toolchain) / "bin" / ("go.exe" if os.name == "nt" else "go")
        base_env["GOTOOLCHAIN"] = "local"
        with tempfile.TemporaryDirectory(prefix="praxo-sandbox-candidate-") as temporary:
            temp = Path(temporary)
            proxy = temp / "proxy"
            consumer = temp / "consumer"
            consumer.mkdir()
            for name in ("go.mod", "sandbox_test.go"):
                shutil.copy2(ROOT / "language/go/tests/sandbox-consumer" / name, consumer / name)
            for module, version, source in MODULES:
                names = stage_module(
                    proxy, module, version, source, core=module == CORE,
                    omit="session.go" if omit_runtime and module == KELIVELA else None,
                )
                self.assertIn("LICENSE", names)
                if module == CORE:
                    self.assertIn("pkg/agent/agent.go", names)
                    self.assertIn("pkg/sandbox/sandbox.go", names)
                    self.assertFalse(any(name.startswith(("adapters/", "language/")) for name in names))
                if module == KELIVELA:
                    self.assertEqual("session.go" in names, not omit_runtime)
            env = dict(
                base_env, GOMODCACHE=str(temp / "modcache"), GOPATH=str(temp / "gopath"),
                GOPROXY=proxy.as_uri() + "," + os.environ.get("GOPROXY", "https://proxy.golang.org"),
                GOPRIVATE="", GONOPROXY="none", GONOSUMDB=",".join(m[0] for m in MODULES),
            )
            self.run_go(go, ["mod", "tidy"], consumer, env)
            result = self.run_go(
                go, ["test", "-mod=readonly", "-count=1", "-v", "./..."],
                consumer, env, success=not omit_runtime,
            )
            if omit_runtime:
                self.assertIn("undefined: Session", result.stdout + result.stderr)
                return
            self.assertIn("--- PASS: TestSandboxAuthorization/allow", result.stdout)
            self.assertIn("--- PASS: TestSandboxAuthorization/deny", result.stdout)
            self.run_go(go, ["vet", "-mod=readonly", "./..."], consumer, env)
            graph = self.run_go(go, [
                "list", "-mod=readonly", "-m", "-f",
                "{{.Path}}|{{.Version}}|{{.Dir}}|{{if .Replace}}replace{{end}}", "all",
            ], consumer, env).stdout
            resolved = {}
            for line in graph.splitlines():
                module, version, directory, replacement = line.split("|")
                self.assertEqual(replacement, "", "dependency development replace leaked to consumer: " + line)
                resolved[module] = (version, directory)
            for module, version, source in MODULES:
                actual, directory = resolved[module]
                self.assertEqual(actual, version)
                self.assertTrue(Path(directory).is_relative_to(temp / "modcache"), directory)
                self.assertEqual((Path(directory) / "go.mod").read_bytes(), (source / "go.mod").read_bytes())
            self.assertNotIn("replace", (consumer / "go.mod").read_text(encoding="utf-8"))

    def test_candidate_payload_authorization_and_cleanup(self):
        self.check_consumer()

    def test_missing_packaged_runtime_fails_without_checkout_fallback(self):
        self.check_consumer(omit_runtime=True)

    def check_governance_consumer(self):
        go = shutil.which("go")
        self.assertIsNotNone(go, "Go is required for governance consumer acceptance")
        base_env = dict(os.environ, GOWORK="off", GOFLAGS="", GOENV="off")
        toolchain = self.run_go(
            go, ["env", "GOROOT"], ROOT,
            dict(base_env, GOPROXY="off"),
        ).stdout.strip()
        go = Path(toolchain) / "bin" / ("go.exe" if os.name == "nt" else "go")
        base_env["GOTOOLCHAIN"] = "local"
        module, version, source = MODULES[0]
        with tempfile.TemporaryDirectory(prefix="praxo-governance-candidate-") as temporary:
            temp = Path(temporary)
            proxy = temp / "proxy"
            consumer = temp / "consumer"
            consumer.mkdir()
            for name in ("go.mod", "governance_test.go"):
                shutil.copy2(ROOT / "language/go/tests/governance-consumer" / name, consumer / name)
            names = stage_module(proxy, module, version, source, core=True)
            self.assertIn("pkg/agent/agent.go", names)
            self.assertIn("pkg/policy/policy.go", names)
            env = dict(
                base_env, GOMODCACHE=str(temp / "modcache"), GOPATH=str(temp / "gopath"),
                GOPROXY=proxy.as_uri() + "," + os.environ.get("GOPROXY", "https://proxy.golang.org"),
                GOPRIVATE="", GONOPROXY="none", GONOSUMDB=module,
            )
            self.run_go(go, ["mod", "tidy"], consumer, env)
            result = self.run_go(
                go, ["test", "-mod=readonly", "-count=1", "-v", "./..."],
                consumer, env,
            )
            for name in (
                "TestGovernanceAllow",
                "TestGovernancePolicyDeny",
                "TestGovernanceMissingPolicyRejected",
                "TestGovernanceEmptyScopeRejected",
                "TestGovernanceReauthorizesFinalArguments",
            ):
                self.assertIn("--- PASS: " + name, result.stdout, result.stdout + result.stderr)
            self.run_go(go, ["vet", "-mod=readonly", "./..."], consumer, env)

    def test_candidate_payload_governance_allow_deny(self):
        self.check_governance_consumer()


if __name__ == "__main__":
    unittest.main()
