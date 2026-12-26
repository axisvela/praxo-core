"""Local SPEC 0.4.0 COBOL runner using GnuCOBOL modules (cobc -m) and cobcrun.

Never creates .exe files: compiles each COBOL program unit as a loadable module
(.dll on Windows, .so on POSIX) into an isolated temporary directory and runs the
main module through GnuCOBOL's cobcrun.
"""
from __future__ import annotations

import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

TESTS_DIR = Path(__file__).resolve().parent
PACKAGE = TESTS_DIR.parent
REPO = PACKAGE.parents[1].resolve()

BASE_AGENT_SOURCES = ("src/agent.cob", "src/execution.cob")
CONTRACT04_SOURCES = (
    "src/json-parse.cob", "src/json-string.cob", "src/json-quote.cob",
    "src/json-generate.cob", "src/utf8.cob",
    "src/contract04-parse.cob", "src/contract04-schema.cob",
    "src/contract04-schema-extra.cob", "src/contract04-semantics.cob",
    "src/contract04-validate.cob", "src/contract04-sha256.cob",
    "src/contract04-legacy.cob", "src/contract04-lifecycle.cob",
    "src/contract04-preflight.cob", "src/contract04-config.cob",
)
DELEGATION_SOURCES = (
    "src/json-parse.cob", "src/json-string.cob", "src/json-quote.cob",
    "src/json-generate.cob", "src/utf8.cob",
    "src/contract04-delegation.cob",
    "src/contract04-dlg-tree.cob",
    "src/contract04-dlg-auth.cob",
    "src/contract04-dlg-json.cob",
    "src/contract04-dlg-agent.cob",
    "src/contract04-dlg-model.cob",
    "src/contract04-dlg-tool.cob",
    "src/contract04-dlg-gate.cob",
    "src/contract04-dlg-cancel.cob",
)
CANDIDATE_SOURCES = (
    "src/candidate-errors.cob", "src/candidate-project.cob",
    "src/candidate-validate.cob", "src/candidate-model.cob",
    "src/candidate-run.cob",
)
TEST_JSON_SOURCES = (
    "tests/spec04-json.cob", "tests/spec04-json-out.cob",
    "tests/spec04-json-eq.cob", "tests/spec04-json-merge.cob",
    "tests/spec04-text.cob",
)


def find_cobc() -> str:
    candidates = [os.environ.get("COBC"), shutil.which("cobc"),
                  r"D:\dev\gnucobol\bin\cobc.exe"]
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return str(Path(candidate).resolve())
    raise RuntimeError("GnuCOBOL cobc not found; set COBC or add it to PATH")


def find_cobcrun() -> str:
    candidates = [os.environ.get("COBCRUN"), shutil.which("cobcrun"),
                  r"D:\dev\gnucobol\bin\cobcrun.exe"]
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return str(Path(candidate).resolve())
    raise RuntimeError("GnuCOBOL cobcrun not found; set COBCRUN or add it to PATH")


def make_env(cobc_path: str, module_dir: Path, spec_root: Path | None = None) -> dict[str, str]:
    env = os.environ.copy()
    for key in list(env):
        if "proxy" in key.lower():
            env.pop(key)
    cobc_file = Path(cobc_path).resolve()
    env["PATH"] = str(cobc_file.parent) + os.pathsep + env.get("PATH", "")
    toolchain = cobc_file.parent.parent
    if (toolchain / "config" / "default.conf").is_file():
        env["COB_CONFIG_DIR"] = str(toolchain / "config")
    if (toolchain / "copy").is_dir():
        env["COB_COPY_DIR"] = str(toolchain / "copy")
    if os.name == "nt":
        inc_dir = toolchain / "include"
        lib_dir = toolchain / "lib"
        if inc_dir.is_dir():
            env["COB_CFLAGS"] = f'-I"{inc_dir}" ' + env.get("COB_CFLAGS", "")
        if lib_dir.is_dir():
            env["COB_LDFLAGS"] = f'-L"{lib_dir}" ' + env.get("COB_LDFLAGS", "")
    env["TMP"] = str(module_dir)
    env["TEMP"] = str(module_dir)
    env["TMPDIR"] = str(module_dir)
    env["COB_LIBRARY_PATH"] = str(module_dir)
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    env["NO_PROXY"] = "*"
    if spec_root is not None:
        env["PRAXO_SPEC_ROOT"] = str(spec_root.resolve())
    return env


