from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent.parent

MODULE_RE = re.compile(r"^defmodule\s+([A-Za-z_][A-Za-z0-9_.]*)\s+do")
DEF_RE = re.compile(r"^\s{2}def\s+([a-z_][A-Za-z0-9_!?]*)")


def candidate_version() -> str:
    version = (ROOT / "CANDIDATE_VERSION").read_text(encoding="utf-8").strip()
    source = (ROOT / "lib" / "praxo" / "candidate.ex").read_text(encoding="utf-8")
    match = re.search(r'def version,\s*do:\s*"([^"]+)"', source)
    if not match or match.group(1) != version:
        raise ValueError("candidate version metadata mismatch")
    return version


def snapshot(candidate: bool) -> str:
    version = (
        candidate_version()
        if candidate
        else (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    )
    source = (ROOT / "conformance" / "contract.exs").read_text(encoding="utf-8")
    match = re.search(r'@spec_version\s+"([^"]+)"', source)
    if not match:
        raise ValueError("missing Elixir contract version")
    spec = match.group(1)
    entries: set[str] = set()
    paths = sorted((ROOT / "lib" / "praxo").rglob("*.ex"))
    if not candidate:
        paths = [path for path in paths if not path.name.startswith("candidate")]
    for path in paths:
        module = ""
        for raw in path.read_text(encoding="utf-8").splitlines():
            module_match = MODULE_RE.match(raw)
            if module_match:
                module = module_match.group(1)
                entries.add(module)
                continue
            definition = DEF_RE.match(raw)
            if definition and module:
                entries.add(f"{module}.{definition.group(1)}")
    header = [
        f"# PRAXO-CORE Elixir API {version}",
        f"# SPEC_VERSION {spec}",
    ]
    if candidate:
        header.append("# Candidate only; target execution contract 0.3.0; not accepted")
    return "\n".join(
        [
            *header,
            "",
            *sorted(entries),
            "",
        ]
    )


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--candidate", action="store_true")
    args = parser.parse_args()
    version = (
        candidate_version()
        if args.candidate
        else (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    )
    target = ROOT / "api" / f"{version}.txt"
    content = snapshot(args.candidate)
    if args.check:
        if not target.exists():
            print(f"missing snapshot: {target}", file=sys.stderr)
            return 1
        if target.read_text(encoding="utf-8") != content:
            print(f"snapshot is stale: {target}", file=sys.stderr)
            return 1
        print(f"snapshot is current: {target}")
        return 0
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(content, encoding="utf-8", newline="\n")
    print(f"wrote {target}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
