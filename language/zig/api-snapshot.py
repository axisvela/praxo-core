from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent.parent

PUB_RE = re.compile(r"^pub (?:const|fn)\s+([A-Za-z_][A-Za-z0-9_]*)")


def snapshot(candidate: bool) -> tuple[str, str]:
    released_version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    version_file = "CANDIDATE_VERSION" if candidate else "VERSION"
    version = (ROOT / version_file).read_text(encoding="utf-8").strip()
    source = (ROOT / "src" / "conformance.zig").read_text(encoding="utf-8")
    match = re.search(r'const praxo_spec_version = "([^"]+)"', source)
    if not match:
        raise ValueError("missing Zig contract version")
    spec = match.group(1)
    excluded = {
        "conformance.zig",
        "kelivela.zig",
        "portable_config.zig",
        "portable_shared_config.zig",
        "portable_shared_validation.zig",
        "portable_shared_test.zig",
        "http_budget.zig",
        "http_integration_driver.zig",
        "spec04_test.zig",
        "spec04_support.zig",
        "spec04_governance.zig",
        "spec04_configuration.zig",
        "spec04_lifecycle.zig",
        "spec04_delegation.zig",
        "spec04_delegation_agent.zig",
        "spec04_noexe.zig",
    }
    entries: set[str] = set()
    files = sorted((ROOT / "src").glob("*.zig"))
    if not candidate:
        files += sorted((ROOT / "src" / "contract04").glob("*.zig"))
    for path in files:
        if path.name in excluded or path.name == "sync.zig":
            continue
        for raw in path.read_text(encoding="utf-8").splitlines():
            line = raw.strip()
            match = PUB_RE.match(line)
            if match:
                entries.add(match.group(1))
    header = [
        f"# PRAXO-CORE Zig API {version}",
        f"# SPEC_VERSION {spec}",
    ]
    if candidate and version != released_version:
        header.append("# Candidate only; target execution contract 0.3.0; not accepted")
    return "\n".join([*header, "", *sorted(entries), ""]), version


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--candidate", action="store_true")
    args = parser.parse_args()
    content, version = snapshot(args.candidate)
    target = ROOT / "api" / f"{version}.txt"
    if args.check:
        if not target.exists():
            print(f"missing snapshot: {target}", file=sys.stderr)
            return 1
        if target.read_text(encoding="utf-8").replace("\\r\\n", "\\n") != content:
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
