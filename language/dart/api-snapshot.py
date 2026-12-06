from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent.parent

TYPE_RE = re.compile(r"^(?:abstract\s+)?(class|enum|typedef)\s+([A-Za-z_][A-Za-z0-9_]*)")
FUNC_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_<>,? ]*\s+([a-zA-Z_][A-Za-z0-9_]*)\s*\(")


def snapshot(candidate: bool = False) -> str:
    version = (ROOT / ("CANDIDATE_VERSION" if candidate else "VERSION")).read_text(
        encoding="utf-8"
    ).strip()
    source = (ROOT / "conformance" / "run.dart").read_text(encoding="utf-8")
    match = re.search(r"const contractVersion = '([^']+)'", source)
    if not match:
        raise ValueError("missing Dart contract version")
    spec = match.group(1)
    entries: set[str] = set()
    for path in sorted((ROOT / "lib" / "src").rglob("*.dart")):
        relative = path.relative_to(ROOT / "lib" / "src")
        if not candidate and relative.parts and relative.parts[0] == "candidate":
            continue
        for raw in path.read_text(encoding="utf-8").splitlines():
            line = raw.strip()
            if not line or line.startswith("//") or line.startswith("@"):
                continue
            match = TYPE_RE.match(line)
            if match:
                entries.add(f"{match.group(1)} {match.group(2)}")
                continue
            if line.startswith("return ") or line.startswith("if "):
                continue
            match = FUNC_RE.match(line)
            if match and line.endswith("{") and not line.startswith("void _"):
                entries.add(f"function {match.group(1)}")
    header = [
        f"# PRAXO-CORE Dart API {version}",
        f"# SPEC_VERSION {spec}",
    ]
    if candidate:
        header.append(
            "# Candidate only; target execution contract 0.3.0; not accepted"
        )
    return "\n".join([*header, "", *sorted(entries), ""])


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--candidate", action="store_true")
    args = parser.parse_args()
    version = (
        ROOT / ("CANDIDATE_VERSION" if args.candidate else "VERSION")
    ).read_text(encoding="utf-8").strip()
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
