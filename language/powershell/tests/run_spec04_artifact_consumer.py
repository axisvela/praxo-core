from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def run_command(args: list[str], *, cwd: Path, env: dict[str, str] | None = None, timeout: int = 300) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        args,
        cwd=str(cwd),
        env=env,
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=timeout,
    )


def require(condition: bool, message: str) -> None:
    if not condition:
        raise RuntimeError(message)


def find_pwsh() -> str:
    for name in ("pwsh", "pwsh.exe"):
        found = shutil.which(name)
        if found:
            return found
    local_app_data = os.environ.get("LOCALAPPDATA")
    if local_app_data:
        fallback = Path(local_app_data) / "Microsoft/WindowsApps/Microsoft.PowerShell_8wekyb3d8bbwe/pwsh.exe"
        if fallback.is_file():
            return str(fallback)
    raise RuntimeError("pwsh 7 was not found")


def find_dotnet() -> str:
    found = shutil.which("dotnet")
    if found:
        return found
    fallback = Path(r"C:/Program Files/dotnet/dotnet.exe")
    if fallback.is_file():
        return str(fallback)
    raise RuntimeError("dotnet was not found")


def exe_files(root: Path) -> set[str]:
    return {str(path) for path in root.rglob("*.exe")}


def copy_package(repo: Path, target: Path) -> None:
    module_src = repo / "language" / "powershell" / "praxo-core-ps"
    module_dst = target / "praxo-core-ps"
    shutil.copytree(module_src, module_dst)
    bridge_bin = repo / "language" / "powershell" / "Praxo.PowerShell" / "bin" / "Release" / "net8.0"
    core_bin = repo / "language" / "csharp" / "Praxo.Core" / "bin" / "Release" / "net8.0"
    shutil.copy2(bridge_bin / "Praxo.PowerShell.dll", module_dst / "Praxo.PowerShell.dll")
    shutil.copy2(core_bin / "Praxo.Core.dll", module_dst / "Praxo.Core.dll")
    shutil.copy2(repo / "language" / "powershell" / "VERSION", target / "VERSION")
    shutil.copytree(repo / "spec" / "contract-0.4.0", target / "spec" / "contract-0.4.0")
    shutil.copytree(repo / "spec" / "portable-config", target / "spec" / "portable-config")
    tests_dst = target / "tests"
    tests_dst.mkdir(parents=True)
    test_names = [
        "Spec04Common.ps1",
        "Spec04GovernanceFixtures.cs",
        "Spec04ConfigFixtures.cs",
        "Spec04DelegationFixtures.cs",
        "spec04_governance.ps1",
        "spec04_config.ps1",
        "spec04_config_lifecycle.ps1",
        "spec04_mcp_transport.ps1",
        "spec04_delegation.ps1",
        "spec04_delegation_agent.ps1",
        "run_spec04_suite.ps1",
        "LifecycleFixtures.cs",
        "LifecycleHttpFixture.cs",
        "lifecycle_otel.ps1",
    ]
    tests_src = repo / "language" / "powershell" / "tests"
    for name in test_names:
        shutil.copy2(tests_src / name, tests_dst / name)


def run_artifact_suite(pwsh: str, root: Path, empty_modules: Path) -> subprocess.CompletedProcess[str]:
    env = os.environ.copy()
    for key in ("PRAXO_CORE_DLL", "PRAXO_BRIDGE_DLL"):
        env.pop(key, None)
    env["PSModulePath"] = str(empty_modules)
    env["PRAXO_SPEC_ROOT"] = str(root / "spec")
    env["PRAXO_ISOLATED_ROOT"] = str(root)
    return run_command(
        [pwsh, "-NoProfile", "-File", str(root / "tests" / "run_spec04_suite.ps1")],
        cwd=root,
        env=env,
        timeout=300,
    )


