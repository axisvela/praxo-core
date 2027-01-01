from __future__ import annotations

import argparse
import json
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[2]
VERSION = re.compile(r"\d+\.\d+\.\d+")
TAG_VERSION = re.compile(r"(?:go/)?v(\d+\.\d+\.\d+)")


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


def _version(root: Path, relative: str, label: str) -> str:
    value = (root / relative).read_text(encoding="utf-8").strip()
    if not VERSION.fullmatch(value):
        raise ValueError(f"invalid {label}")
    return value


def go_source_tag(root: Path, go_version: str) -> str:
    metadata_path = root / "language" / "registry-metadata.json"
    if not metadata_path.is_file():
        return f"go/v{go_version}"
    data = json.loads(metadata_path.read_text(encoding="utf-8"))
    go = data.get("Go") if isinstance(data, dict) else None
    tag = go.get("tag") if isinstance(go, dict) else None
    if not isinstance(tag, str) or not tag:
        return f"go/v{go_version}"
    match = TAG_VERSION.fullmatch(tag)
    if match is None:
        raise ValueError(f"invalid Go source tag {tag!r}")
    if match.group(1) != go_version:
        raise ValueError(
            f"Go source tag {tag!r} does not match language/go/VERSION {go_version!r}"
        )
    return tag


def staged_source_tags (root: Path) -> set[str]:
    tags: set[str] = set()
    records = root / "spec" / "release-records"
    if not records.is_dir():
        return tags
    for path in sorted(records.glob("*/contract.json")):
        contract = json.loads(path.read_text(encoding="utf-8"))
        for expansion in contract.get("expansions", []):
            if not expansion.get("sourceTagsCreated", False):
                tags.update(expansion.get("plannedSourceTags", {}).values())
        for field in ("publicCapabilityExpansion", "deliverySnapshotExpansion", "minorSourceBump"):
            expansion = contract.get(field)
            if isinstance(expansion, dict) and not expansion.get("sourceTagsCreated", False):
                tags.update(expansion.get("plannedSourceTags", {}).values())
        staged = contract.get("stagedSourceTags", {})
        if isinstance(staged, dict):
            tags.update(value for value in staged.values() if isinstance(value, str))
    return tags


def validate(root: Path, check_tags: bool = True, tags: set[str] | None = None) -> None:
    root_version = _version(root, "VERSION", "VERSION")
    go_version = _version(root, "language/go/VERSION", "Go VERSION")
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
    go_tag = go_source_tag(root, go_version)
    if not check_tags:
        return
    if tags is None:
        tags = git_tags(root)
    root_tag = f"v{root_version}"
    if root_tag not in tags:
        raise ValueError(f"missing root release tag {root_tag!r}")
    expected_go = go_tag
    if expected_go not in tags and expected_go not in staged_source_tags(root):
        raise ValueError(f"missing Go source tag {expected_go!r}")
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
