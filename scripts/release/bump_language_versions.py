"""Bump implementation versions from a language release plan.

``--write`` applies the plan; ``--check`` verifies that the bump is complete.
The tool copies API snapshots, adds changelog sections, updates registry
metadata and seeds, and rewrites shared source-tag references. It never creates
tags, pushes, or publishes anything.
"""

from __future__ import annotations

import argparse
import json
import re
import shutil
from dataclasses import dataclass
from pathlib import Path

from scripts.release.release_plan import ROOT, ReleaseEntry, load_plan

DATE = "2026-12-22"
SEED_FILE = "scripts/discovery/sync_language_registry_docs.py"
METADATA_FILE = "language/registry-metadata.json"
BINDINGS_FILE = "spec/implementation-bindings.json"
BINDING_KEYS = {
    "GNU Octave": "Octave",
    "OCaml": "OCaml / Caml",
    "Delphi / Free Pascal": "Delphi",
}
DISPLAY = {
    "Go": "Go", "Python": "Python", "TypeScript": "TypeScript", "Java": "Java",
    "C#": "C#", "Rust": "Rust", "C": "C", "C++": "C++", "PHP": "PHP",
    "Ruby": "Ruby", "Lua": "Lua", "Dart": "Dart", "Zig": "Zig", "D": "D",
    "Perl": "Perl", "Elixir": "Elixir", "Erlang": "Erlang", "Julia": "Julia",
    "R": "R", "MATLAB": "MATLAB", "GNU Octave": "Octave", "Nim": "Nim",
    "OCaml": "OCaml / Caml", "Objective-C": "Objective-C", "Swift": "Swift",
    "Delphi / Free Pascal": "Delphi", "V": "V", "Haskell": "Haskell",
    "Fortran": "Fortran", "COBOL": "COBOL", "PowerShell": "PowerShell",
}
SHARED_DOCS = (
    "docs/languages/registry-status.md",
    "docs/languages/support.md",
    "docs/zh-CN/languages/registry-status.md",
    "docs/zh-CN/languages/support.md",
    "spec/languages.md",
)
DIRS = {
    "Go": ".",
    "Python": "language/python",
    "TypeScript": "language/typescript",
    "Java": "language/java",
    "C#": "language/csharp",
    "Rust": "language/rust",
    "C": "language/c",
    "C++": "language/cpp",
    "PHP": "language/php",
    "Ruby": "language/ruby",
    "Lua": "language/lua",
    "Dart": "language/dart",
    "Zig": "language/zig",
    "D": "language/d",
    "Perl": "language/perl",
    "Elixir": "language/elixir",
    "Erlang": "language/erlang",
    "Julia": "language/julia",
    "R": "language/r",
    "MATLAB": "language/matlab",
    "GNU Octave": "language/octave",
    "Nim": "language/nim",
    "OCaml": "language/ocaml",
    "Objective-C": "language/objc",
    "Swift": "language/swift",
    "Delphi / Free Pascal": "language/delphi",
    "V": "language/v",
    "Haskell": "language/haskell",
    "Fortran": "language/fortran",
    "COBOL": "language/cobol",
    "PowerShell": "language/powershell",
}
SNAPSHOT_SUFFIXES = {
    "Python": (".txt", ".signatures.txt"),
    "TypeScript": (".txt", ".signatures.txt"),
    "C#": (),
}
IN_PLACE_SNAPSHOTS = {
    "C#": ("language/csharp/api-snapshot.txt",),
    "Java": ("language/java/api/signatures.txt",),
}


@dataclass(frozen=True)
class Op:
    path: str
    old: str
    new: str
    mode: str = "replace"


def _path(key: str, relative: str) -> str:
    directory = DIRS[key]
    return relative if directory == "." else f"{directory}/{relative}"


def _display(entry: ReleaseEntry, version: str) -> str:
    return f"{version}-1" if entry.name == "Lua" else version


def _changelog(entry: ReleaseEntry) -> str:
    return _path(entry.name, "CHANGELOG.md")


