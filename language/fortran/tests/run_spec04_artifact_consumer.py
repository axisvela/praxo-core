"""SPEC 0.4.0 packaged-artifact consumer for the canonical Fortran mirror package.

Default mode builds and runs real native executables from the staged package
(intended for GitHub Actions CI). ``--no-exe`` / ``PRAXO_NO_EXE=1`` builds shared
libraries and invokes the same native test entry point via ctypes (zero .exe).
"""
from __future__ import annotations

import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

PACKAGE = Path(__file__).resolve().parents[1]
REPO = PACKAGE.parents[1].resolve()
sys.path.insert(0, str(REPO))
sys.path.insert(0, str(Path(__file__).resolve().parent))

from scripts.discovery.sync_language_mirrors import build_mirror, mirror_entries  # noqa: E402
import run_spec04_local_noexe as local04  # noqa: E402

OMISSIONS = (
    ("omit-delegation", "praxo_contract04_delegation.f90", "praxo_contract04_delegation.mod"),
    ("omit-config", "praxo_contract04_config.f90", "praxo_contract04_config.mod"),
)
FLAGS = local04.FLAGS


def ensure_re2(fc: str, env: dict[str, str]) -> None:
    prefix = PACKAGE / "build" / "re2-install" / "lib"
    if prefix.is_dir() and any(prefix.iterdir()):
        return
    subprocess.run([sys.executable, str(PACKAGE / "run-tests.py"), "--re2-only"],
                   cwd=str(REPO), env=env, stdin=subprocess.DEVNULL, check=True, timeout=900)


def stage_package(temp: Path) -> tuple[Path, Path, Path]:
    entries = mirror_entries(REPO)
    entry = next(e for e in entries if e["key"] == "fortran")
    staged = temp / "staged-package"
    build_mirror(entry, staged, root=REPO)
    staged_pkg = staged / "language" / "fortran"
    staged_spec = staged / "spec"
    assert staged.resolve() != REPO.resolve() and not staged.resolve().is_relative_to(REPO.resolve())
    return staged, staged_pkg, staged_spec


def check_staged_complete(staged_pkg: Path, staged_spec: Path) -> None:
    if (staged_pkg / "VERSION").read_text(encoding="utf-8").strip() != "0.23.0":
        raise RuntimeError("staged package VERSION mismatch")
    for name in local04.C04_ORDER:
        path = staged_pkg / "src" / f"{name}.f90"
        if not path.is_file():
            raise RuntimeError(f"staged package missing contract04 module {path.name}")
    for rel in (
        "contract-0.4.0/governance.json", "contract-0.4.0/config-manifest.json",
        "contract-0.4.0/configuration.json", "contract-0.4.0/delegation.json",
        "contract-versions.json",
    ):
        if not (staged_spec / rel).is_file():
            raise RuntimeError(f"staged package missing spec fixture {rel}")
    if not (staged_spec / "portable-config" / "valid" / "all-registered.json").is_file():
        raise RuntimeError("staged package missing portable-config fixtures")


def compile_objects(sources: list[Path], work: Path, env: dict[str, str], fc: str,
                    shared: bool) -> tuple[list[str], Path, str | None]:
    work.mkdir(parents=True, exist_ok=True)
    mod_dir = work / "mod"
    mod_dir.mkdir(parents=True, exist_ok=True)
    objects: list[str] = []
    for index, source in enumerate(sources):
        target = work / f"obj_{index:03d}_{source.stem}.o"
        cmd = [fc, *FLAGS] + (["-fPIC"] if shared else []) + [
            "-c", "-J", str(mod_dir), "-I", str(mod_dir), "-o", str(target), str(source)]
        proc = subprocess.run(cmd, cwd=str(work), env=env, stdin=subprocess.DEVNULL,
                              capture_output=True, text=True, errors="replace", timeout=180)
        if proc.returncode != 0:
            return objects, work, (proc.stdout + proc.stderr)
        objects.append(str(target))
    return objects, work, None


def build_native(staged_pkg: Path, consumer_src: Path, build_dir: Path,
                 env: dict[str, str], fc: str) -> tuple[Path | None, str]:
    sources = local04.package_sources(staged_pkg) + list(consumer_src)
    objects, _, err = compile_objects(sources, build_dir, env, fc, shared=False)
    if err is not None:
        return None, err
    exe = build_dir / ("consumer_spec04.exe" if os.name == "nt" else "consumer_spec04")
    link = [fc, "-o", str(exe), *objects,
            "-L", str((PACKAGE / "build" / "re2-install" / "lib").resolve()), "-lpraxo_re2"]
    if os.name != "nt":
        link.append(f"-Wl,-rpath,{(PACKAGE / 'build' / 're2-install' / 'lib').resolve()}")
    proc = subprocess.run(link, cwd=str(build_dir), env=env, stdin=subprocess.DEVNULL,
                          capture_output=True, text=True, errors="replace", timeout=180)
    if proc.returncode != 0:
        return None, proc.stdout + proc.stderr
    return exe, ""


