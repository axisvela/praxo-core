import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import tarfile


ROOT = Path(__file__).resolve().parents[2]
REQUIRED_FILES = (
    "package/package.json",
    "package/dist/index.js",
    "package/dist/index.d.ts",
    "package/dist/adapters/kelivela.js",
    "package/dist/adapters/kelivela.d.ts",
    "package/dist/contract04.js",
    "package/dist/contract04.d.ts",
    "package/dist/correlation.js",
    "package/dist/correlation.d.ts",
    "package/dist/internal/correlation.js",
    "package/dist/internal/policydecision.js",
    "package/dist/internal/runexecution.js",
    "package/dist/internal/tasklifecycle.js",
    "package/dist/adapters/kelivela-sdk.js",
    "package/dist/adapters/kelivela-lifecycle.js",
    "package/dist/adapters/kelivela-error.js",
    "package/README.md",
    "package/REGISTRY.md",
    "package/llms.txt",
    "package/llms.md",
    "package/LICENSE",
)


def npm_command(value):
    if os.name == "nt" and value.lower().endswith((".cmd", ".bat")):
        return ["cmd", "/d", "/c", value]
    return [value]


def main(argv=None):
    parser = argparse.ArgumentParser(description="Test a TypeScript npm tarball outside the checkout")
    parser.add_argument("tarball", type=Path)
    parser.add_argument("--expected-version")
    parser.add_argument("--baseline-tarball", type=Path)
    parser.add_argument("--npm", default=os.environ.get("NPM") or shutil.which("npm") or "npm")
    parser.add_argument("--node", default=os.environ.get("NODE") or shutil.which("node") or "node")
    args = parser.parse_args(argv)
    tarball = args.tarball.resolve(strict=True)
    baseline = args.baseline_tarball.resolve(strict=True) if args.baseline_tarball else None
    if baseline and baseline.read_bytes() == tarball.read_bytes():
        raise ValueError("TypeScript upgrade requires distinct baseline and candidate artifacts")

    with tarfile.open(tarball, "r:gz") as archive:
        names = set(archive.getnames())
        missing = [name for name in REQUIRED_FILES if name not in names]
        if missing:
            raise ValueError("TypeScript tarball missing required files: " + ", ".join(missing))
        package = json.load(archive.extractfile("package/package.json"))
    if package.get("name") != "@axisvela/praxo-core":
        raise ValueError("TypeScript tarball has an unexpected package name")
    if package.get("license") != "MIT":
        raise ValueError("TypeScript tarball does not declare the MIT license")
    if args.expected_version and package.get("version") != args.expected_version:
        raise ValueError("TypeScript tarball version does not match the expected version")

    env = {key: value for key, value in os.environ.items()
           if not key.lower().startswith("npm_config_")}
    env["npm_config_update_notifier"] = "false"
    env["npm_config_audit"] = "false"
    env["npm_config_fund"] = "false"

    with tempfile.TemporaryDirectory(prefix="praxo-typescript-consumer-") as directory:
        root = Path(directory)
        (root / "package.json").write_text('{"private":true}', encoding="utf-8")
        smoke = root / "installed-smoke.js"
        shutil.copyfile(ROOT / "language/typescript/tests/installed-smoke.js", smoke)
        starter = root / "starter.js"
        shutil.copyfile(ROOT / "language/typescript/examples/consumer/starter.js", starter)

        def run(command, check=True):
            result = subprocess.run(
                command, cwd=root, env=env, stdin=subprocess.DEVNULL,
                capture_output=True, text=True, encoding="utf-8",
                errors="replace", timeout=180,
            )
            if check and result.returncode != 0:
                raise subprocess.CalledProcessError(
                    result.returncode, command, result.stdout, result.stderr
                )
            return result

        install = [*npm_command(args.npm), "install", "--no-save", "--no-audit",
                   "--no-fund", "--ignore-scripts", "--offline"]

        if baseline:
            run([*install, str(baseline)])
            run([args.node, "starter.js"])

        run([*install, str(tarball)])
        smoke_env = dict(env, PRAXO_CONSUMER_ROOT=str(root))
        result = subprocess.run(
            [args.node, "installed-smoke.js"], cwd=root, env=smoke_env,
            stdin=subprocess.DEVNULL, capture_output=True, text=True,
            encoding="utf-8", errors="replace", timeout=120,
        )
        if result.returncode != 0:
            raise subprocess.CalledProcessError(
                result.returncode, [args.node, "installed-smoke.js"],
                result.stdout, result.stderr,
            )
        if baseline:
            run([args.node, "starter.js"])

    print("validated tarball sha256=" + hashlib.sha256(tarball.read_bytes()).hexdigest())
    if baseline:
        print("unchanged starter upgrade passed; baseline sha256="
              + hashlib.sha256(baseline.read_bytes()).hexdigest())


if __name__ == "__main__":
    main()