def version_ops(entry: ReleaseEntry) -> list[Op]:
    old = _display(entry, entry.current)
    new = _display(entry, entry.target)
    q = '"'
    name = entry.name
    if name == "Go":
        return [
            Op("language/go/VERSION", entry.current, entry.target, "exact"),
            Op("language/go/adapters/mcp/transport.go", f'{q}{entry.current}{q}', f'{q}{entry.target}{q}'),
        ]
    if name == "Python":
        return [
            Op("language/python/pyproject.toml", f'version = {q}{old}{q}', f'version = {q}{new}{q}'),
            Op("language/python/praxo/__init__.py", f'__version__ = {q}{old}{q}', f'__version__ = {q}{new}{q}'),
        ]
    if name == "TypeScript":
        return [
            Op("language/typescript/package.json", f'"version": {q}{old}{q}', f'"version": {q}{new}{q}'),
            Op("language/typescript/package-lock.json", f'"version": {q}{old}{q}', f'"version": {q}{new}{q}'),
            Op("language/typescript/src/index.ts", f'SDK_VERSION = {q}{old}{q}', f'SDK_VERSION = {q}{new}{q}'),
        ]
    if name == "Java":
        return [
            Op("language/java/pom.xml", f"<version>{old}</version>", f"<version>{new}</version>"),
            Op("language/java/pom.xml", f"<tag>java/v{old}</tag>", f"<tag>java/v{new}</tag>"),
            Op("language/java/src/main/java/com/axisvela/praxo/Version.java", f'SDK_VERSION = {q}{old}{q}', f'SDK_VERSION = {q}{new}{q}'),
        ]
    if name == "C#":
        return [Op("language/csharp/Praxo.Core/Praxo.Core.csproj", f"<Version>{old}</Version>", f"<Version>{new}</Version>")]
    if name == "Rust":
        return [
            Op("language/rust/Cargo.toml", f'version = {q}{old}{q}', f'version = {q}{new}{q}'),
            Op("language/rust/Cargo.lock", f'name = "praxo-core"\nversion = {q}{old}{q}', f'name = "praxo-core"\nversion = {q}{new}{q}'),
            Op("language/rust/src/lib.rs", f'SDK_VERSION: &str = {q}{old}{q}', f'SDK_VERSION: &str = {q}{new}{q}'),
        ]
    if name == "C":
        return [
            Op("language/c/VERSION", old, new, "exact"),
            Op("language/c/include/praxo.h", f'PRAXO_SDK_VERSION {q}{old}{q}', f'PRAXO_SDK_VERSION {q}{new}{q}'),
            Op("language/c/include/praxo_core.h", f'PRAXO_CORE_VERSION {q}{old}{q}', f'PRAXO_CORE_VERSION {q}{new}{q}'),
            Op("language/c/CMakeLists.txt", f"    VERSION {old}\n", f"    VERSION {new}\n"),
        ]
    if name == "C++":
        return [
            Op("language/cpp/VERSION", old, new, "exact"),
            Op("language/cpp/CMakeLists.txt", f"    VERSION {old}\n", f"    VERSION {new}\n"),
        ]
    if name == "PHP":
        return [Op("language/php/composer.json", f'"version": {q}{old}{q}', f'"version": {q}{new}{q}')]
    if name == "Ruby":
        return [Op("language/ruby/VERSION", old, new, "exact")]
    if name == "Lua":
        return [
            Op("language/lua/VERSION", entry.current, entry.target, "exact"),
            Op("language/lua/praxo/candidate.lua", f'M.VERSION = {q}{entry.current}{q}', f'M.VERSION = {q}{entry.target}{q}'),
        ]
    if name == "Dart":
        return [
            Op("language/dart/VERSION", old, new, "exact"),
            Op("language/dart/pubspec.yaml", f"version: {old}", f"version: {new}"),
        ]
    if name == "Zig":
        return [Op("language/zig/VERSION", old, new, "exact")]
    if name == "D":
        return [Op("language/d/VERSION", old, new, "exact")]
    if name == "Perl":
        return [
            Op("language/perl/VERSION", old, new, "exact"),
            Op("language/perl/Makefile.PL", f"VERSION          => '{old}'", f"VERSION          => '{new}'"),
            Op("language/perl/Makefile.PL", f"version => '{old}'", f"version => '{new}'"),
            Op("language/perl/lib/Praxo/Core.pm", f"our $VERSION = '{old}'", f"our $VERSION = '{new}'"),
            Op("language/perl/lib/Praxo/Candidate.pm", f"our $VERSION = '{old}'", f"our $VERSION = '{new}'"),
        ]
    if name == "Elixir":
        return [
            Op("language/elixir/VERSION", old, new, "exact"),
            Op("language/elixir/mix.exs", f'version: {q}{old}{q}', f'version: {q}{new}{q}'),
            Op("language/elixir/lib/praxo/candidate.ex", f'def version, do: {q}{old}{q}', f'def version, do: {q}{new}{q}'),
        ]
    if name == "Erlang":
        return [
            Op("language/erlang/VERSION", old, new, "exact"),
            Op("language/erlang/src/praxo_core.app.src", f'{{vsn, {q}{old}{q}}}', f'{{vsn, {q}{new}{q}}}'),
            Op("language/erlang/src/praxo_models.erl", f'sdk_version() -> <<{q}{old}{q}>>', f'sdk_version() -> <<{q}{new}{q}>>'),
            Op("language/erlang/src/praxo_candidate.erl", f'<<{q}{old}{q}>>', f'<<{q}{new}{q}>>'),
        ]
    if name == "Julia":
        return [
            Op("language/julia/VERSION", old, new, "exact"),
            Op("language/julia/Project.toml", f'version = {q}{old}{q}', f'version = {q}{new}{q}'),
            Op("language/julia/Manifest.toml", f'version = {q}{old}{q}', f'version = {q}{new}{q}'),
        ]
    if name == "R":
        return [Op("language/r/DESCRIPTION", f"Version: {old}", f"Version: {new}")]
    if name == "MATLAB":
        return [
            Op("language/matlab/VERSION", old, new, "exact"),
            Op("language/matlab/+praxo/sdk_version.m", f"value = '{old}';", f"value = '{new}';"),
        ]
    if name == "GNU Octave":
        return [
            Op("language/octave/VERSION", old, new, "exact"),
            Op("language/octave/+praxo/sdk_version.m", f"value = '{old}';", f"value = '{new}';"),
            Op("language/octave/+praxo/candidate_version.m", f"'version', '{old}'", f"'version', '{new}'"),
            Op("language/octave/DESCRIPTION", f"version: {old}", f"version: {new}"),
        ]
    if name == "Nim":
        return [
            Op("language/nim/VERSION", old, new, "exact"),
            Op("language/nim/praxo_core.nimble", f'version = {q}{old}{q}', f'version = {q}{new}{q}'),
        ]
    if name == "OCaml":
        return [
            Op("language/ocaml/VERSION", old, new, "exact"),
            Op("language/ocaml/src/praxo_types.ml", f'let sdk_version = {q}{old}{q}', f'let sdk_version = {q}{new}{q}'),
            Op("language/ocaml/src/praxo_candidate.ml", f'let candidate_version = {q}{old}{q}', f'let candidate_version = {q}{new}{q}'),
        ]
    if name == "Objective-C":
        return [
            Op("language/objc/VERSION", old, new, "exact"),
            Op("language/objc/PraxoCore.podspec", f's.version          = {q}{old}{q}', f's.version          = {q}{new}{q}'),
            Op("language/objc/src/PraxoWire.m", f'PXRSDKVersion = @{q}{old}{q}', f'PXRSDKVersion = @{q}{new}{q}'),
        ]
    if name == "Swift":
        return [
            Op("language/swift/VERSION", old, new, "exact"),
            Op("language/swift/Sources/PraxoCore/Candidate/Candidate.swift", f'apiVersion = {q}{old}{q}', f'apiVersion = {q}{new}{q}'),
        ]
    if name == "Delphi / Free Pascal":
        return [
            Op("language/delphi/VERSION", old, new, "exact"),
            Op("language/delphi/src/praxo.pas", f"PraxoSdkVersion = '{old}'", f"PraxoSdkVersion = '{new}'"),
            Op("language/delphi/praxo_runtime.lpk",
               f'Minor="{old.split(".")[1]}"', f'Minor="{new.split(".")[1]}"'),
        ]
    if name == "V":
        return [
            Op("language/v/VERSION", old, new, "exact"),
            Op("language/v/v.mod", f"version: '{old}'", f"version: '{new}'"),
        ]
    if name == "Haskell":
        return [
            Op("language/haskell/praxo-core.cabal", f"version: {old}", f"version: {new}"),
            Op("language/haskell/src/Praxo/Wire.hs", f'sdkVersion = {q}{old}{q}', f'sdkVersion = {q}{new}{q}'),
        ]
    if name == "Fortran":
        return [Op("language/fortran/VERSION", old, new, "exact")]
    if name == "COBOL":
        return [Op("language/cobol/VERSION", old, new, "exact")]
    if name == "PowerShell":
        return [
            Op("language/powershell/VERSION", old, new, "exact"),
            Op("language/powershell/praxo-core-ps/praxo-core-ps.psd1",
               f"ModuleVersion     = '{old}'", f"ModuleVersion     = '{new}'"),
        ]
    raise ValueError(f"no version mapping for {name}")