def main() -> int:
    repo = Path(__file__).resolve().parents[3]
    pwsh = find_pwsh()
    dotnet = find_dotnet()
    watched = [repo / "language" / "powershell", repo / "language" / "csharp" / "Praxo.Core"]
    before_exe = set().union(*(exe_files(path) for path in watched))

    for project in (
        repo / "language" / "csharp" / "Praxo.Core" / "Praxo.Core.csproj",
        repo / "language" / "powershell" / "Praxo.PowerShell" / "Praxo.PowerShell.csproj",
    ):
        build = run_command(
            [dotnet, "build", str(project), "-c", "Release", "--nologo", "-v", "quiet"],
            cwd=repo,
            timeout=300,
        )
        require(build.returncode == 0, f"library build failed for {project}:\n{build.stdout}\n{build.stderr}")

    after_exe = set().union(*(exe_files(path) for path in watched))
    require(not (after_exe - before_exe), f"build generated executable files: {sorted(after_exe - before_exe)}")

    temp_base = Path(tempfile.gettempdir()) / "opencode"
    temp_parent = str(temp_base) if temp_base.is_dir() else None
    with tempfile.TemporaryDirectory(prefix="praxo-powershell-artifact-", dir=temp_parent) as temp_name:
        temp = Path(temp_name)
        empty_modules = temp / "empty-modules"
        empty_modules.mkdir()
        package = temp / "pkg"
        copy_package(repo, package)
        require(not exe_files(package), "artifact package contains executable files")
        normal = run_artifact_suite(pwsh, package, empty_modules)
        require(
            normal.returncode == 0,
            f"isolated artifact suite failed:\n{normal.stdout}\n{normal.stderr}",
        )
        output = normal.stdout
        for token in (
            "11 common vectors",
            "40 cases",
            "8 cases",
            "17 cases",
            "32 admitted/32 denied",
            "PowerShell spec04 MCP transport tests passed",
        ):
            require(token in output, f"artifact suite output missing {token!r}")
        for line in output.splitlines():
            if "passed" in line:
                print(line.strip())
        lifecycle_env = os.environ.copy()
        lifecycle_env.pop("PRAXO_CORE_DLL", None)
        lifecycle_env.pop("PRAXO_BRIDGE_DLL", None)
        lifecycle_env["PSModulePath"] = str(empty_modules)
        lifecycle = run_command(
            [pwsh, "-NoProfile", "-File", str(package / "tests" / "lifecycle_otel.ps1")],
            cwd=package,
            env=lifecycle_env,
        )
        require(lifecycle.returncode == 0, f"isolated lifecycle suite failed:\n{lifecycle.stdout}\n{lifecycle.stderr}")
        print(lifecycle.stdout.strip())

        omit_ps1 = temp / "pkg-omit-ps1"
        shutil.copytree(package, omit_ps1)
        (omit_ps1 / "praxo-core-ps" / "Contract04.ps1").unlink()
        first_omission = run_artifact_suite(pwsh, omit_ps1, empty_modules)
        require(first_omission.returncode != 0, "omission control deleting Contract04.ps1 must fail")

        omit_dll = temp / "pkg-omit-dll"
        shutil.copytree(package, omit_dll)
        (omit_dll / "praxo-core-ps" / "Praxo.PowerShell.dll").unlink()
        second_omission = run_artifact_suite(pwsh, omit_dll, empty_modules)
        require(second_omission.returncode != 0, "omission control deleting Praxo.PowerShell.dll must fail")
        require(not exe_files(temp), "temporary artifact directory contains executable files")

        print(
            "omission negative control passed "
            f"(Contract04.ps1 exit={first_omission.returncode}, Praxo.PowerShell.dll exit={second_omission.returncode})"
        )
        print(
            "PowerShell spec04 artifact consumer passed "
            "(isolated package: version 0.22.0, governance 11 common, config 40 manifest + 8 scenarios, "
            "delegation 17 traces, omission controls 2/2)"
        )
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as error:
        print(f"artifact consumer failed: {error}", file=sys.stderr)
        sys.exit(1)
