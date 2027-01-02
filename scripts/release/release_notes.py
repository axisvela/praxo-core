from __future__ import annotations

import argparse
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def registry_directories(root: Path = ROOT) -> dict[str, str]:
    data = json.loads((root / "language" / "registry-metadata.json").read_text(encoding="utf-8"))
    return {
        name: entry["dir"]
        for name, entry in data.items()
        if isinstance(entry, dict) and isinstance(entry.get("dir"), str)
    }


def changelog_path(name: str, root: Path = ROOT) -> Path:
    if name == "Common":
        return root / "CHANGELOG.md"
    directories = registry_directories(root)
    relative = directories.get(name)
    if relative is None:
        raise ValueError(f"unknown implementation: {name}")
    directory = root / relative
    for filename in ("CHANGELOG.md", "CHANGELOG"):
        path = directory / filename
        if path.is_file():
            return path
    raise ValueError(f"missing changelog for {name}: {directory}")


def extract_changelog(text: str, version: str) -> tuple[str, str]:
    lines = text.splitlines()
    pattern = re.compile(r"^##\s+\[?v?" + re.escape(version) + r"\]?(?:\s|$)")
    start = next((index for index, line in enumerate(lines) if pattern.match(line)), None)
    if start is None:
        raise ValueError(f"missing changelog section for {version}")
    end = next(
        (index for index in range(start + 1, len(lines)) if lines[index].startswith("## ")),
        len(lines),
    )
    heading = lines[start].lstrip("#").strip()
    heading = re.sub(r"^\[([^\]]+)\]", r"\1", heading)
    body = "\n".join(lines[start + 1:end]).strip()
    if not body:
        raise ValueError(f"empty changelog section for {version}")
    return heading, body


def changelog_markdown(name: str, version: str, root: Path = ROOT) -> str:
    path = changelog_path(name, root)
    heading, body = extract_changelog(path.read_text(encoding="utf-8"), version)
    return f"## Changelog\n\n### {heading}\n\n{body}"


def canonical_release_body(
    name: str, version: str, source_tag: str, root: Path = ROOT
) -> str:
    title = f"PRAXO-CORE {version}." if name == "Common" else f"PRAXO-CORE {name} {version}."
    return (
        f"{title}\n\n"
        f"Source tag: `{source_tag}`\n\n"
        f"{changelog_markdown(name, version, root)}"
    )


def mirror_release_body(
    name: str, version: str, source_tag: str, root: Path = ROOT
) -> str:
    note = (
        "This repository publishes the Go module "
        "`github.com/axisvela/praxo-core-go/v2`; source is synchronized from "
        "`language/go` in the canonical monorepo."
        if name == "Go"
        else "Mirror/split content is generated from the canonical monorepo. "
        "Registry publication and indexing are separate from this source release."
    )
    return (
        f"PRAXO-CORE {name} {version}.\n\n"
        f"Source release: {source_tag}\n"
        f"{note}\n\n"
        f"{changelog_markdown(name, version, root)}"
    )


def resolve_tag(tag: str, root: Path = ROOT) -> tuple[str, str]:
    common = re.fullmatch(r"v(\d+\.\d+\.\d+)", tag)
    if common is not None:
        version_file = root / "VERSION"
        if version_file.is_file() and version_file.read_text(encoding="utf-8").strip() == common.group(1):
            return "Common", common.group(1)
    data = json.loads((root / "language" / "registry-metadata.json").read_text(encoding="utf-8"))
    for name, entry in data.items():
        if not isinstance(entry, dict):
            continue
        parts = re.findall(r"(?:[a-z][a-z0-9-]*/)?v?\d+\.\d+\.\d+", str(entry.get("tag", "")))
        if tag not in parts:
            continue
        version = re.search(r"v(\d+\.\d+\.\d+)$", tag)
        if version is None:
            raise ValueError(f"cannot read version from source tag: {tag}")
        return name, version.group(1)
    raise ValueError(f"unknown source tag: {tag}")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--name")
    parser.add_argument("--version")
    parser.add_argument("--tag")
    parser.add_argument("--source-tag")
    parser.add_argument("--format", choices=("canonical", "mirror"), default="canonical")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args(argv)
    if args.tag:
        name, version = resolve_tag(args.tag)
        source_tag = args.source_tag or args.tag
    else:
        if not args.name or not args.version:
            parser.error("provide --tag or both --name and --version")
        name, version = args.name, args.version
        source_tag = args.source_tag or f"{version}"
    builder = mirror_release_body if args.format == "mirror" else canonical_release_body
    body = builder(name, version, source_tag) + "\n"
    if args.output:
        args.output.write_text(body, encoding="utf-8", newline="\n")
    else:
        print(body, end="")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