def _candidate_ops(entry: ReleaseEntry) -> list[Op]:
    directory = DIRS[entry.name]
    if directory == ".":
        return []
    path = Path(ROOT) / directory / "CANDIDATE_VERSION"
    if not path.is_file():
        return []
    current = path.read_text(encoding="utf-8").strip()
    if current != entry.current:
        return []
    return [Op(f"{directory}/CANDIDATE_VERSION", entry.current, entry.target, "exact")]


def _replace(path: Path, old: str, new: str, mode: str, write: bool, errors: list[str]) -> None:
    try:
        text = path.read_text(encoding="utf-8")
    except OSError:
        errors.append(f"missing file: {path}")
        return
    if mode == "exact":
        value = text.strip()
        if value == new:
            return
        if value != old:
            errors.append(f"{path}: version is {value!r}, want {old!r} or {new!r}")
            return
        updated = text.replace(old, new)
    else:
        if old not in text:
            if new in text:
                return
            errors.append(f"{path}: missing {old!r}")
            return
        updated = text.replace(old, new)
    if write:
        path.write_text(updated, encoding="utf-8")


def _snapshot_ops(entry: ReleaseEntry, write: bool, errors: list[str]) -> None:
    name = entry.name
    old = _display(entry, entry.current)
    new = _display(entry, entry.target)
    old_plain = entry.current
    new_plain = entry.target
    if name == "Go":
        directory = Path(ROOT) / "language/go/api"
    elif name == "C#":
        directory = Path(ROOT) / "language/csharp"
    else:
        directory = Path(ROOT) / DIRS[name] / "api"
    for suffix in SNAPSHOT_SUFFIXES.get(name, (".txt",)):
        source = directory / f"{old_plain}{suffix}"
        target = directory / f"{new_plain}{suffix}"
        if not source.is_file():
            if target.is_file():
                continue
            errors.append(f"missing API snapshot: {source}")
            continue
        if target.is_file():
            continue
        text = source.read_text(encoding="utf-8")
        text = text.replace(old_plain, new_plain).replace(old, new)
        if write:
            target.write_text(text, encoding="utf-8")
    if name != "Go":
        candidate_version = Path(ROOT) / DIRS[name] / "CANDIDATE_VERSION"
        if candidate_version.is_file() and candidate_version.read_text(encoding="utf-8").strip() in (entry.current, entry.target):
            source = directory / f"candidate-{old_plain}.txt"
            target = directory / f"candidate-{new_plain}.txt"
            if source.is_file() and not target.is_file():
                text = source.read_text(encoding="utf-8")
                text = text.replace(old_plain, new_plain).replace(old, new)
                if write:
                    target.write_text(text, encoding="utf-8")
    for relative in IN_PLACE_SNAPSHOTS.get(name, ()):
        path = Path(ROOT) / relative
        if not path.is_file():
            errors.append(f"missing API snapshot: {path}")
            continue
        text = path.read_text(encoding="utf-8")
        if old in text:
            if write:
                path.write_text(text.replace(old, new), encoding="utf-8")


