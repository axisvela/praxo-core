from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent.parent

PROC_RE = re.compile(r"^(?:proc|func|template|macro)\s+([A-Za-z_][A-Za-z0-9_]*)\*")
TYPE_RE = re.compile(r"^\s{2}([A-Za-z_][A-Za-z0-9_]*)\*\s*=")
LET_RE = re.compile(r"^(?:let|const)\s+([A-Za-z_][A-Za-z0-9_]*)\*")


def snapshot(candidate: bool) -> str:
    released_version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    version = (
        (ROOT / "CANDIDATE_VERSION").read_text(encoding="utf-8").strip()
        if candidate
        else released_version
    )
    source = (ROOT / "conformance" / "contract.nim").read_text(encoding="utf-8")
    match = re.search(r'const praxoSpecVersion\* = "([^"]+)"', source)
    if not match:
        raise ValueError("missing Nim contract version")
    spec = match.group(1)
    entries: set[str] = set()
    paths = sorted((ROOT / "src" / "praxo").glob("*.nim"))
    paths += sorted((ROOT / "src" / "praxo" / "contract04").glob("*.nim"))
    paths += sorted((ROOT / "src" / "praxo" / "candidate").glob("*.nim"))
    paths.append(ROOT / "src" / "praxo.nim")
    for path in paths:
        for raw in path.read_text(encoding="utf-8").splitlines():
            line = raw.rstrip()
            for pattern in (PROC_RE, LET_RE):
                match = pattern.match(line)
                if match:
                    entries.add(match.group(1))
                    break
            else:
                match = TYPE_RE.match(line)
                if match:
                    entries.add(match.group(1))
    header = [
        f"# PRAXO-CORE Nim API {version}",
        f"# SPEC_VERSION {spec}",
    ]
    if candidate and version != released_version:
        header.append("# Candidate only; target execution contract 0.3.0; not accepted")
    return "\n".join([*header, "", *sorted(entries), ""])


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--candidate", action="store_true")
    args = parser.parse_args()
    version_file = "CANDIDATE_VERSION" if args.candidate else "VERSION"
    version = (ROOT / version_file).read_text(encoding="utf-8").strip()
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
