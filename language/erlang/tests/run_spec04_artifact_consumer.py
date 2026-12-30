from __future__ import annotations

import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parents[1]
VERSION = "0.25.0"


def environment() -> dict[str, str]:
    env = os.environ.copy()
    portable = [r"D:\dev\Erlang OTP\bin"]
    env["PATH"] = os.pathsep.join(
        [path for path in portable if Path(path).is_dir()] + [env.get("PATH", "")]
    )
    return env


def executable(name: str) -> str:
    found = shutil.which(name, path=environment()["PATH"])
    if not found:
        raise RuntimeError(f"missing tool: {name}")
    return found


def run(arguments: list[str], cwd: Path, env: dict[str, str], expect: int = 0) -> str:
    result = subprocess.run(
        arguments,
        cwd=cwd,
        env=env,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=300,
    )
    if result.returncode != expect:
        raise AssertionError(
            f"{arguments}: exit {result.returncode} (expected {expect})\n{result.stdout}"
        )
    return result.stdout


def assert_no_exe(root: Path) -> None:
    found = [str(path) for path in root.rglob("*") if path.suffix.lower() == ".exe"]
    assert not found, f"blocked_by_user_no_exe: generated executable artifacts: {found}"


def copy_tree(source: Path, target: Path, patterns: tuple[str, ...] | None = None) -> None:
    if patterns is None:
        shutil.copytree(
            source,
            target,
            ignore=shutil.ignore_patterns("__pycache__", "*.pyc", "*.exe"),
        )
        return
    target.mkdir(parents=True, exist_ok=True)
    for path in sorted(source.rglob("*")):
        if not path.is_file() or path.suffix.lower() == ".exe":
            continue
        relative = path.relative_to(source)
        if not any(path.match(pattern) for pattern in patterns):
            continue
        destination = target / relative
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, destination)


def stage(install: Path) -> None:
    copy_tree(ROOT / "src", install / "src", ("*.erl", "*.hrl", "*.app.src"))
    copy_tree(ROOT / "tool", install / "tool", ("*.erl",))
    copy_tree(ROOT / "tests", install / "tests", ("praxo_spec04_*.erl",))
    for name in ("contract-0.4.0", "portable-config"):
        copy_tree(REPO / "spec" / name, install / "spec" / name)


def compile_install(install: Path) -> None:
    erlc = executable("erlc")
    ebin = install / "ebin"
    ebin.mkdir(parents=True, exist_ok=True)
    sources = sorted((install / "src").rglob("*.erl"))
    sources += sorted((install / "tool").rglob("*.erl"))
    run(
        [erlc, "-I", str(install / "src"), "-o", str(ebin)]
        + [str(path) for path in sources],
        install,
        environment(),
    )
    test_ebin = install / "test_ebin"
    test_ebin.mkdir(parents=True, exist_ok=True)
    tests = sorted((install / "tests").glob("praxo_spec04_*.erl"))
    run(
        [erlc, "-I", str(install / "src"), "-o", str(test_ebin)]
        + [str(path) for path in tests],
        install,
        environment(),
    )


def consumer_environment(install: Path, work: Path) -> dict[str, str]:
    env = environment()
    env.pop("ERL_LIBS", None)
    env["PRAXO_ARTIFACT_INSTALL"] = str(install)
    env["PRAXO_SPEC_ROOT"] = str(install / "spec")
    temp = work / "runtime-tmp"
    temp.mkdir(parents=True, exist_ok=True)
    env["PRAXO_SPEC04_TMP"] = str(temp)
    return env


def run_suite(install: Path, work: Path, module: str, expect: int = 0) -> str:
    env = consumer_environment(install, work)
    return run(
        [
            executable("erl"),
            "-noshell",
            "-pa",
            str(install / "ebin"),
            "-pa",
            str(install / "test_ebin"),
            "-eval",
            f"{module}:run().",
            "-s",
            "init",
            "stop",
        ],
        work,
        env,
        expect=expect,
    )


def consume(install: Path, work: Path) -> dict[str, str]:
    outputs: dict[str, str] = {}
    outputs["consumer"] = run_suite(install, work, "praxo_spec04_consumer")
    assert "version/spec/origin and allow/deny passed" in outputs["consumer"], outputs["consumer"]
    suites = {
        "governance": ("praxo_spec04_governance", "common=11 passed", "edge checks=4 passed"),
        "config": ("praxo_spec04_config", "manifest=40 cases=8 passed", "strict input edge checks=16"),
        "delegation": ("praxo_spec04_delegation", "traces=17 passed", None),
        "delegation_agent": (
            "praxo_spec04_delegation_agent",
            "real Agent tests=11 concurrency=1 invalid-root checks=9 passed",
            None,
        ),
        "lifecycle": ("praxo_spec04_lifecycle", "checks=6", None),
    }
    for name, (module, required, extra) in suites.items():
        output = run_suite(install, work, module)
        assert required in output, f"{name} missing {required!r}\n{output}"
        if extra:
            assert extra in output, f"{name} missing {extra!r}\n{output}"
        outputs[name] = output
    return outputs


def main() -> int:
    preferred = Path(r"D:\Users\hanhw1\AppData\Local\Temp\opencode")
    with tempfile.TemporaryDirectory(
        prefix="erlang-spec04-artifact-", dir=preferred if preferred.is_dir() else None
    ) as folder:
        work = Path(folder)
        assert not work.is_relative_to(REPO), "consumer workspace must be outside checkout"
        install = work / "installed" / f"praxo_core-{VERSION}"
        stage(install)
        compile_install(install)
        assert_no_exe(work)
        outputs = consume(install, work)
        for line in outputs["config"].splitlines():
            if line.startswith("spec04 "):
                print(line)
        print("isolated artifact version/spec/origin and full native suites passed")
        broken = work / "broken" / f"praxo_core-{VERSION}"
        shutil.copytree(install, broken)
        (broken / "ebin" / "praxo_contract04_config.beam").unlink()
        negative = run(
            [
                executable("erl"),
                "-noshell",
                "-pa",
                str(broken / "ebin"),
                "-pa",
                str(broken / "test_ebin"),
                "-eval",
                "praxo_spec04_consumer:run().",
                "-s",
                "init",
                "stop",
            ],
            work,
            consumer_environment(broken, work),
            expect=1,
        )
        assert "praxo_contract04_config" in negative, negative
        assert_no_exe(work)
        print(
            "omission negative control passed: removed praxo_contract04_config.beam "
            "-> nonzero failure"
        )
        consume(install, work)
        assert_no_exe(work)
        print(
            "artifact checks: version=1 spec=1 origin=9 governance=11 manifest=40 "
            "config=8 traces=17 realAgent=11 concurrency=1 lifecycle=6 omission=1"
        )
    return 0


if __name__ == "__main__":
    sys.exit(main())