def _changelog_ops(entry: ReleaseEntry, write: bool, errors: list[str]) -> None:
    path = Path(ROOT) / _changelog(entry)
    if not path.is_file():
        errors.append(f"missing changelog: {path}")
        return
    text = path.read_text(encoding="utf-8")
    target = entry.target
    bracketed = re.search(rf"(?m)^##\s*\[{re.escape(entry.current)}\]", text) is not None
    heading = f"## [{target}] - {DATE}" if bracketed else f"## {target} - {DATE}"
    if re.search(rf"(?m)^{re.escape(heading)}\s*$", text):
        return
    match = re.search(r"(?m)^##\s*\[?Unreleased\]?\s*$", text)
    if match is None:
        errors.append(f"{path}: missing Unreleased section")
        return
    body_start = match.end()
    while body_start < len(text) and text[body_start] in "\r\n":
        body_start += 1
    next_heading = re.search(r"(?m)^##\s", text[body_start:])
    body_end = body_start + next_heading.start() if next_heading else len(text)
    body = text[body_start:body_end].rstrip("\n")
    source_line = f"Source version `{target}`." if entry.name == "C" else f"Source tag `{entry.source_tag}`."
    section = f"## Unreleased\n\n{heading}\n\n{source_line}"
    if body:
        section += f"\n\n{body}"
    section += "\n\n"
    if write:
        path.write_text(text[: match.start()] + section + text[body_end:], encoding="utf-8")


