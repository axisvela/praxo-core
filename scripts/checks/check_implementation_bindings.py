from __future__ import annotations

import json
from pathlib import Path

from scripts.checks.check_contract_versions import ROOT, validate


def release_binding(root: Path, implementation: str, release: str) -> tuple[str, Path]:
    validate(root)
    spec = root / "spec"
    catalog = json.loads((spec / "contract-versions.json").read_text(encoding="utf-8"))
    bindings = json.loads((spec / "implementation-bindings.json").read_text(encoding="utf-8"))
    if bindings.get("schema") != 1:
        raise ValueError("unsupported implementation binding schema")
    groups = bindings.get("releaseGroups")
    if not isinstance(groups, list) or not groups:
        raise ValueError("release groups must not be empty")
    seen = set()
    selected = None
    for group in groups:
        if not isinstance(group, dict):
            raise ValueError("invalid release group")
        version = group.get("specVersion")
        if not isinstance(version, str):
            raise ValueError("missing specification version")
        contract = catalog["versions"].get(version)
        if contract is None or contract["status"] == "proposed":
            raise ValueError("release binding requires an active or supported contract")
        releases = group.get("releases")
        if not isinstance(releases, dict) or not releases:
            raise ValueError("releases must not be empty")
        for language, tag in releases.items():
            if not isinstance(language, str) or not language or not isinstance(tag, str) or not tag:
                raise ValueError("release binding requires implementation and tag")
            key = (language, tag)
            if key in seen:
                raise ValueError("duplicate release binding")
            seen.add(key)
            if key == (implementation, release):
                selected = (version, spec / contract["vectors"])
    if selected is None:
        raise ValueError("unknown implementation or release; no global fallback")
    return selected


def check_inventory(root: Path) -> None:
    matrix = (root / "spec" / "languages.md").read_text(encoding="utf-8")
    count = 0
    for line in matrix.splitlines():
        cells = [cell.strip() for cell in line.split("|")]
        if len(cells) >= 7 and cells[3] == "released":
            release_binding(root, cells[1], cells[4].strip("`"))
            count += 1
    if not count:
        raise ValueError("released implementation matrix must not be empty")


if __name__ == "__main__":
    check_inventory(ROOT)
    print("released implementation bindings match the matrix; SDK runners are unchanged")
