#!/usr/bin/env python3
"""Audit whether recorded registry versions still exist.

This is a read-only presence check against public registry APIs. It does not
verify rendered pages, installation or consumer acceptance, and it is not part of
the default documentation gate.
"""

from __future__ import annotations

import argparse
import json
import sys
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Any, Callable

ROOT = Path(__file__).resolve().parents[2]


def _versions(value: Any) -> list[str]:
    return [str(item) for item in value] if isinstance(value, list) else []


SOURCES: dict[str, tuple[str, str, Callable[[dict[str, Any]], list[str]]]] = {
    "Python": ("PyPI", "https://pypi.org/pypi/praxo-core/json",
               lambda data: list(data.get("releases", {}))),
    "TypeScript": ("npm", "https://registry.npmjs.org/@axisvela%2Fpraxo-core",
                   lambda data: list(data.get("versions", {}))),
    "Java": ("Maven Central",
             "https://repo1.maven.org/maven2/com/axisvela/praxo-core/maven-metadata.xml",
             lambda data: _versions(data.get("versions"))),
    "Rust": ("crates.io", "https://crates.io/api/v1/crates/praxo-core",
             lambda data: [item.get("num", "") for item in data.get("versions", [])]),
    "C#": ("NuGet", "https://api.nuget.org/v3-flatcontainer/praxo.core/index.json",
           lambda data: _versions(data.get("versions"))),
    "Ruby": ("RubyGems", "https://rubygems.org/api/v1/versions/praxo-core.json",
             lambda data: [item.get("number", "") for item in data] if isinstance(data, list) else []),
    "PHP": ("Packagist", "https://repo.packagist.org/p2/axisvela/praxo-core.json",
            lambda data: [item.get("version", "").removeprefix("v")
                          for item in data.get("packages", {}).get("axisvela/praxo-core", [])]),
    "Elixir": ("Hex", "https://hex.pm/api/packages/praxo_core",
               lambda data: [item.get("version", "") for item in data.get("releases", [])]),
    "Dart": ("pub.dev", "https://pub.dev/api/packages/praxo_core",
             lambda data: [item.get("version", "") for item in data.get("versions", [])]),
}


def decode_metadata(url: str, content: bytes) -> dict[str, Any]:
    if url.endswith("/maven-metadata.xml"):
        root = ET.fromstring(content)
        return {"versions": [node.text for node in root.findall("versioning/versions/version")]}
    return json.loads(content.decode("utf-8"))


def fetch_json(url: str, timeout: float = 20) -> dict[str, Any]:
    request = urllib.request.Request(url, headers={"User-Agent": "praxo-core-registry-audit"})
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return decode_metadata(url, response.read())


def _version_key(version: str) -> tuple:
    parts = []
    for piece in version.split("."):
        digits = "".join(character for character in piece if character.isdigit())
        parts.append(int(digits) if digits else 0)
    return tuple(parts)


def audit(metadata: dict[str, Any], fetch: Callable[[str], dict[str, Any]],
          only: set[str] | None = None) -> list[dict[str, Any]]:
    rows = []
    for language, (registry, url, parse) in SOURCES.items():
        if only and language not in only:
            continue
        entry = metadata.get(language)
        if not isinstance(entry, dict):
            continue
        recorded = str(entry.get("published_version", "")).removeprefix("v")
        if not recorded:
            rows.append({"language": language, "registry": registry, "recorded": "",
                         "latest": "", "status": "unpublished"})
            continue
        try:
            versions = [version.removeprefix("v") for version in parse(fetch(url)) if version]
        except Exception:
            rows.append({"language": language, "registry": registry, "recorded": recorded,
                         "latest": "", "status": "unknown"})
            continue
        latest = max(versions, key=_version_key) if versions else ""
        status = "recorded-present" if recorded in versions else "recorded-missing"
        rows.append({"language": language, "registry": registry, "recorded": recorded,
                     "latest": latest, "status": status})
    return rows


def failures(rows: list[dict[str, Any]]) -> list[dict[str, Any]]:
    return [row for row in rows if row["status"] in {"recorded-missing", "unknown"}]


def newer_available(rows: list[dict[str, Any]]) -> list[dict[str, Any]]:
    return [
        row for row in rows
        if row["status"] == "recorded-present"
        and _version_key(str(row["latest"])) > _version_key(str(row["recorded"]))
    ]


def main(argv: list[str] | None = None, root: Path = ROOT,
         fetch: Callable[[str], dict[str, Any]] = fetch_json) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true",
                        help="exit nonzero when a recorded version is missing or a registry is unreachable")
    parser.add_argument("--only", help="comma-separated language keys, for example Python,Ruby")
    parser.add_argument("--fail-on-newer", action="store_true",
                        help="exit nonzero when a registry advertises a version newer than the recorded one")
    parser.add_argument("--json", action="store_true", help="emit JSON")
    args = parser.parse_args(argv)
    metadata = json.loads((root / "language/registry-metadata.json").read_text(encoding="utf-8"))
    only = {name.strip() for name in args.only.split(",")} if args.only else None
    rows = audit(metadata, fetch, only)
    if args.json:
        print(json.dumps(rows, indent=2, sort_keys=True))
    else:
        print("language | registry | recorded | latest | status")
        for row in rows:
            print(" | ".join(str(row[key]) for key in ("language", "registry", "recorded", "latest", "status")))
    if args.check and failures(rows):
        print("recorded registry versions need review; this is not an installation check", file=sys.stderr)
        return 1
    if args.fail_on_newer and newer_available(rows):
        print("registry advertises a newer version than the recorded one; review registry-metadata.json", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