def _rockspec_ops(entry: ReleaseEntry, write: bool, errors: list[str]) -> None:
    directory = Path(ROOT) / "language/lua"
    old = directory / f"praxo-core-{entry.current}-1.rockspec"
    new = directory / f"praxo-core-{entry.target}-1.rockspec"
    if not old.is_file():
        if new.is_file():
            return
        errors.append(f"missing rockspec: {old}")
        return
    if new.is_file():
        return
    text = old.read_text(encoding="utf-8")
    text = text.replace(f'version = "{entry.current}-1"', f'version = "{entry.target}-1"')
    text = text.replace(f'tag = "lua/v{entry.current}"', f'tag = "lua/v{entry.target}"')
    if write:
        new.write_text(text, encoding="utf-8")


def source_version_text(entry: ReleaseEntry) -> str:
    if entry.name == "Go":
        return f"v{entry.target}"
    if entry.name == "Lua":
        return f"{entry.target}-1"
    return entry.target


def new_status(status: str, old_tag: str, new_tag: str) -> str:
    updated = re.sub(r"(source tag\s+)" + re.escape(old_tag), r"\g<1>" + new_tag, status)
    return updated


def _update_seed(entry: ReleaseEntry, write: bool, errors: list[str]) -> str | None:
    path = Path(ROOT) / SEED_FILE
    text = path.read_text(encoding="utf-8")
    directory = DIRS[entry.name]
    pattern = re.compile(rf'^.*"dir": "{re.escape(directory)}".*$', re.MULTILINE)
    match = pattern.search(text)
    if match is None:
        errors.append(f"{SEED_FILE}: no seed for {entry.name}")
        return None
    line = match.group(0)
    old_tag_match = re.search(r'"tag": "([^"]*)"', line)
    old_tag = old_tag_match.group(1) if old_tag_match else entry.source_tag[: -len(entry.target)] + entry.current
    source = source_version_text(entry)
    old_display = _display(entry, entry.current)
    new_display = _display(entry, entry.target)
    def field(text: str, name: str, value: str) -> str:
        return re.sub(rf'"{name}": "[^"]*"', f'"{name}": "{value}"', text, count=1)
    updated = field(line, "version", source)
    updated = field(updated, "source_version", source)
    updated = field(updated, "tag", entry.source_tag)
    updated = re.sub(
        r'"install": (\'[^\']*\'|"(?:\\.|[^"])*")',
        lambda m: m.group(0).replace(old_display, new_display),
        updated, count=1,
    )
    updated = re.sub(
        r'("status": ")([^"]*)"',
        lambda m: m.group(1) + new_status(m.group(2), old_tag, entry.source_tag) + '"',
        updated, count=1,
    )
    updated = re.sub(
        r'("source_install": ")([^"]*)"',
        lambda m: m.group(1) + m.group(2).replace(old_display, new_display) + '"',
        updated, count=1,
    )
    if write and updated != line:
        path.write_text(text[: match.start()] + updated + text[match.end():], encoding="utf-8")
    return updated


