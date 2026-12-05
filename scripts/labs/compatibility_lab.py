from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import platform
import shutil
import subprocess
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from uuid import uuid4


ROOT = Path(__file__).resolve().parents[2]
DEFAULT_OUTPUT = ROOT / "build" / "compatibility-lab"
SCHEMA = "praxo-compatibility-lab-1"
OUTPUT_TAIL = 4000
DEFAULT_LANGUAGES = ("python", "typescript", "java", "rust")


def utc_now() -> str:
    return dt.datetime.now(dt.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


def new_run_id() -> str:
    stamp = dt.datetime.now(dt.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    return f"{stamp}-{uuid4().hex[:8]}"


def decode_output(value: object) -> str:
    if value is None:
        return ""
    if isinstance(value, bytes):
        return value.decode("utf-8", "replace")
    return str(value)


@dataclass(frozen=True)
class Command:
    label: str
    argv: tuple[str, ...]
    cwd: Path


@dataclass(frozen=True)
class Language:
    key: str
    name: str
    version: tuple[str, ...]
    install: tuple[Command, ...]
    run: tuple[Command, ...]


def command(label: str, cwd: Path, *argv: str) -> Command:
    return Command(label, tuple(argv), cwd)


def typescript_install(typescript_dir: Path) -> tuple[Command, ...]:
    commands = [command("npm ci", typescript_dir, "npm", "ci")]
    kelivela = os.environ.get("PRAXO_KELIVELA_SDK")
    if kelivela:
        commands.append(
            command(
                "install kelivela sdk",
                typescript_dir,
                "npm",
                "install",
                "--no-save",
                "--no-audit",
                "--no-fund",
                kelivela,
            )
        )
    return tuple(commands)


def language_definitions() -> dict[str, Language]:
    python_dir = ROOT / "language" / "python"
    typescript_dir = ROOT / "language" / "typescript"
    java_dir = ROOT / "language" / "java"
    rust_dir = ROOT / "language" / "rust"
    fortran_dir = ROOT / "language" / "fortran"
    cobol_dir = ROOT / "language" / "cobol"
    return {
        "python": Language(
            "python",
            "Python",
            (sys.executable, "--version"),
            (),
            (
                command("conformance", python_dir, sys.executable, "conformance/run.py"),
                command("api snapshot", python_dir, sys.executable, "api-snapshot.py", "--check"),
                command("api signatures", python_dir, sys.executable, "api-signatures.py", "--check"),
            ),
        ),
        "typescript": Language(
            "typescript",
            "TypeScript",
            ("node", "--version"),
            typescript_install(typescript_dir),
            (
                command("build", typescript_dir, "npm", "run", "build"),
                command("api check", typescript_dir, "npm", "run", "api:check"),
                command("conformance", typescript_dir, "npm", "run", "conformance"),
            ),
        ),
        "java": Language(
            "java",
            "Java",
            ("java", "-version"),
            (),
            (
                command("package", java_dir, "mvn", "-q", "-DskipTests", "package"),
                command(
                    "api snapshot",
                    java_dir,
                    "java",
                    "-cp",
                    "target/classes",
                    "com.axisvela.praxo.conformance.ApiSnapshot",
                    "--check",
                ),
                command(
                    "conformance",
                    java_dir,
                    "java",
                    "-cp",
                    "target/classes",
                    "com.axisvela.praxo.conformance.Run",
                ),
            ),
        ),
        "rust": Language(
            "rust",
            "Rust",
            ("cargo", "--version"),
            (),
            (
                command(
                    "conformance",
                    rust_dir,
                    "cargo",
                    "run",
                    "--quiet",
                    "--bin",
                    "conformance",
                ),
                command("api snapshot", rust_dir, sys.executable, "api-snapshot.py", "--check"),
            ),
        ),
        "fortran": Language(
            "fortran",
            "Fortran",
            ("gfortran", "--version"),
            (),
            (command("tests", fortran_dir, sys.executable, "run-tests.py"),),
        ),
        "cobol": Language(
            "cobol",
            "COBOL",
            ("cobc", "--version"),
            (),
            (command("tests", cobol_dir, sys.executable, "run-tests.py"),),
        ),
    }


def git_metadata() -> dict[str, object]:
    try:
        sha = subprocess.run(
            ["git", "rev-parse", "HEAD"],
            cwd=ROOT,
            check=True,
            capture_output=True,
            text=True,
            timeout=30,
        ).stdout.strip()
        dirty = bool(
            subprocess.run(
                ["git", "status", "--porcelain"],
                cwd=ROOT,
                check=True,
                capture_output=True,
                text=True,
                timeout=30,
            ).stdout.strip()
        )
        return {"sha": sha, "dirty": dirty}
    except (OSError, subprocess.SubprocessError):
        return {"sha": None, "dirty": None}


def tail(value: str) -> str:
    value = value or ""
    if len(value) <= OUTPUT_TAIL:
        return value
    return value[-OUTPUT_TAIL:]


def resolve_executable(argv: tuple[str, ...]) -> str | None:
    if not argv:
        return None
    if Path(argv[0]).is_absolute():
        return argv[0] if Path(argv[0]).is_file() else None
    return shutil.which(argv[0])


def executable_available(argv: tuple[str, ...]) -> bool:
    return resolve_executable(argv) is not None


def run_command(item: Command, timeout: float) -> dict[str, object]:
    started = time.monotonic()
    executable = resolve_executable(item.argv)
    if executable is None:
        return {
            "label": item.label,
            "argv": list(item.argv),
            "cwd": str(item.cwd),
            "status": "skipped",
            "exit_code": None,
            "duration_ms": 0,
            "stdout": "",
            "stderr": "",
            "reason": f"executable not found: {item.argv[0]}",
        }
    if not item.cwd.is_dir():
        return {
            "label": item.label,
            "argv": list(item.argv),
            "cwd": str(item.cwd),
            "status": "skipped",
            "exit_code": None,
            "duration_ms": 0,
            "stdout": "",
            "stderr": "",
            "reason": f"working directory not found: {item.cwd}",
        }
    try:
        completed = subprocess.run(
            [executable, *item.argv[1:]],
            cwd=item.cwd,
            capture_output=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout,
        )
        status = "passed" if completed.returncode == 0 else "failed"
        return {
            "label": item.label,
            "argv": list(item.argv),
            "cwd": str(item.cwd),
            "status": status,
            "exit_code": completed.returncode,
            "duration_ms": int((time.monotonic() - started) * 1000),
            "stdout": tail(completed.stdout),
            "stderr": tail(completed.stderr),
            "reason": None,
        }
    except subprocess.TimeoutExpired as error:
        return {
            "label": item.label,
            "argv": list(item.argv),
            "cwd": str(item.cwd),
            "status": "failed",
            "exit_code": None,
            "duration_ms": int((time.monotonic() - started) * 1000),
            "stdout": tail(decode_output(error.stdout)),
            "stderr": tail(decode_output(error.stderr)),
            "reason": f"timeout after {timeout}s",
        }
    except OSError as error:
        return {
            "label": item.label,
            "argv": list(item.argv),
            "cwd": str(item.cwd),
            "status": "failed",
            "exit_code": None,
            "duration_ms": int((time.monotonic() - started) * 1000),
            "stdout": "",
            "stderr": "",
            "reason": str(error),
        }


def not_run(item: Command, reason: str) -> dict[str, object]:
    return {
        "label": item.label,
        "argv": list(item.argv),
        "cwd": str(item.cwd),
        "status": "not_run",
        "exit_code": None,
        "duration_ms": 0,
        "stdout": "",
        "stderr": "",
        "reason": reason,
    }


def version_text(argv: tuple[str, ...], timeout: float) -> str:
    executable = resolve_executable(argv)
    if executable is None:
        return "unavailable"
    try:
        completed = subprocess.run(
            [executable, *argv[1:]],
            capture_output=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout,
        )
        output = (completed.stdout or "").strip() or (completed.stderr or "").strip()
        return output.splitlines()[0] if output else "unknown"
    except (OSError, subprocess.SubprocessError, IndexError):
        return "unknown"


def run_language(
    item: Language,
    timeout: float,
    install: bool,
) -> dict[str, object]:
    commands: list[dict[str, object]] = []
    if install:
        for setup in item.install:
            result = run_command(setup, timeout)
            commands.append(result)
            if result["status"] != "passed":
                reason = "not run because setup did not pass"
                commands.extend(not_run(step, reason) for step in item.run)
                return language_result(item, commands, timeout)
    for index, step in enumerate(item.run):
        result = run_command(step, timeout)
        commands.append(result)
        if result["status"] != "passed":
            reason = "not run because a previous command did not pass"
            commands.extend(not_run(rest, reason) for rest in item.run[index + 1:])
            break
    return language_result(item, commands, timeout)


def language_result(
    item: Language,
    commands: list[dict[str, object]],
    timeout: float,
) -> dict[str, object]:
    statuses = [str(entry["status"]) for entry in commands]
    if "failed" in statuses:
        status = "failed"
    elif "skipped" in statuses:
        status = "skipped"
    elif "not_run" in statuses:
        status = "not_run"
    else:
        status = "passed"
    reason = next(
        (entry.get("reason") for entry in commands if entry.get("reason")),
        None,
    )
    return {
        "key": item.key,
        "name": item.name,
        "status": status,
        "version": version_text(item.version, timeout),
        "commands": commands,
        "reason": reason,
    }


def summarize(results: list[dict[str, object]]) -> dict[str, int]:
    return {
        "total": len(results),
        "passed": sum(1 for result in results if result["status"] == "passed"),
        "failed": sum(1 for result in results if result["status"] == "failed"),
        "skipped": sum(1 for result in results if result["status"] == "skipped"),
        "not_run": sum(1 for result in results if result["status"] == "not_run"),
        "commands_not_run": sum(
            1
            for result in results
            for command in result.get("commands", [])
            if command.get("status") == "not_run"
        ),
    }


def build_report(
    selected: list[str],
    results: list[dict[str, object]],
    run_id: str,
    started_at: str,
    finished_at: str,
    repository: dict[str, object],
) -> dict[str, object]:
    return {
        "schema": SCHEMA,
        "run_id": run_id,
        "started_at": started_at,
        "finished_at": finished_at,
        "repository": repository,
        "environment": {
            "platform": platform.platform(),
            "python": sys.version.split()[0],
        },
        "selection": selected,
        "languages": results,
        "summary": summarize(results),
    }


def markdown_report(report: dict[str, object]) -> str:
    repository = report["repository"]
    summary = report["summary"]
    lines = [
        "# PRAXO-CORE Compatibility Lab",
        "",
        f"- Run: `{report.get('run_id', 'unknown')}`",
        f"- Started: `{report.get('started_at', 'unknown')}`",
        f"- Finished: `{report.get('finished_at', 'unknown')}`",
        f"- Repository: `{repository.get('sha') or 'unknown'}`"
        f" ({'dirty' if repository.get('dirty') else 'clean' if repository.get('dirty') is False else 'unknown'})",
        f"- Platform: `{report['environment']['platform']}`",
        f"- Summary: {summary['passed']} passed, {summary['failed']} failed, "
        f"{summary['skipped']} skipped, {summary['not_run']} not run of {summary['total']}",
        "",
        "| Language | Status | Toolchain | Detail |",
        "| --- | --- | --- | --- |",
    ]
    for result in report["languages"]:
        detail = result.get("reason") or " ".join(
            str(entry["label"]) for entry in result["commands"]
        )
        lines.append(
            f"| {result['name']} | {result['status']} | `{result['version']}` | {detail} |"
        )
    lines.extend(
        [
            "",
            "This report covers deterministic contract conformance only. It is not",
            "provider, production, or security verification.",
        ]
    )
    return "\n".join(lines) + "\n"


def write_report(report: dict[str, object], output_dir: Path) -> Path:
    run_id = str(report["run_id"])
    run_dir = output_dir / run_id
    run_dir.mkdir(parents=True, exist_ok=True)
    report_path = run_dir / "report.json"
    report_path.write_text(
        json.dumps(report, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
        newline="\n",
    )
    (run_dir / "report.md").write_text(
        markdown_report(report),
        encoding="utf-8",
        newline="\n",
    )
    (output_dir / "latest.json").write_text(
        json.dumps({"run_id": run_id, "report": f"{run_id}/report.json"}) + "\n",
        encoding="utf-8",
        newline="\n",
    )
    return report_path


def exit_code(report: dict[str, object], strict: bool) -> int:
    summary = report["summary"]
    if summary["failed"]:
        return 1
    if strict and summary["skipped"]:
        return 1
    return 0


def parse_languages(value: str, available: dict[str, Language]) -> list[str]:
    selected = [item.strip() for item in value.split(",") if item.strip()]
    unknown = [item for item in selected if item not in available]
    if unknown:
        raise ValueError(f"unknown language: {', '.join(unknown)}")
    if not selected:
        raise ValueError("at least one language is required")
    return selected


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Run deterministic Core conformance and write a compatibility report"
    )
    parser.add_argument(
        "--languages",
        default=",".join(DEFAULT_LANGUAGES),
        help="comma-separated languages",
    )
    parser.add_argument("--output-dir", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--timeout", type=float, default=300.0)
    parser.add_argument("--install", action="store_true")
    parser.add_argument("--strict", action="store_true")
    args = parser.parse_args(argv)

    available = language_definitions()
    try:
        selected = parse_languages(args.languages, available)
    except ValueError as error:
        parser.error(str(error))

    run_id = new_run_id()
    started_at = utc_now()
    repository = git_metadata()
    results = [
        run_language(available[key], args.timeout, args.install) for key in selected
    ]
    finished_at = utc_now()
    report = build_report(
        selected, results, run_id, started_at, finished_at, repository
    )
    report_path = write_report(report, args.output_dir)
    summary = report["summary"]
    print(
        f"compatibility lab: {summary['passed']} passed, "
        f"{summary['failed']} failed, {summary['skipped']} skipped, "
        f"{summary['not_run']} not run"
    )
    print(f"compatibility lab report: {report_path}")
    return exit_code(report, args.strict)


if __name__ == "__main__":
    raise SystemExit(main())