def extract_units(source_paths: list[Path]) -> dict[str, str]:
    units: dict[str, str] = {}
    pat = re.compile(r"(?im)^\s*identification\s+division\.\s*$")
    pid_pat = re.compile(r"(?im)^\s*program-id\.\s*([A-Za-z0-9-]+)")
    for path in source_paths:
        text = Path(path).read_text(encoding="utf-8")
        matches = list(pat.finditer(text))
        if not matches:
            raise RuntimeError(f"no program-id found in {path}")
        for idx, m in enumerate(matches):
            end = matches[idx + 1].start() if idx + 1 < len(matches) else len(text)
            block = text[m.start():end].strip()
            # Trim any trailing end program of previous block boundaries cleanly:
            # Since next block starts at its own 'identification division.', block includes full program text.
            pm = pid_pat.search(block)
            if not pm:
                raise RuntimeError(f"missing PROGRAM-ID in unit from {path}")
            pid = pm.group(1)
            if pid in units:
                raise RuntimeError(f"duplicate program-id {pid} across test sources ({path})")
            units[pid] = "       >>source format free\n" + block + "\n"
    return units


def build_modules(sources: list[Path], module_dir: Path, include_dirs: list[Path],
                  env: dict[str, str], cobc: str, strict_warn: bool = False) -> list[str]:
    module_dir.mkdir(parents=True, exist_ok=True)
    (module_dir / "src").mkdir(exist_ok=True)
    units = extract_units(sources)
    order = sorted(units.keys())
    for pid in order:
        unit_path = module_dir / "src" / f"{pid}.cob"
        unit_path.write_text(units[pid], encoding="utf-8", newline="\n")
        out = module_dir / (f"{pid}.dll" if os.name == "nt" else f"{pid}.so")
        cmd = [cobc, "-m", "-free", "-debug", "-Wall"]
        for d in include_dirs:
            cmd += ["-I", str(d)]
        cmd += ["-o", str(out), str(unit_path)]
        proc = subprocess.run(cmd, cwd=str(module_dir), env=env, stdin=subprocess.DEVNULL,
                              capture_output=True, text=True, errors="replace", timeout=180)
        if proc.returncode != 0:
            raise RuntimeError(f"COBOL module compile failed for {pid}:\n{proc.stdout}\n{proc.stderr}")
    return order


def run_module(module_dir: Path, main_pid: str, env: dict[str, str],
               cobcrun: str, cwd: Path | None = None, timeout: int = 180) -> subprocess.CompletedProcess[str]:
    run_env = dict(env)
    run_env["COB_LIBRARY_PATH"] = str(module_dir)
    run_cwd = cwd if cwd is not None else module_dir
    try:
        return subprocess.run([cobcrun, main_pid], cwd=str(run_cwd), env=run_env,
                              stdin=subprocess.DEVNULL, capture_output=True,
                              text=True, errors="replace", timeout=timeout)
    except subprocess.TimeoutExpired as exc:
        out = exc.stdout or ""
        err = exc.stderr or ""
        if isinstance(out, bytes):
            out = out.decode("utf-8", errors="replace")
        if isinstance(err, bytes):
            err = err.decode("utf-8", errors="replace")
        sys.stdout.write(out)
        sys.stderr.write(err)
        raise RuntimeError(f"suite {main_pid} timed out after {timeout}s") from exc


def resolve_sources(package_root: Path, rels: tuple[str, ...] | list[str]) -> list[Path]:
    out: list[Path] = []
    for rel in rels:
        p = Path(rel)
        out.append(p if p.is_absolute() else package_root / p)
    return out


