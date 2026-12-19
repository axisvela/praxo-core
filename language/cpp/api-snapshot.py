from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent.parent
CANDIDATE = ROOT / "api" / "candidate.json"
CANDIDATE_HEADERS: set[str] = set()

TYPE_RE = re.compile(r"^(?:class|struct|enum class|enum)\s+([A-Za-z_][A-Za-z0-9_]*)")
USING_RE = re.compile(r"^using\s+([A-Za-z_][A-Za-z0-9_]*)\s*=")
FUNC_RE = re.compile(
    r"^[A-Za-z_][A-Za-z0-9_:<>,*&\s]*?\b([A-Za-z_][A-Za-z0-9_]*)\s*\("
)


def snapshot(include_candidate: bool) -> str:
    if include_candidate and json.loads(CANDIDATE.read_text(encoding="utf-8"))["status"] != "released":
        meta = json.loads(CANDIDATE.read_text(encoding="utf-8"))
        version = meta["candidateVersion"]
        spec = meta["targetSpecVersion"]
    else:
        version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
        source = (ROOT / "conformance" / "contract.hpp").read_text(encoding="utf-8")
        match = re.search(r'kSpecVersion\s*=\s*"([^"]+)"', source)
        if not match:
            raise ValueError("missing C++ contract version")
        spec = match.group(1)
    entries: set[str] = set()
    paths = sorted((ROOT / "include" / "praxo").glob("*.hpp"))
    if not include_candidate:
        paths = [path for path in paths if path.name not in CANDIDATE_HEADERS]
    for path in paths:
        for raw in path.read_text(encoding="utf-8").splitlines():
            line = raw.strip()
            if not line or line.startswith("//") or line.startswith("#"):
                continue
            match = TYPE_RE.match(line)
            if match:
                entries.add(match.group(1))
                continue
            match = USING_RE.match(line)
            if match:
                entries.add(f"using {match.group(1)}")
                continue
            if line.startswith("inline ") or line.startswith("static "):
                continue
            match = FUNC_RE.match(line)
            if match and "(" in line and (
                line.endswith(";") or line.endswith(")") or line.endswith("{")
            ):
                entries.add(match.group(1))
    return "\n".join(
        [
            f"# PRAXO-CORE C++ API {version}",
            f"# SPEC_VERSION {spec}",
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
    if args.candidate and json.loads(CANDIDATE.read_text(encoding="utf-8"))["status"] != "released":
        meta = json.loads(CANDIDATE.read_text(encoding="utf-8"))
        target = ROOT / "api" / meta["snapshot"]
    else:
        version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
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