def _update_metadata(entries: list[ReleaseEntry], write: bool, errors: list[str]) -> None:
    path = Path(ROOT) / METADATA_FILE
    data = json.loads(path.read_text(encoding="utf-8"))
    for entry in entries:
        item = data.get(entry.name)
        if not isinstance(item, dict):
            errors.append(f"{METADATA_FILE}: missing {entry.name}")
            continue
        old_tag = str(item.get("tag") or (entry.source_tag[: -len(entry.target)] + entry.current))
        old_display = _display(entry, entry.current)
        new_display = _display(entry, entry.target)
        source = source_version_text(entry)
        status = new_status(str(item.get("status", "")), old_tag, entry.source_tag)
        install = str(item.get("source_install", "")).replace(old_display, new_display)
        public_install = str(item.get("install", "")).replace(old_display, new_display)
        if write:
            item["source_version"] = source
            item["tag"] = entry.source_tag
            item["status"] = status
            item["source_install"] = install
            if "install" in item:
                item["install"] = public_install
    if write:
        path.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def _update_parity(entries: list[ReleaseEntry], write: bool, errors: list[str]) -> None:
    directory = Path(ROOT) / "spec/parity"
    pairs: dict[str, str] = {}
    for entry in entries:
        old_tag = entry.source_tag[: -len(entry.target)] + entry.current
        if entry.name != "Go":
            pairs[old_tag] = entry.source_tag
        old = _display(entry, entry.current)
        new = _display(entry, entry.target)
        pairs[f"Source version `{old}`"] = f"Source version `{new}`"
    if not pairs:
        return
    ordered = sorted(pairs, key=len, reverse=True)
    pattern = re.compile(
        r"(?<![A-Za-z0-9_])(?:" + "|".join(re.escape(key) for key in ordered) + r")(?![A-Za-z0-9.])"
    )
    for path in sorted(directory.glob("*.md")):
        text = path.read_text(encoding="utf-8")
        updated = pattern.sub(lambda match: pairs[match.group(0)], text)
        if write and updated != text:
            path.write_text(updated, encoding="utf-8")


def _update_bindings(entries: list[ReleaseEntry], write: bool, errors: list[str]) -> None:
    path = Path(ROOT) / BINDINGS_FILE
    data = json.loads(path.read_text(encoding="utf-8"))
    for entry in entries:
        key = BINDING_KEYS.get(entry.name, entry.name)
        found = False
        for group in data.get("releaseGroups", []):
            releases = group.get("releases", {})
            if key in releases:
                found = True
                if write:
                    releases[key] = entry.source_tag
        if not found:
            errors.append(f"{BINDINGS_FILE}: no release binding for {key}")
    if write:
        path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")


def _check_parity(entries: list[ReleaseEntry], errors: list[str]) -> None:
    texts = {
        path: path.read_text(encoding="utf-8")
        for path in (Path(ROOT) / "spec/parity").glob("*.md")
    }
    for entry in entries:
        if entry.name == "Go":
            continue
        old_tag = entry.source_tag[: -len(entry.target)] + entry.current
        pattern = re.compile(
            r"(?<![A-Za-z0-9_])" + re.escape(old_tag) + r"(?![A-Za-z0-9.])"
        )
        for path, text in texts.items():
            if pattern.search(text):
                errors.append(f"{path}: stale source tag {old_tag!r}")


def _check_bindings(entries: list[ReleaseEntry], errors: list[str]) -> None:
    data = json.loads((Path(ROOT) / BINDINGS_FILE).read_text(encoding="utf-8"))
    for entry in entries:
        key = BINDING_KEYS.get(entry.name, entry.name)
        tags = {
            releases[key]
            for group in data.get("releaseGroups", [])
            if key in (releases := group.get("releases", {}))
        }
        if entry.source_tag not in tags:
            errors.append(f"{BINDINGS_FILE}: {key} is not bound to {entry.source_tag!r}")


def _go_doc_updates(text: str, relative: str, entries: list[ReleaseEntry]) -> str:
    by_name = {entry.name: entry for entry in entries}
    go = by_name.get("Go")
    if go is None:
        return text
    old_version = f"v{go.current}"
    new_version = f"v{go.target}"
    new_tag = go.source_tag
    text = text.replace(
        f"Go `{old_version}` is the current source release",
        f"Go `{new_version}` is the current source release",
    )
    text = text.replace(
        f"Go `{old_version}` 是当前源码发布",
        f"Go `{new_version}` 是当前源码发布",
    )
    text = re.sub(r"(source tag\s+)" + re.escape(old_version), r"\g<1>" + new_tag, text)
    text = re.sub(r"(源码标签\s*`)" + re.escape(old_version) + r"(`)", r"\g<1>" + new_tag + r"\g<2>", text)
    if relative.endswith("registry-status.md"):
        names = ("Go", "Python", "TypeScript", "Java", "Rust")
        if all(name in by_name for name in names):
            current = [by_name[name].current for name in names]
            target = [by_name[name].target for name in names]
            old_line = (
                f"Go `{current[0]}`, Python `{current[1]}`, TypeScript `{current[2]}`, "
                f"Java `{current[3]}`, and Rust\n`{current[4]}`"
            )
            new_line = (
                f"Go `{target[0]}`, Python `{target[1]}`, TypeScript `{target[2]}`, "
                f"Java `{target[3]}`, and Rust\n`{target[4]}`"
            )
            text = text.replace(old_line, new_line)
    if relative.endswith("support.md"):
        text = re.sub(
            r"^(\| Go \| )`v" + re.escape(go.current) + r"`",
            r"\g<1>`" + new_version + "`",
            text,
            flags=re.MULTILINE,
        )
        text = text.replace(
            f"source {old_version}; registry",
            f"source {new_version}; registry",
        )
    if relative == "spec/languages.md":
        def go_row(match: re.Match[str]) -> str:
            row = match.group(0)
            return row.replace(f"`{old_version}`", f"`{new_tag}`", 2)
        text = re.sub(r"(?m)^\| Go \|.*$", go_row, text)
    return text