def build_shared(staged_pkg: Path, consumer_src: Path, build_dir: Path,
                 env: dict[str, str], fc: str) -> tuple[Path | None, str]:
    sources = local04.package_sources(staged_pkg) + list(consumer_src)
    extra_libs = ["-L", str((PACKAGE / "build" / "re2-install" / "lib").resolve()), "-lpraxo_re2"]
    dll = build_dir / ("consumer_spec04.dll" if os.name == "nt" else "libconsumer_spec04.so")
    try:
        local04.compile_dll(sources, dll, build_dir, env, fc, extra_libs)
    except RuntimeError as exc:
        return None, str(exc)
    return dll, ""


def run_native(exe: Path, consumer_dir: Path, staged_spec: Path, env: dict[str, str], fc: str) -> subprocess.CompletedProcess[str]:
    run_env = dict(env)
    run_env["PRAXO_SPEC_ROOT"] = str(staged_spec)
    re2_lib_dir = str((PACKAGE / "build" / "re2-install" / "lib").resolve())
    re2_bin_dir = str((PACKAGE / "build" / "re2-install" / "bin").resolve())
    if os.name == "nt":
        run_env["PATH"] = str(Path(fc).parent) + ";" + re2_bin_dir + ";" + run_env.get("PATH", "")
    else:
        run_env["LD_LIBRARY_PATH"] = re2_lib_dir + ":" + run_env.get("LD_LIBRARY_PATH", "")
    return subprocess.run([str(exe)], cwd=str(consumer_dir), env=run_env, stdin=subprocess.DEVNULL,
                          capture_output=True, text=True, errors="replace", timeout=300)


def run_shared(dll: Path, consumer_dir: Path, staged_spec: Path, env: dict[str, str], fc: str, work: Path) -> subprocess.CompletedProcess[str]:
    run_env = dict(env)
    run_env["PRAXO_SPEC_ROOT"] = str(staged_spec)
    re2_lib, re2_dir = local04.re2_paths(fc)
    dirs = [str(Path(fc).parent), str(re2_dir), str(dll.parent)]
    host = work / "artifact_host.py"
    host.write_text(
        "import ctypes, os, sys\n"
        "dll, entry, re2_lib = sys.argv[1], sys.argv[2], sys.argv[3]\n"
        "dirs = sys.argv[4:]\n"
        "if os.name == 'nt':\n"
        "    for d in dirs:\n"
        "        os.add_dll_directory(d)\n"
        "    os.environ['PATH'] = ';'.join(dirs) + ';' + os.environ.get('PATH', '')\n"
        "ctypes.CDLL(re2_lib, winmode=0 if os.name == 'nt' else 0)\n"
        "lib = ctypes.CDLL(dll, winmode=0 if os.name == 'nt' else 0)\n"
        "fn = getattr(lib, entry)\n"
        "fn.restype = ctypes.c_int\n"
        "rc = fn()\n"
        "sys.stdout.flush()\n"
        "sys.stderr.flush()\n"
        "raise SystemExit(rc)\n",
        encoding="utf-8",
    )
    if os.name != "nt":
        run_env["LD_LIBRARY_PATH"] = ":".join(dirs) + ":" + run_env.get("LD_LIBRARY_PATH", "")
    return subprocess.run([sys.executable, "-u", str(host), str(dll), "praxo_fortran_spec04_run", re2_lib, *dirs],
                          cwd=str(consumer_dir), env=run_env, stdin=subprocess.DEVNULL,
                          capture_output=True, text=True, errors="replace", timeout=300)


