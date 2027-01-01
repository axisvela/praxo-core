import importlib.util
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import tarfile


SOURCE = Path(__file__).resolve().parents[1]
ROOT = SOURCE.parents[1]
RSCRIPT = os.environ.get("RSCRIPT") or shutil.which("Rscript") or "D:/dev/R/bin/Rscript.exe"
R = os.environ.get("R_EXE") or shutil.which("R") or str(Path(RSCRIPT).with_name("R.exe"))


def command(arguments, cwd, env, expected=0):
    result = subprocess.run(
        [str(value) for value in arguments], cwd=cwd, env=env,
        stdin=subprocess.DEVNULL, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=180,
    )
    print(result.stdout, end="")
    if result.returncode != expected:
        raise AssertionError(f"{arguments}: exit {result.returncode}\n{result.stderr}")
    return result


def assert_pure_r(package):
    description = (package / "DESCRIPTION").read_text(encoding="utf-8")
    assert "NeedsCompilation: no" in description, "blocked_by_user_no_exe: compiled R package"
    assert not (package / "src").exists(), "blocked_by_user_no_exe: native sources"
    hooks = {"configure", "configure.win", "cleanup", "cleanup.win", "install.libs.R"}
    assert not any(path.name in hooks for path in package.rglob("*")), "blocked_by_user_no_exe: build hook"
    assert not any(package.rglob("*.exe")), "blocked_by_user_no_exe: executable in package"


def assert_no_executables(directory):
    assert not any(directory.rglob("*.exe")), "blocked_by_user_no_exe: generated executable"


def main():
    assert_pure_r(SOURCE)
    version = re.search(r"(?m)^Version:\s*(\S+)", (SOURCE / "DESCRIPTION").read_text(encoding="utf-8")).group(1)
    preferred = Path("D:/Users/hanhw1/AppData/Local/Temp/opencode")
    with tempfile.TemporaryDirectory(prefix="r-spec04-artifact-", dir=preferred if preferred.exists() else None) as folder:
        work = Path(folder)
        package = work / "package" / "praxocore"
        shutil.copytree(SOURCE, package, ignore=shutil.ignore_patterns(
            "build", "__pycache__", "*.tar.gz", "*.Rcheck", ".git",
        ))
        resources = package / "inst" / "spec"
        for name in ("contract-0.4.0", "portable-config"):
            shutil.copytree(ROOT / "spec" / name, resources / name)
        suite = package / "inst" / "spec04"
        suite.mkdir()
        shutil.copy2(SOURCE / "tests" / "spec04.R", suite / "spec04.R")
        helpers_out = suite / "spec04"
        helpers_out.mkdir()
        for test in (SOURCE / "tests" / "spec04").glob("spec04*.R"):
            shutil.copy2(test, helpers_out / test.name)
        (suite / "helpers").mkdir()
        shutil.copy2(SOURCE / "tests" / "helpers" / "fake_mcp_server.R", suite / "helpers")
        library = work / "library"
        library.mkdir()
        env = dict(os.environ)
        env.update(R_LIBS=str(library), R_LIBS_USER=str(library), R_LIBS_SITE=str(library),
                   PRAXO_LIBRARY=str(library), PRAXO_INSTALLED_ONLY="1",
                   R_ENVIRON_USER=str(work / "absent-renviron"),
                   R_PROFILE_USER=str(work / "absent-profile"))
        env["PATH"] = str(Path(R).parent) + os.pathsep + env.get("PATH", "")
        assert_pure_r(package)
        assert_no_executables(work)
        command([R, "--vanilla", "CMD", "build", "--no-build-vignettes", "--no-manual", package], work, env)
        archive = work / f"praxocore_{version}.tar.gz"
        assert archive.is_file(), "versioned R archive missing"
        with tarfile.open(archive) as contents:
            assert not any(name.lower().endswith(".exe") for name in contents.getnames())
        assert_no_executables(work)
        command([R, "--vanilla", "CMD", "INSTALL", "--no-multiarch", "--no-byte-compile",
                 f"--library={library}", archive], work, env)
        assert_no_executables(work)
        installed = library / "praxocore"
        env["PRAXO_SPEC_ROOT"] = str(installed / "spec")
        consumer = installed / "spec04" / "spec04.R"
        command([RSCRIPT, "--vanilla", "-e",
                 'p <- library(praxocore, lib.loc=Sys.getenv("PRAXO_LIBRARY"));'
                 f'stopifnot(as.character(packageVersion("praxocore")) == "{version}",'
                 f'spec_version() == "0.5.0", sdk_version() == "{version}");'
                 'cat("isolated installed version and contract passed\\n")'], work, env)
        command([RSCRIPT, "--vanilla", consumer], work, env)
        module_spec = importlib.util.spec_from_file_location(
            "r_spec04_concurrency", SOURCE / "tests" / "run_spec04_concurrency.py")
        module = importlib.util.module_from_spec(module_spec)
        module_spec.loader.exec_module(module)
        module.run(installed / "spec04" / "spec04" / "spec04_coordinator.R", work, env)
        broken = work / "omitted-library"
        shutil.copytree(library, broken)
        runtime = broken / "praxocore" / "R" / "praxocore.rdb"
        assert runtime.is_file()
        runtime.unlink()
        broken_env = dict(env)
        broken_env.update(R_LIBS=str(broken), R_LIBS_USER=str(broken), R_LIBS_SITE=str(broken),
                          PRAXO_LIBRARY=str(broken), PRAXO_SPEC_ROOT=str(broken / "praxocore" / "spec"))
        negative = subprocess.run(
            [RSCRIPT, "--vanilla", str(broken / "praxocore" / "spec04" / "spec04.R")],
            cwd=work, env=broken_env, stdin=subprocess.DEVNULL,
            capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=60,
        )
        assert negative.returncode != 0, "omitted runtime silently used a source/library fallback"
        assert "praxocore.rdb" in negative.stderr, negative.stderr
        print("omission negative control passed: removed installed lazy-load runtime R/praxocore.rdb")
        command([RSCRIPT, "--vanilla", consumer], work, env)
        assert_no_executables(work)
        print("pure R archive/install/consumer verified: no native sources, build hooks, or generated .exe")
        print("R artifact consumer passed: installed origin; 11 governance; 40 manifest; 8 cases; "
              "17 traces; 12 real Agent scenarios; MCP lifecycle; concurrent admission; omission")


if __name__ == "__main__":
    main()
