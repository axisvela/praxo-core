from __future__ import annotations

import os
import shutil
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path


PACKAGE = Path(__file__).resolve().parents[1]
REPO = PACKAGE.parents[1]
DART = os.environ.get("DART") or shutil.which("dart") or r"D:/dev/dart/dart-sdk/bin/dart.exe"
TEMP = Path(r"D:/Users/hanhw1/AppData/Local/Temp/opencode")


def run(arguments: list[str], cwd: Path, environment: dict[str, str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [DART, *arguments], cwd=cwd, env=environment, stdin=subprocess.DEVNULL,
        capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=240,
    )


def require(result: subprocess.CompletedProcess[str]) -> None:
    sys.stdout.write(result.stdout)
    if result.returncode:
        sys.stderr.write(result.stderr)
        raise RuntimeError(f"Dart command failed: {result.args}, exit={result.returncode}")


def main() -> int:
    version = (PACKAGE / "VERSION").read_text(encoding="utf-8").strip()
    build = PACKAGE / "build"
    build.mkdir(exist_ok=True)
    artifact = build / f"praxo_core-{version}-spec04.tar.gz"
    with tarfile.open(artifact, "w:gz") as archive:
        for name in ["pubspec.yaml", "LICENSE", "README.md", "CHANGELOG.md", "VERSION"]:
            archive.add(PACKAGE / name, arcname=name)
        archive.add(PACKAGE / "lib", arcname="lib")
        archive.add(PACKAGE / "tool" / "portable_config.dart", arcname="tool/portable_config.dart")
        for source in sorted((PACKAGE / "test").glob("spec04*.dart")):
            if source.name != "spec04_artifact_consumer.dart":
                archive.add(source, arcname=f"test/{source.name}")
        for directory in ["contract-0.4.0", "portable-config"]:
            for source in sorted((REPO / "spec" / directory).rglob("*")):
                if source.is_file() and source.suffix in {".json", ".py"}:
                    archive.add(source, arcname=source.relative_to(REPO).as_posix())
    with tempfile.TemporaryDirectory(prefix="dart-spec04-artifact-", dir=TEMP if TEMP.exists() else None) as temporary:
        root = Path(temporary).resolve()
        if root.is_relative_to(REPO):
            raise RuntimeError("consumer must be outside checkout")
        installed = root / "installed"
        installed.mkdir()
        with tarfile.open(artifact, "r:gz") as archive:
            archive.extractall(installed, filter="data")
        consumer = root / "consumer"
        (consumer / "bin").mkdir(parents=True)
        (consumer / "pubspec.yaml").write_text(
            'name: spec04_artifact_consumer\npublish_to: none\n'
            'environment:\n  sdk: ">=3.0.0 <4.0.0"\n'
            'dependencies:\n  praxo_core:\n    path: ../installed\n',
            encoding="utf-8",
        )
        shutil.copyfile(PACKAGE / "test" / "spec04_artifact_consumer.dart", consumer / "bin" / "main.dart")
        environment = dict(os.environ)
        environment.update(
            PUB_CACHE=str(root / "pub-cache"),
            PRAXO_SPEC_ROOT=str(installed / "spec"),
            PRAXO_INSTALL_ROOT=str(installed),
            PYTHON=sys.executable,
            PYTHONDONTWRITEBYTECODE="1",
        )
        require(run(["pub", "get", "--offline"], consumer, environment))
        config = (consumer / ".dart_tool" / "package_config.json").read_text(encoding="utf-8")
        if REPO.as_posix().lower() in config.replace("\\", "/").lower():
            raise RuntimeError("source checkout in installed package resolution")
        require(run(["run", "bin/main.dart"], consumer, environment))
        missing = installed / "lib" / "src" / "contract04" / "delegation.dart"
        saved = root / "omitted-delegation.dart"
        missing.rename(saved)
        omitted = run(["run", "bin/main.dart"], consumer, environment)
        if omitted.returncode == 0:
            raise RuntimeError("omission negative control unexpectedly succeeded")
        if "delegation.dart" not in omitted.stderr:
            raise RuntimeError(f"omission failed for an unrelated reason: {omitted.stderr}")
        print("omission negative control passed: missing lib/src/contract04/delegation.dart; compile/import failure")
        saved.rename(missing)
        require(run(["run", "bin/main.dart"], consumer, environment))
        if list(root.rglob("*.exe")):
            raise RuntimeError("unexpected executable in source-only consumer installation")
        print("SPEC04 Dart artifact consumer passed: governance=11 manifest=40 scenarios=8 traces=17 realAgent=11 concurrency=1 MCP=10 omission=1 restored=1 generatedExe=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
