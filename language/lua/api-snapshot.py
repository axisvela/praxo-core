from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent.parent

FUNC_RE = re.compile(r"function\s+M\.([A-Za-z_][A-Za-z0-9_]*)")
ASSIGN_RE = re.compile(r"M\.([A-Za-z_][A-Za-z0-9_]*)\s*=\s*function")
CONST_RE = re.compile(r"M\.([A-Za-z_][A-Za-z0-9_]*)\s*=")
CANDIDATE_FILE = ROOT / "praxo" / "candidate.lua"
CANDIDATE_DIR = ROOT / "praxo" / "candidate"


def is_candidate_path(path: Path) -> bool:
    return path == CANDIDATE_FILE or CANDIDATE_DIR in path.parents


def snapshot(candidate: bool) -> str:
    released = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    version_file = "CANDIDATE_VERSION" if candidate else "VERSION"
    version = (ROOT / version_file).read_text(encoding="utf-8").strip()
    source = (ROOT / "praxo" / "spec.lua").read_text(encoding="utf-8")
    match = re.search(r'version\s*=\s*"([^"]+)"', source)
    if not match:
        raise ValueError("missing Lua contract version")
    spec = match.group(1)
    entries: set[str] = set()
    for path in sorted((ROOT / "praxo").rglob("*.lua")):
        for raw in path.read_text(encoding="utf-8").splitlines():
            line = raw.strip()
            for pattern in (FUNC_RE, ASSIGN_RE):
                match = pattern.match(line)
                if match:
                    entries.add(match.group(1))
                    break
            else:
                match = CONST_RE.match(line)
                if match and match.group(1).isupper():
                    entries.add(match.group(1))
    header = [
        f"# PRAXO-CORE Lua API {version}",
        f"# SPEC_VERSION {spec}",
    ]
    if candidate and version != released:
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