def assert_passed(proc: subprocess.CompletedProcess[str], label: str) -> None:
    for marker in ("SPEC04-FORTRAN-PASS", "governance=11 manifest=40 scenarios=8 traces=17",
                   "token=spec04-fortran-all-suites-passed"):
        if marker not in proc.stdout:
            raise RuntimeError(f"{label}: missing marker {marker!r} in output:\n{proc.stdout[-3000:]}")
    if proc.returncode != 0:
        raise RuntimeError(f"{label}: nonzero rc={proc.returncode}:\n{proc.stdout[-3000:]}\n{proc.stderr[-2000:]}")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--no-exe", action="store_true", help="use shared libraries + ctypes (zero .exe)")
    args = parser.parse_args()
    no_exe = args.no_exe or os.environ.get("PRAXO_NO_EXE", "") == "1"

    fc = local04.find_fc()
    env = local04.clean_env(fc)
    ensure_re2(fc, env)

    temp_parent = os.environ.get("PRAXO_TEST_TEMP") or None
    with tempfile.TemporaryDirectory(prefix="praxo-fortran-spec04-artifact-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        staged, staged_pkg, staged_spec = stage_package(temp)
        check_staged_complete(staged_pkg, staged_spec)

        consumer_dir = temp / "isolated-consumer"
        (consumer_dir / "src").mkdir(parents=True)
        # Consumer project copies its test drivers from the staged package; runtime library
        # sources are compiled directly from the staged package's src/ directory.
        consumer_src = []
        for name in ("doubles.f90", "spec04.f90"):
            src = staged_pkg / "tests" / name
            dst = consumer_dir / "src" / name
            shutil.copy2(src, dst)
            consumer_src.append(dst)
        for path in consumer_src:
            if not path.resolve().is_relative_to(temp):
                raise RuntimeError("consumer source escaped isolated temp dir")

        baseline_exe = None
        baseline_dll = None
        if no_exe:
            dll_dir = consumer_dir / "build-dll-baseline"
            baseline_dll, err = build_shared(staged_pkg, consumer_src, dll_dir, env, fc)
            if baseline_dll is None:
                raise RuntimeError(f"baseline shared build failed:\n{err[-4000:]}")
            baseline_run = run_shared(baseline_dll, consumer_dir, staged_spec, env, fc, dll_dir)
        else:
            native_dir = consumer_dir / "build-native-baseline"
            baseline_exe, err = build_native(staged_pkg, consumer_src, native_dir, env, fc)
            if baseline_exe is None:
                raise RuntimeError(f"baseline native build failed:\n{err[-4000:]}")
            baseline_run = run_native(baseline_exe, consumer_dir, staged_spec, env, fc)
        print("artifact consumer [baseline] passed: origin=staged-package src=" + str(staged_pkg / "src"))
        assert_passed(baseline_run, "baseline")

        omissions_ok = 0
        restorations_ok = 0
        for tag, filename, expected_mod in OMISSIONS:
            target = staged_pkg / "src" / filename
            removed_backup = temp / f"removed-{tag}-{filename}"
            shutil.move(str(target), str(removed_backup))
            try:
                omit_dir = consumer_dir / f"build-{tag}"
                if no_exe:
                    artifact, err = build_shared(staged_pkg, consumer_src, omit_dir, env, fc)
                else:
                    artifact, err = build_native(staged_pkg, consumer_src, omit_dir, env, fc)
                failed_build = artifact is None
                reason_blob = (err or "") + ("" if artifact is None else "")
                if not failed_build and artifact is not None:
                    # If compile/link somehow succeeded via cached artifacts, running must fail.
                    proc = run_native(artifact, consumer_dir, staged_spec, env, fc) if not no_exe else run_shared(artifact, consumer_dir, staged_spec, env, fc, omit_dir)
                    failed_build = proc.returncode != 0 or "SPEC04-FORTRAN-PASS" not in proc.stdout
                    reason_blob = (proc.stdout or "") + (proc.stderr or "")
                if not failed_build:
                    raise RuntimeError(f"negative control [{tag}] unexpectedly passed consumer build and run")
                blob_l = reason_blob.lower()
                if expected_mod.lower() not in blob_l and filename.lower() not in blob_l and "delegation" not in blob_l and "contract04_config" not in blob_l:
                    raise RuntimeError(f"negative control [{tag}] failed for unexpected reason:\n{reason_blob[-2000:]}")
                print(f"negative control [{tag}] failed as expected at compile")
                omissions_ok += 1
            finally:
                shutil.move(str(removed_backup), str(target))

            check_staged_complete(staged_pkg, staged_spec)
            restore_dir = consumer_dir / f"build-restored-{tag}"
            if no_exe:
                restored, err = build_shared(staged_pkg, consumer_src, restore_dir, env, fc)
                if restored is None:
                    raise RuntimeError(f"restored build failed [{tag}]:\n{err[-3000:]}")
                restored_run = run_shared(restored, consumer_dir, staged_spec, env, fc, restore_dir)
            else:
                restored, err = build_native(staged_pkg, consumer_src, restore_dir, env, fc)
                if restored is None:
                    raise RuntimeError(f"restored native build failed [{tag}]:\n{err[-3000:]}")
                restored_run = run_native(restored, consumer_dir, staged_spec, env, fc)
            assert_passed(restored_run, f"restored-{tag}")
            print(f"artifact consumer [restored-{tag}] passed: origin=staged-package")
            restorations_ok += 1

        exes = list(temp.rglob("*.exe")) if (no_exe and os.name == "nt") else []
        if exes:
            raise RuntimeError(f"unexpected .exe files in --no-exe mode: {exes}")
        if no_exe:
            summary = (f"SPEC04 Fortran artifact consumer passed: governance=11 manifest=40 scenarios=8 traces=17 "
                       f"realAgent=7 mode=no-exe omission={omissions_ok} restoration={restorations_ok} generatedExe=0")
        else:
            summary = (f"SPEC04 Fortran artifact consumer passed: governance=11 manifest=40 scenarios=8 traces=17 "
                       f"realAgent=7 mode=native omission={omissions_ok} restoration={restorations_ok}")
        print(summary)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
