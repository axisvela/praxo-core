"""Load and validate a language release plan."""

from __future__ import annotations

import argparse
import json
import re
import subprocess
from dataclasses import dataclass
from pathlib import Path

from scripts.checks.check_language_releases import MANIFESTS

ROOT = Path(__file__).resolve().parents[2]
SEMVER = re.compile(r"^\d+\.\d+\.\d+$")
TAG = re.compile(r"^(?:[a-z][a-z0-9-]*/)?v\d+\.\d+\.\d+$")
MIRROR_TAG = re.compile(r"^(?:[a-z][a-z0-9-]*/)?v?\d+\.\d+\.\d+$")
EXTRA_MANIFESTS = {
    "C": ("language/c/VERSION", r"(?m)^(\S+)$"),
    "Lua": ("language/lua/VERSION", r"(?m)^(\S+)$"),
}
ALL_MANIFESTS = {**MANIFESTS, **EXTRA_MANIFESTS}


@dataclass(frozen=True)
class ReleaseEntry:
    name: str
    current: str
    target: str
    source_tag: str
    mirror_repo: str
    mirror_tag: str
    registry_workflow: str | None
    bump: str = "minor"
    sample: bool = False


def load_plan(path: str | Path) -> list[ReleaseEntry]:
    document = json.loads(Path(path).read_text(encoding="utf-8"))
    if document.get("schema") != "praxo-language-release-plan":
        raise ValueError("unexpected release plan schema")
    entries = []
    for name, value in document.get("languages", {}).items():
        if not isinstance(value, dict):
            raise ValueError(f"{name} must be an object")
        entry = ReleaseEntry(
            name=name,
            current=str(value.get("current", "")),
            target=str(value.get("target", "")),
            source_tag=str(value.get("source_tag", "")),
            mirror_repo=str(value.get("mirror_repo", "")),
            mirror_tag=str(value.get("mirror_tag", "")),
            registry_workflow=value.get("registry_workflow"),
            bump=str(value.get("bump", "minor")),
            sample=bool(value.get("sample", False)),
        )
        validate_entry(entry)
        entries.append(entry)
    if not entries:
        raise ValueError("release plan has no languages")
    return entries


def validate_entry(entry: ReleaseEntry) -> None:
    if not entry.sample and entry.name not in ALL_MANIFESTS:
        raise ValueError(f"unknown implementation: {entry.name}")
    for label, version in (("current", entry.current), ("target", entry.target)):
        if not SEMVER.match(version):
            raise ValueError(f"{entry.name}: {label} is not X.Y.Z")
    current = tuple(int(part) for part in entry.current.split("."))
    target = tuple(int(part) for part in entry.target.split("."))
    if entry.bump == "patch":
        if target[:2] != current[:2] or target[2] <= current[2]:
            raise ValueError(f"{entry.name}: patch target must increment the patch version")
    elif entry.bump == "minor":
        if target[:2] <= current[:2] or target[0] != current[0]:
            raise ValueError(f"{entry.name}: target must increment the minor version")
    else:
        raise ValueError(f"{entry.name}: invalid bump kind {entry.bump!r}")
    if not TAG.match(entry.source_tag):
        raise ValueError(f"{entry.name}: invalid source tag {entry.source_tag!r}")
    if not MIRROR_TAG.match(entry.mirror_tag):
        raise ValueError(f"{entry.name}: invalid mirror tag {entry.mirror_tag!r}")
    if entry.name == "Go" and entry.mirror_tag.startswith("go/"):
        raise ValueError("Go: mirror tag must be unprefixed vX.Y.Z")
    if not entry.mirror_repo.startswith("axisvela/"):
        raise ValueError(f"{entry.name}: mirror repo must be under axisvela/")
    if entry.sample:
        if not entry.source_tag.endswith(f"/v{entry.target}"):
            raise ValueError(f"{entry.name}: sample source tag must end with /v{entry.target}")
        if entry.mirror_tag != f"v{entry.target}":
            raise ValueError(f"{entry.name}: sample mirror tag must be v{entry.target}")
        if entry.registry_workflow is not None:
            raise ValueError(f"{entry.name}: sample mirror is tag-only")


def _minor(version: str) -> int:
    return int(version.split(".")[1])


def manifest_version(root: Path, name: str) -> str:
    relative, pattern = ALL_MANIFESTS[name]
    text = (root / relative).read_text(encoding="utf-8")
    match = re.search(pattern, text)
    if match is None:
        raise ValueError(f"{relative}: cannot read a version for {name}")
    return re.sub(r"^v", "", match.group(1).strip())


def check_plan(root: Path, entries: list[ReleaseEntry]) -> list[str]:
    errors = []
    for entry in entries:
        if not entry.sample:
            actual = manifest_version(root, entry.name)
            if actual not in (entry.current, entry.target):
                errors.append(
                    f"{entry.name}: manifest version {actual!r} is neither plan current "
                    f"{entry.current!r} nor target {entry.target!r}"
                )
        if entry.source_tag.endswith("/") or "//" in entry.source_tag:
            errors.append(f"{entry.name}: malformed source tag")
    return errors


def remote_tag_exists(tag: str, root: Path = ROOT) -> bool:
    result = subprocess.run(
        ["git", "-C", str(root), "ls-remote", "--tags", "origin", f"refs/tags/{tag}"],
        capture_output=True,
        text=True,
        check=False,
    )
    return bool(result.stdout.strip())


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--plan", required=True)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args(argv)
    entries = load_plan(args.plan)
    if args.check:
        errors = check_plan(ROOT, entries)
        if errors:
            for error in errors:
                print(error)
            return 1
    if args.json:
        print(json.dumps([entry.__dict__ for entry in entries], indent=2, sort_keys=True))
    else:
        for entry in entries:
            fallback = "source-release" if entry.registry_workflow is None else entry.registry_workflow
            print(f"{entry.name}: {entry.current} -> {entry.target} {entry.source_tag} ({fallback})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
