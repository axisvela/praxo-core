from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


PACKAGE = Path(__file__).resolve().parents[1]
REPO = PACKAGE.parents[1]
JULIA = os.environ.get("JULIA") or shutil.which("julia") or r"D:/dev/julia/bin/julia.exe"
TEMPDIR = Path(r"D:/Users/hanhw1/AppData/Local/Temp/opencode")


CONSUMER = r'''
using PraxoCore

function artifact_check(condition, message)
    condition || error("artifact: " * message)
end

install_root = abspath(get(ENV, "PRAXO_INSTALL_ROOT", ""))
artifact_check(!isempty(install_root) && isdir(install_root),
    "installed root missing")
resolved_root = realpath(install_root)
origin = realpath(pathof(PraxoCore))
separator = string(Base.Filesystem.path_separator)
artifact_check(startswith(lowercase(origin), lowercase(resolved_root * separator)),
    "runtime origin outside isolated installation: " * origin)
artifact_check(PraxoCore.SPEC_VERSION == "0.4.0", "runtime SPEC_VERSION")
artifact_check(PraxoCore.spec_version() == "0.4.0", "runtime spec_version")
version = string(Base.pkgversion(PraxoCore))
artifact_check(version == "0.23.0", "runtime package version: " * version)
for relative in (
    "src/Contract04.jl",
    "src/contract04/Config.jl",
    "src/contract04/DelegationState.jl",
    "src/contract04/DelegationAgent.jl",
)
    artifact_check(isfile(joinpath(resolved_root, relative)),
        "installed runtime file missing: " * relative)
end
method_file = string(first(Base.functionloc(PraxoCore.Contract04.validate,
    Tuple{Any})))
artifact_check(occursin("contract04", replace(method_file, "\\" => "/")) ||
    occursin("Contract04", method_file),
    "contract method location unexpected: " * method_file)
include(joinpath(resolved_root, "test", "spec04_run.jl"))
spec04_run_all()
println("artifact origin/version/spec passed: origin=", origin,
    " version=", version, " spec=", PraxoCore.SPEC_VERSION)
'''


def run_consumer(install: Path, fixtures: Path, temp_dir: Path, *, negative: bool = False) -> str:
    environment = dict(os.environ)
    for key in ("HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY",
                "http_proxy", "https_proxy", "all_proxy"):
        environment.pop(key, None)
    environment.update(
        NO_PROXY="*",
        JULIA_PKG_OFFLINE="true",
        JULIA_NUM_THREADS="4",
        PRAXO_SPEC_ROOT=str(fixtures),
        PRAXO_INSTALL_ROOT=str(install),
        PRAXO_TEMP_DIR=str(temp_dir),
        PYTHON=sys.executable,
        PYTHONDONTWRITEBYTECODE="1",
    )
    arguments = [
        JULIA, "--compile=min", "--threads=4", f"--project={install}",
        str(install.parent / "consumer.jl"),
    ]
    result = subprocess.run(
        arguments, cwd=install.parent, env=environment,
        stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT, text=True, encoding="utf-8",
        errors="replace", timeout=600,
    )
    if negative:
        if result.returncode == 0:
            raise RuntimeError("omission negative control unexpectedly passed")
        if "DelegationState.jl" not in result.stdout and "could not load" not in result.stdout:
            raise RuntimeError(
                "omission failed for an unrelated reason: " + result.stdout)
    elif result.returncode:
        raise RuntimeError(result.stdout)
    return result.stdout


def stage_package(installed: Path) -> None:
    installed.mkdir(parents=True)
    for name in ("Project.toml", "Manifest.toml", "VERSION", "LICENSE",
                 "CHANGELOG.md", "README.md"):
        shutil.copyfile(PACKAGE / name, installed / name)
    for directory in ("src", "test", "conformance"):
        shutil.copytree(PACKAGE / directory, installed / directory)
    (installed / "tool").mkdir()
    shutil.copyfile(PACKAGE / "tool" / "portable_config.jl",
                    installed / "tool" / "portable_config.jl")
    fixtures = installed / "spec"
    fixtures.mkdir(parents=True)
    for name in ("contract-0.4.0", "portable-config"):
        shutil.copytree(REPO / "spec" / name, fixtures / name)
    for name in ("SPEC_VERSION", "contract-versions.json"):
        shutil.copyfile(REPO / "spec" / name, fixtures / name)
    shutil.copytree(REPO / "spec" / "execution", fixtures / "execution")


def main() -> int:
    expected_version = (PACKAGE / "VERSION").read_text(encoding="utf-8").strip()
    if expected_version != "0.23.0":
        raise RuntimeError(f"unexpected source version {expected_version}")
    base = TEMPDIR if TEMPDIR.is_dir() else None
    with tempfile.TemporaryDirectory(
            prefix="julia-spec04-artifact-", dir=base) as temporary:
        root = Path(temporary).resolve()
        if REPO.resolve() in root.parents or root == REPO.resolve():
            raise RuntimeError("consumer must be outside checkout")
        installed = root / "installed"
        fixtures = installed / "spec"
        stage_package(installed)
        runtime_tmp = root / "runtime-tmp"
        runtime_tmp.mkdir()
        consumer = root / "consumer.jl"
        consumer.write_text(CONSUMER, encoding="utf-8")
        output = run_consumer(installed, fixtures, runtime_tmp)
        markers = [
            "artifact origin/version/spec passed",
            "spec04 governance common=11",
            "spec04 governance public-entry edge checks=4",
            "spec04 config manifest=40 scenarios=8",
            "spec04 delegation traces=17",
            "spec04 real Agent tests=8 concurrency=1",
            "spec04 config lifecycle/strictness checks=6",
            "SPEC04 real MCP stdio/loopback HTTP scenarios=10",
            "SPEC04 Julia native suite passed",
        ]
        for marker in markers:
            if marker not in output:
                raise RuntimeError(
                    f"missing artifact marker {marker!r}:\n{output}")
        print(output, end="")
        broken = root / "omission"
        shutil.copytree(installed, broken)
        omitted = broken / "src" / "contract04" / "DelegationState.jl"
        omitted.unlink()
        omitted_output = run_consumer(broken, fixtures, runtime_tmp, negative=True)
        print("omission negative control passed: removed "
              "src/contract04/DelegationState.jl; loader failed:")
        print(next((line for line in omitted_output.splitlines()
                    if "DelegationState" in line or "could not load" in line),
                   omitted_output.splitlines()[0] if omitted_output.splitlines() else ""))
        executables = [path for path in root.rglob("*.exe")]
        if executables:
            raise RuntimeError(f"unexpected generated executable: {executables}")
        print("SPEC04 Julia artifact consumer passed: version=0.23.0 "
              "spec=0.4.0 origin=1 governance=11 manifest=40 scenarios=8 "
              "traces=17 realAgent=8 concurrency=1 lifecycle=6 MCP=10 "
              "omission=1 generatedExe=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