def _shared_docs(entries: list[ReleaseEntry], write: bool, errors: list[str]) -> None:
    for relative in SHARED_DOCS:
        path = Path(ROOT) / relative
        if not path.is_file():
            errors.append(f"missing shared doc: {path}")
            continue
        original = path.read_text(encoding="utf-8")
        text = original
        pairs: dict[str, str] = {}
        for entry in entries:
            old_tag = entry.source_tag[: -len(entry.target)] + entry.current
            if entry.name != "Go":
                pairs[old_tag] = entry.source_tag
        if pairs:
            ordered = sorted(pairs, key=len, reverse=True)
            pattern = re.compile(
                r"(?<![A-Za-z0-9_])(?:" + "|".join(re.escape(key) for key in ordered) + r")(?![A-Za-z0-9.])"
            )
            text = pattern.sub(lambda match: pairs[match.group(0)], text)
        if relative == "spec/languages.md":
            lines = text.splitlines(keepends=True)
            for index, line in enumerate(lines):
                for entry in entries:
                    display = DISPLAY.get(entry.name)
                    if display and line.startswith(f"| {display} |"):
                        old = _display(entry, entry.current)
                        new = _display(entry, entry.target)
                        lines[index] = line.replace(
                            f"working source `{old}`", f"working source `{new}`"
                        )
            text = "".join(lines)
        text = _go_doc_updates(text, relative, entries)
        if write and text != original:
            path.write_text(text, encoding="utf-8")


def _readme_updates(entries: list[ReleaseEntry], write: bool, errors: list[str]) -> None:
    for entry in entries:
        directory = DIRS[entry.name]
        if directory == ".":
            continue
        path = Path(ROOT) / directory / "README.md"
        if not path.is_file():
            continue
        old = _display(entry, entry.current)
        new = _display(entry, entry.target)
        old_tag = entry.source_tag[: -len(entry.target)] + entry.current
        text = path.read_text(encoding="utf-8")
        updated = text.replace(f"Core version: `{old}`", f"Core version: `{new}`")
        updated = updated.replace(f"Source version: `{old}`", f"Source version: `{new}`")
        updated = updated.replace(f"Framework version: `{old}`", f"Framework version: `{new}`")
        for phrase in (
            "Current source is `{old}`",
            "Current source version is `{old}`",
            "Current source `{old}`",
            "Current version is `{old}`",
            "Current `{old}`",
            "Source version is `{old}`",
            "Source and crates.io are `{old}`",
            "Hackage publishes `{old}`",
            "The `{old}` release binds",
            "Published `{old}` retains",
            "source version `{old}`",
            "Version `{old}` includes",
            "`SPEC_VERSION`: `0.3.0` for current version `{old}`",
            "{{:praxo_core, \"~> {old}\"}}",
            "{{praxo_core, \"{old}\", {{pkg, praxo_core_erlang}}}}",
            "praxo-core = {{ version = \"{old}\"",
            ".package(url: \"https://github.com/axisvela/praxo-core-swift.git\", from: \"{old}\")",
            "  <version>{old}</version>",
            "Current source `{old}` supports",
        ):
            updated = updated.replace(phrase.format(old=old), phrase.format(old=new))
        updated = updated.replace(old_tag, entry.source_tag)
        if write and updated != text:
            path.write_text(updated, encoding="utf-8")