def run_local_suite(package_root: Path, main_pid: str, suite_rels: list[str],
                    runtime_rels: list[str] | tuple[str, ...],
                    spec_root: Path | None = None, include_dirs: list[Path] | None = None,
                    extra_paths: list[Path] | None = None) -> subprocess.CompletedProcess[str]:
    cobc = find_cobc()
    cobcrun = find_cobcrun()
    temp_parent = os.environ.get("PRAXO_TEST_TEMP") or None
    with tempfile.TemporaryDirectory(prefix="praxo-cobol-local-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        module_dir = temp / "modules"
        sources = resolve_sources(package_root, list(suite_rels) + list(runtime_rels))
        if extra_paths:
            sources.extend(extra_paths)
        incdirs = include_dirs if include_dirs is not None else [
            package_root / "copy", package_root / "tests", package_root / "src" / "internal",
        ]
        env = make_env(cobc, module_dir, spec_root)
        build_modules(sources, module_dir, incdirs, env, cobc)
        proc = run_module(module_dir, main_pid, env, cobcrun, cwd=temp)
        sys.stdout.write(proc.stdout)
        if proc.stderr:
            sys.stderr.write(proc.stderr)
        if os.name == "nt":
            exes = list(temp.rglob("*.exe"))
            if exes:
                raise RuntimeError(f"unexpected .exe created in local no-exe run: {exes}")
        if proc.returncode != 0:
            raise RuntimeError(f"suite {main_pid} failed rc={proc.returncode}")
        return proc


def native_suites() -> dict[str, tuple[str, list[str], tuple[str, ...]]]:
    suites: dict[str, tuple[str, list[str], tuple[str, ...]]] = {
        "spec04-governance-tests": (
            "spec04-governance-tests",
            ["tests/spec04-governance.cob"],
            tuple(BASE_AGENT_SOURCES) + TEST_JSON_SOURCES,
        ),
    }
    suites["spec04-configuration-tests"] = (
        "spec04-configuration-tests",
        ["tests/spec04-configuration.cob", "tests/spec04-host-hooks.cob"],
        tuple(CONTRACT04_SOURCES) + tuple(BASE_AGENT_SOURCES) + tuple(CANDIDATE_SOURCES) + TEST_JSON_SOURCES,
    )
    suites["spec04-lifecycle-tests"] = (
        "spec04-lifecycle-tests",
        ["tests/spec04-lifecycle.cob", "tests/spec04-host-hooks.cob"],
        tuple(CONTRACT04_SOURCES) + tuple(BASE_AGENT_SOURCES) + tuple(CANDIDATE_SOURCES) + TEST_JSON_SOURCES,
    )
    suites["spec04-delegation-tests"] = (
        "spec04-delegation-tests",
        ["tests/spec04-delegation.cob"],
        tuple(DELEGATION_SOURCES) + ("src/agent.cob", "src/execution.cob") + TEST_JSON_SOURCES,
    )
    suites["spec04-delegation-agent-tests"] = (
        "spec04-dlg-agent-tests",
        ["tests/spec04-delegation-agent.cob"],
        tuple(DELEGATION_SOURCES) + ("src/agent.cob", "src/execution.cob") + TEST_JSON_SOURCES,
    )
    return suites


def main() -> int:
    pkg = PACKAGE
    spec_root = REPO / "spec"
    suites = native_suites()
    only = sys.argv[1] if len(sys.argv) > 1 else None
    ran = 0
    for name, (main_pid, test_rels, rt_rels) in suites.items():
        if only and only != name:
            continue
        print(f"=== COBOL local no-exe suite {name} ===", flush=True)
        run_local_suite(pkg, main_pid, test_rels, list(rt_rels), spec_root=spec_root)
        ran += 1
    print(f"COBOL spec04 local no-exe suites passed: count={ran} generatedExe=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
