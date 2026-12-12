from __future__ import annotations

import argparse
import json
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[2]
VERSION = re.compile(r"\d+\.\d+\.\d+")


def git_tags(root: Path) -> set[str]:
    result = subprocess.run(
        ["git", "-C", str(root), "tag", "--list"],
        capture_output=True,
        text=True,
        check=False,
    )
    if result.returncode != 0:
        raise ValueError("cannot read git tags; rerun with --no-tags")
    return {line.strip() for line in result.stdout.splitlines() if line.strip()}


def validate(root: Path, check_tags: bool = True, tags: set[str] | None = None) -> None:
    spec = root / "spec"
    active = (spec / "SPEC_VERSION").read_text(encoding="utf-8").strip()
    if not VERSION.fullmatch(active):
        raise ValueError("invalid SPEC_VERSION")
    catalog = json.loads((spec / "contract-versions.json").read_text(encoding="utf-8"))
    versions = catalog.get("versions")
    if not isinstance(versions, dict) or not versions:
        raise ValueError("contract versions must not be empty")
    if active not in versions:
        raise ValueError("SPEC_VERSION is not in contract-versions.json")
    bindings = json.loads((spec / "implementation-bindings.json").read_text(encoding="utf-8"))
    groups = bindings.get("releaseGroups")
    if not isinstance(groups, list) or not groups:
        raise ValueError("implementation bindings must not be empty")
    active_group = False
    for group in groups:
        if not isinstance(group, dict):
            raise ValueError("invalid implementation binding group")
        version = group.get("specVersion")
        if version not in versions:
            raise ValueError(f"binding specVersion {version!r} is not in contract-versions.json")
        if version == active:
            active_group = True
    if not active_group:
        raise ValueError("no binding group for the active SPEC_VERSION")
    if not check_tags:
        return
    if tags is None:
        tags = git_tags(root)
    expected = f"spec/v{active}"
    if expected not in tags:
        raise ValueError(f"missing contract tag {expected!r}")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--no-tags", action="store_true")
    args = parser.parse_args()
    validate(ROOT, check_tags=not args.no_tags)
    print("version tags and contract bindings are consistent")


if __name__ == "__main__":
    main()