def apply(entries: list[ReleaseEntry], write: bool) -> list[str]:
    errors: list[str] = []
    for entry in entries:
        for op in version_ops(entry) + _candidate_ops(entry):
            _replace(Path(ROOT) / op.path, op.old, op.new, op.mode, write, errors)
        _snapshot_ops(entry, write, errors)
        _changelog_ops(entry, write, errors)
        if entry.name == "Lua":
            _rockspec_ops(entry, write, errors)
        if write:
            _update_seed(entry, True, errors)
        _readme_updates([entry], write, errors)
    if write:
        _update_metadata(entries, True, errors)
        _update_bindings(entries, True, errors)
        _update_parity(entries, True, errors)
    else:
        _check_seed(entries, errors)
        _check_metadata(entries, errors)
        _check_changelogs(entries, errors)
        _check_snapshots(entries, errors)
        _check_bindings(entries, errors)
        _check_parity(entries, errors)
    _shared_docs(entries, write, errors)
    return errors


def _check_seed(entries: list[ReleaseEntry], errors: list[str]) -> None:
    text = (Path(ROOT) / SEED_FILE).read_text(encoding="utf-8")
    for entry in entries:
        directory = DIRS[entry.name]
        match = re.search(rf'^.*"dir": "{re.escape(directory)}".*$', text, re.MULTILINE)
        if match is None:
            errors.append(f"{SEED_FILE}: no seed for {entry.name}")
            continue
        line = match.group(0)
        source = source_version_text(entry)
        for field, expected in (("version", source), ("source_version", source), ("tag", entry.source_tag)):
            found = re.search(rf'"{field}": "([^"]*)"', line)
            if not found or found.group(1) != expected:
                errors.append(f"{SEED_FILE}: {entry.name}.{field} is not {expected!r}")
        install = re.search(r'"install": (\'[^\']*\'|"(?:\\.|[^"])*")', line)
        old_display = _display(entry, entry.current)
        if install and old_display != entry.target and old_display in install.group(1):
            errors.append(f"{SEED_FILE}: {entry.name}.install still contains {old_display!r}")


def _check_metadata(entries: list[ReleaseEntry], errors: list[str]) -> None:
    data = json.loads((Path(ROOT) / METADATA_FILE).read_text(encoding="utf-8"))
    for entry in entries:
        item = data.get(entry.name, {})
        source = source_version_text(entry)
        if item.get("source_version") != source:
            errors.append(f"{METADATA_FILE}: {entry.name}.source_version is not {source!r}")
        if item.get("tag") != entry.source_tag:
            errors.append(f"{METADATA_FILE}: {entry.name}.tag is not {entry.source_tag!r}")


def _check_changelogs(entries: list[ReleaseEntry], errors: list[str]) -> None:
    for entry in entries:
        path = Path(ROOT) / _changelog(entry)
        text = path.read_text(encoding="utf-8") if path.is_file() else ""
        if not re.search(rf"(?m)^##\s*\[?{re.escape(entry.target)}\]?\s*-\s*", text):
            errors.append(f"{path}: missing release heading for {entry.target}")


def _check_snapshots(entries: list[ReleaseEntry], errors: list[str]) -> None:
    for entry in entries:
        if entry.name == "Go":
            directory = Path(ROOT) / "language/go/api"
        elif entry.name == "C#":
            continue
        else:
            directory = Path(ROOT) / DIRS[entry.name] / "api"
        for suffix in SNAPSHOT_SUFFIXES.get(entry.name, (".txt",)):
            target = directory / f"{entry.target}{suffix}"
            if not target.is_file():
                errors.append(f"missing API snapshot: {target}")
        if entry.name != "Go":
            candidate_version = Path(ROOT) / DIRS[entry.name] / "CANDIDATE_VERSION"
            old_candidate = directory / f"candidate-{entry.current}.txt"
            new_candidate = directory / f"candidate-{entry.target}.txt"
            if (candidate_version.is_file()
                    and candidate_version.read_text(encoding="utf-8").strip() == entry.target
                    and old_candidate.is_file() and not new_candidate.is_file()):
                errors.append(f"missing API snapshot: {new_candidate}")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--plan", required=True)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    if args.check == args.write:
        parser.error("choose exactly one of --check or --write")
    entries = load_plan(args.plan)
    errors = apply(entries, write=args.write)
    if errors:
        for error in errors:
            print(error)
        return 1
    print("language version bump ok" if args.check else "language version bump applied")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
