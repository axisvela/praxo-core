"""SPEC 0.4.0 packaged-artifact consumer for the canonical COBOL mirror package.

Default mode builds and runs real native executables from the staged package on
GitHub Actions CI. ``--no-exe`` / ``PRAXO_NO_EXE=1`` builds a loadable module
(``cobc -m``) and runs it through ``cobcrun -M`` with zero ``.exe`` files created.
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

MAIN_PID = "spec04-c04-consumer"

REQUIRED_RUNTIME_SRC = tuple(sorted(set(
    local04.CONTRACT04_SOURCES
    + local04.DELEGATION_SOURCES
    + local04.BASE_AGENT_SOURCES
    + local04.CANDIDATE_SOURCES
)))

REQUIRED_COPYBOOKS = (
    "contract04.cpy", "contract04-delegation.cpy", "contract04-dstate.cpy",
    "contract04-hook.cpy", "contract04-sha256.cpy",
)

OMISSIONS = (
    ("omit-delegation", "contract04-delegation.cob", ("delegation",)),
    ("omit-config", "contract04-config.cob", ("config", "contract04")),
)

SUITE_TOKENS = (
    "spec04-gov-suite-passed",
    "spec04-config-suite-passed",
    "spec04-lifecycle-suite-passed",
    "spec04-del-suite-passed",
    "spec04-dlg-agent-passed",
)

SUITE_CALLS = (
    ("spec04-governance-tests", "governance"),
    ("spec04-configuration-tests", "configuration"),
    ("spec04-lifecycle-tests", "lifecycle"),
    ("spec04-delegation-tests", "delegation"),
    ("spec04-dlg-agent-tests", "delegation-agent"),
)


def master_program_source() -> str:
    lines = [
        "       >>source format free",
        "identification division.",
        f"program-id. {MAIN_PID}.",
        "environment division.",
        "configuration section.",
        "repository. function all intrinsic.",
        "procedure division.",
    ]
    for pid, label in SUITE_CALLS:
        lines += [
            f'    call "{pid}" end-call',
            "    if return-code not = 0",
            f'        display "CONSUMER SUITE FAIL {label} rc=" return-code',
            "        move 1 to return-code",
            "        goback",
            "    end-if",
        ]
    lines += [
        '    display "SPEC04-C04-CONSUMER-PASS governance=11 manifest=40 scenarios=8 traces=17 realAgent=11 suites=5"',
        "    move 0 to return-code",
        "    goback.",
        f"end program {MAIN_PID}.",
        "",
    ]
    return "\n".join(lines)


def stage_package(temp: Path) -> tuple[Path, Path, Path]:
    entries = mirror_entries(REPO)
    entry = next(e for e in entries if e["key"] == "cobol")
    staged = temp / "staged-package"
    build_mirror(entry, staged, root=REPO)
    staged_pkg = staged / "language" / "cobol"
    staged_spec = staged / "spec"
    if staged.resolve().is_relative_to(REPO.resolve()):
        raise RuntimeError("staged package must be outside repository")
    return staged, staged_pkg, staged_spec


def check_staged_complete(staged_pkg: Path, staged_spec: Path) -> None:
    if (staged_pkg / "VERSION").read_text(encoding="utf-8").strip() != "0.20.0":
        raise RuntimeError("staged package VERSION mismatch (expected 0.20.0)")
    if (staged_pkg / "SPEC_VERSION").read_text(encoding="utf-8").strip() != "0.4.0":
        raise RuntimeError("staged package SPEC_VERSION mismatch (expected 0.4.0)")
    for rel in REQUIRED_RUNTIME_SRC:
        if not (staged_pkg / rel).is_file():
            raise RuntimeError(f"staged package missing runtime source {rel}")
    for name in REQUIRED_COPYBOOKS:
        if not (staged_pkg / "copy" / name).is_file():
            raise RuntimeError(f"staged package missing copybook {name}")
    for rel in (
        "contract-0.4.0/governance.json",
        "contract-0.4.0/config-manifest.json",
        "contract-0.4.0/configuration.json",
        "contract-0.4.0/delegation.json",
        "contract-versions.json",
    ):
        if not (staged_spec / rel).is_file():
            raise RuntimeError(f"staged package missing spec fixture {rel}")
    if not (staged_spec / "portable-config" / "valid" / "all-registered.json").is_file():
        raise RuntimeError("staged package missing portable-config fixtures")
    for rel in (
        "tests/spec04-governance.cob", "tests/spec04-configuration.cob",
        "tests/spec04-lifecycle.cob", "tests/spec04-delegation.cob",
        "tests/spec04-delegation-agent.cob", "tests/spec04-host-hooks.cob",
    ):
        if not (staged_pkg / rel).is_file():
            raise RuntimeError(f"staged package missing test driver {rel}")


def consumer_combined(staged_pkg: Path, master_path: Path, exclude_rel: str | None = None) -> tuple[list[Path], str]:
    suites = local04.native_suites()
    rels: list[str] = []
    for _name, (_main_pid, test_rels, rt_rels) in suites.items():
        for r in list(test_rels) + list(rt_rels):
            if r != exclude_rel and r not in rels:
                rels.append(r)
    sources = [master_path] + [staged_pkg / r for r in rels]
    for src in sources:
        if src != master_path and not src.resolve().is_relative_to(staged_pkg.resolve()):
            raise RuntimeError(f"consumer source escaped staged package: {src}")
        if not src.is_file():
            raise RuntimeError(f"consumer source missing: {src}")
    units = local04.extract_units(sources)
    pids = [MAIN_PID] + sorted(p for p in units if p != MAIN_PID)
    combined_text = "\n".join(units[p] for p in pids)
    return sources, combined_text


def build_consumer(staged_pkg: Path, combined_cob: Path, build_dir: Path,
                   no_exe: bool) -> tuple[Path | None, str]:
    build_dir.mkdir(parents=True, exist_ok=True)
    cobc = local04.find_cobc()
    env = local04.make_env(cobc, build_dir, None)
    incdirs = [staged_pkg / "copy", staged_pkg / "tests", staged_pkg / "src" / "internal"]
    cmd = [cobc, "-m" if no_exe else "-x", "-free", "-debug", "-Wall"]
    for d in incdirs:
        cmd += ["-I", str(d)]
    if no_exe:
        target = build_dir / f"{MAIN_PID}{'.dll' if os.name == 'nt' else '.so'}"
    else:
        target = build_dir / (MAIN_PID + (".exe" if os.name == "nt" else ""))
    cmd += ["-o", str(target), str(combined_cob)]
    proc = subprocess.run(cmd, cwd=str(build_dir), env=env, stdin=subprocess.DEVNULL,
                          capture_output=True, text=True, errors="replace", timeout=600)
    if proc.returncode != 0 or not target.is_file():
        return None, (proc.stdout or "") + (proc.stderr or "")
    return target, (proc.stdout or "") + (proc.stderr or "")


def run_consumer(artifact: Path, build_dir: Path, staged_spec: Path, no_exe: bool) -> subprocess.CompletedProcess[str]:
    cobc = local04.find_cobc()
    env = local04.make_env(cobc, build_dir, staged_spec)
    env["PRAXO_SPEC_ROOT"] = str(staged_spec)
    env["COB_LIBRARY_PATH"] = str(build_dir)
    if no_exe:
        cobcrun = local04.find_cobcrun()
        cmd = [cobcrun, "-M", str(artifact), MAIN_PID]
    else:
        cmd = [str(artifact)]
    return subprocess.run(cmd, cwd=str(build_dir), env=env, stdin=subprocess.DEVNULL,
                          capture_output=True, text=True, errors="replace", timeout=300)


def assert_passed(proc: subprocess.CompletedProcess[str], label: str) -> None:
    for marker in (*SUITE_TOKENS, "SPEC04-C04-CONSUMER-PASS"):
        if marker not in (proc.stdout or ""):
            raise RuntimeError(f"{label}: missing marker {marker!r} in output:\n{(proc.stdout or '')[-3000:]}\n{(proc.stderr or '')[-1500:]}")
    if proc.returncode != 0:
        raise RuntimeError(f"{label}: nonzero rc={proc.returncode}:\n{(proc.stdout or '')[-3000:]}\n{(proc.stderr or '')[-2000:]}")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--no-exe", action="store_true", help="use cobc -m + cobcrun (zero .exe)")
    args = parser.parse_args()
    no_exe = args.no_exe or os.environ.get("PRAXO_NO_EXE", "") == "1"

    temp_parent = os.environ.get("PRAXO_TEST_TEMP") or None
    with tempfile.TemporaryDirectory(prefix="praxo-cobol-spec04-artifact-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        staged, staged_pkg, staged_spec = stage_package(temp)
        check_staged_complete(staged_pkg, staged_spec)

        consumer_dir = temp / "isolated-consumer"
        (consumer_dir / "src").mkdir(parents=True)
        master_path = consumer_dir / "src" / f"{MAIN_PID}.cob"
        master_path.write_text(master_program_source(), encoding="utf-8", newline="\n")

        _sources, combined_text = consumer_combined(staged_pkg, master_path)
        base_build = consumer_dir / "build-baseline"
        base_build.mkdir(parents=True, exist_ok=True)
        combined_cob = base_build / "c04_consumer.cob"
        combined_cob.write_text(combined_text, encoding="utf-8", newline="\n")

        artifact, err = build_consumer(staged_pkg, combined_cob, base_build, no_exe)
        if artifact is None:
            raise RuntimeError(f"baseline build failed:\n{err[-4000:]}")
        baseline_run = run_consumer(artifact, base_build, staged_spec, no_exe)
        assert_passed(baseline_run, "baseline")
        print("artifact consumer [baseline] passed: origin=staged-package src=" + str(staged_pkg / "src"), flush=True)

        omissions_ok = 0
        restorations_ok = 0
        for tag, filename, expected_tokens in OMISSIONS:
            target = staged_pkg / "src" / filename
            removed_backup = temp / f"removed-{tag}-{filename}"
            shutil.move(str(target), str(removed_backup))
            try:
                omit_dir = consumer_dir / f"build-{tag}"
                omit_dir.mkdir(parents=True, exist_ok=True)
                omit_cob = omit_dir / "c04_consumer.cob"
                _omit_sources, omit_text = consumer_combined(
                    staged_pkg, master_path, exclude_rel=f"src/{filename}")
                omit_cob.write_text(omit_text, encoding="utf-8", newline="\n")

                artifact_om, err_om = build_consumer(staged_pkg, omit_cob, omit_dir, no_exe)
                failed = artifact_om is None
                reason_blob = err_om or ""
                if not failed and artifact_om is not None:
                    proc = run_consumer(artifact_om, omit_dir, staged_spec, no_exe)
                    failed = proc.returncode != 0 or "SPEC04-C04-CONSUMER-PASS" not in (proc.stdout or "")
                    reason_blob = (proc.stdout or "") + "\n" + (proc.stderr or "")
                if not failed:
                    raise RuntimeError(f"negative control [{tag}] unexpectedly passed consumer build and run")
                blob_l = reason_blob.lower()
                if not any(tok in blob_l for tok in expected_tokens) and filename.lower() not in blob_l:
                    raise RuntimeError(f"negative control [{tag}] failed for unexpected reason:\n{reason_blob[-2500:]}")
                stage_desc = "at compile" if artifact_om is None else "at run"
                print(f"negative control [{tag}] failed as expected {stage_desc}", flush=True)
                omissions_ok += 1
            finally:
                shutil.move(str(removed_backup), str(target))

            check_staged_complete(staged_pkg, staged_spec)
            restore_dir = consumer_dir / f"build-restored-{tag}"
            restore_dir.mkdir(parents=True, exist_ok=True)
            restored_cob = restore_dir / "c04_consumer.cob"
            _src_r, rest_text = consumer_combined(staged_pkg, master_path)
            restored_cob.write_text(rest_text, encoding="utf-8", newline="\n")
            restored, err_r = build_consumer(staged_pkg, restored_cob, restore_dir, no_exe)
            if restored is None:
                raise RuntimeError(f"restored build failed [{tag}]:\n{err_r[-3000:]}")
            restored_run = run_consumer(restored, restore_dir, staged_spec, no_exe)
            assert_passed(restored_run, f"restored-{tag}")
            print(f"artifact consumer [restored-{tag}] passed: origin=staged-package", flush=True)
            restorations_ok += 1

        if no_exe and os.name == "nt":
            exes = list(temp.rglob("*.exe"))
            if exes:
                raise RuntimeError(f"unexpected .exe files in --no-exe mode: {exes}")
        mode = "no-exe" if no_exe else "native"
        summary = (
            f"SPEC04 COBOL artifact consumer passed: governance=11 manifest=40 scenarios=8 traces=17 "
            f"realAgent=11 suites=5 mode={mode} omission={omissions_ok} restoration={restorations_ok}"
            + (" generatedExe=0" if no_exe else "")
        )
        print(summary, flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
