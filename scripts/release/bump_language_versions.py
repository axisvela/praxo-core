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

import datetime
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
            Op("language/objc/src/PraxoContract04Support.m", f'PXRContract04SDKVersion = @{q}{old}{q}', f'PXRContract04SDKVersion = @{q}{new}{q}'),
            Op("language/objc/tests/spec04.m", f'isEqualToString:@{q}{old}{q}', f'isEqualToString:@{q}{new}{q}'),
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


def _candidate_ops(entry: ReleaseEntry, root: Path = ROOT) -> list[Op]:
    directory = DIRS[entry.name]
    path = Path(root) / directory / "CANDIDATE_VERSION"
    if not path.is_file():
        return []
    current = path.read_text(encoding="utf-8").strip()
    if current not in (entry.current, entry.target):
        return []
    return [Op(f"{directory}/CANDIDATE_VERSION", entry.current, entry.target, "exact")]


def _rockspec_ops(entry: ReleaseEntry) -> list[Op]:
    directory = Path(DIRS[entry.name])
    old = f"{directory}/praxo-core-{entry.current}-1.rockspec"
    new = f"{directory}/praxo-core-{entry.target}-1.rockspec"
    return [] if entry.name != "Lua" else [
        Op(new, f'version = "{entry.current}-1"', f'version = "{entry.target}-1"'),
    ]


def _apply_rockspec(entry: ReleaseEntry, root: Path, write: bool, errors: list[str]) -> None:
    if entry.name != "Lua":
        return
    directory = Path(root) / DIRS[entry.name]
    old_path = directory / f"praxo-core-{entry.current}-1.rockspec"
    new_path = directory / f"praxo-core-{entry.target}-1.rockspec"
    if new_path.is_file():
        return
    if not old_path.is_file():
        errors.append(f"missing rockspec: {old_path}")
        return
    text = old_path.read_text(encoding="utf-8")
    text = text.replace(f'version = "{entry.current}-1"', f'version = "{entry.target}-1"')
    text = text.replace(f'tag = "lua/v{entry.current}"', f'tag = "lua/v{entry.target}"')
    if write:
        new_path.write_text(text, encoding="utf-8", newline="")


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
        updated = text.replace(old, new, 1)
    else:
        if old not in text:
            if new in text:
                return
            errors.append(f"{path}: missing {old!r}")
            return
        updated = text.replace(old, new)
    if write:
        path.write_text(updated, encoding="utf-8", newline="")


def _snapshot_ops(entry: ReleaseEntry, root: Path, write: bool, errors: list[str]) -> None:
    name = entry.name
    old_plain = entry.current
    new_plain = entry.target
    directory = (Path(root) / "language/go/api") if name == "Go" else (
        Path(root) / "language/csharp" if name == "C#" else Path(root) / DIRS[name] / "api"
    )
    for suffix in SNAPSHOT_SUFFIXES.get(name, (".txt",)):
        source = directory / f"{old_plain}{suffix}"
        target = directory / f"{new_plain}{suffix}"
        if target.is_file():
            continue
        if not source.is_file():
            errors.append(f"missing API snapshot: {source}")
            continue
        if write:
            text = source.read_text(encoding="utf-8").replace(old_plain, new_plain)
            target.write_text(text, encoding="utf-8", newline="")


def _changelog_path_for(entry: ReleaseEntry, root: Path) -> Path:
    return Path(root) / _path(entry.name, "CHANGELOG.md")


def _changelog_heading(entry: ReleaseEntry, text: str, date: str) -> str:
    bracketed = re.search(rf"(?m)^##\s*\[{re.escape(entry.current)}\]", text) is not None
    return f"## [{entry.target}] - {date}" if bracketed else f"## {entry.target} - {date}"


def _changelog_ops(entry: ReleaseEntry, root: Path, write: bool, errors: list[str], date: str) -> None:
    path = _changelog_path_for(entry, root)
    if not path.is_file():
        errors.append(f"missing changelog: {path}")
        return
    text = path.read_text(encoding="utf-8")
    heading = _changelog_heading(entry, text, date)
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
    source_line = f"Source version `{entry.target}`." if entry.name == "C" else f"Source tag `{entry.source_tag}`."
    section = f"## Unreleased\n\n{heading}\n\n{source_line}"
    if body:
        section += f"\n\n{body}"
    section += "\n\n"
    if write:
        path.write_text(text[: match.start()] + section + text[body_end:], encoding="utf-8", newline="")


def source_version_text(entry: ReleaseEntry) -> str:
    if entry.name == "Go":
        return f"v{entry.target}"
    if entry.name == "Lua":
        return f"{entry.target}-1"
    return entry.target


def new_status(status: str, old_tag: str, new_tag: str) -> str:
    return re.sub(r"(source tag\s+)" + re.escape(old_tag), r"\g<1>" + new_tag, status)


def _seed_line_pattern(entry: ReleaseEntry) -> re.Pattern:
    directory = DIRS[entry.name]
    return re.compile(rf'^.*"dir": "{re.escape(directory)}".*$', re.MULTILINE)


def _seed_entry_update(line: str, entry: ReleaseEntry) -> str:
    source = source_version_text(entry)
    old_display = _display(entry, entry.current)
    old_tag_match = re.search(r'"tag": "([^"]*)"', line)
    old_tag = old_tag_match.group(1) if old_tag_match else entry.source_tag[:-len(entry.target)] + entry.current

    def field(text: str, name: str, value: str) -> str:
        return re.sub(rf'"{name}": "[^"]*"', lambda _: f'"{name}": "{value}"', text, count=1)

    updated = field(line, "version", source)
    updated = field(updated, "source_version", source)
    updated = field(updated, "tag", entry.source_tag)
    updated = re.sub(
        r'("status": ")([^"]*)"',
        lambda m: m.group(1) + new_status(m.group(2), old_tag, entry.source_tag) + '"',
        updated, count=1,
    )
    updated = re.sub(
        r'("source_install": ")([^"]*)"',
        lambda m: m.group(1) + m.group(2).replace(old_display, entry.target) + '"',
        updated, count=1,
    )
    return updated


def _update_seed(entry: ReleaseEntry, root: Path, errors: list[str]) -> None:
    path = Path(root) / SEED_FILE
    if not path.is_file():
        errors.append(f"missing seed file: {path}")
        return
    text = path.read_text(encoding="utf-8")
    match = _seed_line_pattern(entry).search(text)
    if match is None:
        errors.append(f"{SEED_FILE}: no seed for {entry.name}")
        return
    updated = _seed_entry_update(match.group(0), entry)
    path.write_text(text[: match.start()] + updated + text[match.end():], encoding="utf-8", newline="")


def _update_metadata(entries: list[ReleaseEntry], root: Path, spec_version: str | None, errors: list[str]) -> None:
    path = Path(root) / METADATA_FILE
    data = json.loads(path.read_text(encoding="utf-8"))
    for entry in entries:
        item = data.get(entry.name)
        if not isinstance(item, dict):
            errors.append(f"{METADATA_FILE}: missing {entry.name}")
            continue
        old_tag = str(item.get("tag") or (entry.source_tag[:-len(entry.target)] + entry.current))
        old_display = _display(entry, entry.current)
        source = source_version_text(entry)
        item["source_version"] = source
        item["tag"] = entry.source_tag
        item["status"] = new_status(str(item.get("status", "")), old_tag, entry.source_tag)
        item["source_install"] = str(item.get("source_install", "")).replace(old_display, entry.target)
        if spec_version is not None:
            item["spec_version"] = spec_version
    path.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n", encoding="utf-8", newline="\n")


BINDING_KEYS = {
    "GNU Octave": "Octave", "OCaml": "OCaml / Caml", "Delphi / Free Pascal": "Delphi",
}


def _update_bindings(entries: list[ReleaseEntry], root: Path, target_spec_version: str | None, errors: list[str]) -> None:
    if not target_spec_version:
        errors.append("target_spec_version / --spec-version is required to update bindings additively")
        return
    path = Path(root) / BINDINGS_FILE
    data = json.loads(path.read_text(encoding="utf-8"))
    groups = {g["specVersion"]: g for g in data.get("releaseGroups", [])}
    if target_spec_version not in groups:
        errors.append(f"{BINDINGS_FILE}: missing target binding group {target_spec_version}")
        return
    releases = groups[target_spec_version]["releases"]
    for entry in entries:
        key = BINDING_KEYS.get(entry.name, entry.name)
        if key in releases and releases[key] != entry.source_tag:
            errors.append(f"{BINDINGS_FILE}: {key} already bound to {releases[key]!r} in {target_spec_version}")
            continue
        releases[key] = entry.source_tag
    path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8", newline="\n")


def _readme_updates(entries: list[ReleaseEntry], root: Path, write: bool) -> None:
    for entry in entries:
        directory = DIRS[entry.name]
        if directory == ".":
            continue
        old = _display(entry, entry.current)
        new = _display(entry, entry.target)
        old_tag = entry.source_tag[:-len(entry.target)] + entry.current
        for readme_name in ("README.md", "README.zh-CN.md"):
            path = Path(root) / directory / readme_name
            if not path.is_file():
                continue
            text = path.read_text(encoding="utf-8")
            updated = text
            for label in ("Core", "Source", "Framework"):
                updated = updated.replace(f"{label} version: `{old}`", f"{label} version: `{new}`")
            for phrase in (
                "Current source is `{old}`", "Current source version is `{old}`",
                "Current source `{old}`", "Current version is `{old}`", "Current `{old}`",
                "Source version is `{old}`", "Current source `{old}` supports",
            ):
                updated = updated.replace(phrase.format(old=old), phrase.format(old=new))
            updated = updated.replace(
                f"Tag shape: `{old_tag}`", f"Tag shape: `{entry.source_tag}`",
            )
            updated = updated.replace(f"`{old_tag}`", f"`{entry.source_tag}`")
            for phrase in (
                "当前源码版本 | `{old}`", "当前源码版本：`{old}`", "当前源码为 `{old}`",
                "当前源码 `{old}`", "源码版本：`{old}`",
            ):
                updated = updated.replace(phrase.format(old=old), phrase.format(old=new))
            for phrase in ("源码标签 | `{old}`", "源码标签：`{old}`", "源码标签 `{old}`"):
                updated = updated.replace(phrase.format(old=old_tag), phrase.format(old=entry.source_tag))
            if write and updated != text:
                path.write_text(updated, encoding="utf-8", newline="")


def _display_key(entry: ReleaseEntry) -> str:
    return entry.name


DISPLAY_MAP = {
    "Delphi / Free Pascal": "Delphi", "GNU Octave": "Octave", "OCaml": "OCaml / Caml",
}


def _matrix_display(entry: ReleaseEntry) -> str:
    return {"Delphi / Free Pascal": "Delphi", "GNU Octave": "Octave", "OCaml / Caml": "OCaml / Caml"}.get(
        entry.name, DISPLAY_MAP.get(entry.name, entry.name)
    )


def preflight(entries: list[ReleaseEntry], *, root: Path = ROOT, include_metadata: bool = False) -> list[str]:
    errors: list[str] = []
    for entry in entries:
        for op in version_ops(entry) + _candidate_ops(entry, root):
            path = Path(root) / op.path
            if not path.is_file():
                errors.append(f"preflight missing file: {path}")
                continue
            text = path.read_text(encoding="utf-8")
            if op.mode == "exact":
                if text.strip() not in (op.old, op.new):
                    errors.append(f"{path}: version {text.strip()!r} neither {op.old!r} nor {op.new!r}")
            elif op.old not in text and op.new not in text:
                errors.append(f"{path}: expected {op.old!r} or {op.new!r} not found")
        if entry.name == "Lua":
            old_spec = Path(root) / DIRS[entry.name] / f"praxo-core-{entry.current}-1.rockspec"
            new_spec = Path(root) / DIRS[entry.name] / f"praxo-core-{entry.target}-1.rockspec"
            if not old_spec.is_file() and not new_spec.is_file():
                errors.append(f"preflight missing rockspec: {old_spec}")
        ch = _changelog_path_for(entry, root)
        if not ch.is_file():
            errors.append(f"preflight missing changelog: {ch}")
        if include_metadata:
            meta_path = Path(root) / METADATA_FILE
            if not meta_path.is_file():
                errors.append(f"preflight missing metadata: {meta_path}")
    return errors


def apply(
    entries: list[ReleaseEntry],
    write: bool,
    *,
    root: Path = ROOT,
    spec_version: str | None = None,
    date: str | None = None,
    include_metadata: bool = False,
    include_bindings: bool = False,
    include_shared_docs: bool = False,
    include_parity: bool = False,
    include_snapshots: bool = False,
) -> list[str]:
    errors = preflight(entries, root=root, include_metadata=include_metadata)
    if errors and write:
        return errors
    errors = []
    resolved_date = date or datetime.date.today().isoformat()
    for entry in entries:
        for op in version_ops(entry) + _candidate_ops(entry, root):
            _replace(Path(root) / op.path, op.old, op.new, op.mode, write, errors)
        if include_snapshots:
            _snapshot_ops(entry, root, write, errors)
        _changelog_ops(entry, root, write, errors, resolved_date)
        if entry.name == "Lua":
            _apply_rockspec(entry, root, write, errors)
        _readme_updates([entry], root, write)
    if write:
        if include_metadata:
            for entry in entries:
                _update_seed(entry, root, errors)
            _update_metadata(entries, root, spec_version, errors)
        if include_bindings:
            _update_bindings(entries, root, spec_version, errors)
        if include_shared_docs:
            for rel in ("spec/languages.md",):
                path = Path(root) / rel
                if not path.is_file():
                    errors.append(f"missing shared file: {path}")
                    continue
                text = path.read_text(encoding="utf-8")
                for entry in entries:
                    old_tag = entry.source_tag[:-len(entry.target)] + entry.current
                    text = text.replace(f"`{old_tag}`", f"`{entry.source_tag}`")
                path.write_text(text, encoding="utf-8", newline="")
        if include_parity:
            for entry in entries:
                slug = Path(DIRS[entry.name]).name
                p = Path(root) / "spec" / "parity" / f"{slug}.md"
                if not p.is_file():
                    errors.append(f"missing parity file: {p}")
                    continue
                old_tag = entry.source_tag[:-len(entry.target)] + entry.current
                text = p.read_text(encoding="utf-8").replace(old_tag, entry.source_tag)
                p.write_text(text, encoding="utf-8", newline="")
    return errors


def check_applied(
    entries: list[ReleaseEntry],
    *,
    root: Path = ROOT,
    include_metadata: bool = False,
    include_bindings: bool = False,
    spec_version: str | None = None,
    prior_bindings: dict | None = None,
    prior_published: dict | None = None,
) -> list[str]:
    errors: list[str] = []
    for entry in entries:
        for op in version_ops(entry):
            path = Path(root) / op.path
            if not path.is_file():
                errors.append(f"missing file: {path}")
                continue
            text = path.read_text(encoding="utf-8")
            if op.mode == "exact" and text.strip() != op.new:
                errors.append(f"{path}: expected {op.new}, got {text.strip()}")
            elif op.mode != "exact" and op.new not in text:
                errors.append(f"{path}: expected {op.new!r} after bump")
        ch = _changelog_path_for(entry, root).read_text(encoding="utf-8")
        if not re.search(rf"(?m)^##\s*\[?{re.escape(entry.target)}\]?\s*-\s*", ch):
            errors.append(f"{_path(entry.name, 'CHANGELOG.md')}: missing release heading for {entry.target}")
    if include_metadata and prior_published is not None:
        meta = json.loads((Path(root) / METADATA_FILE).read_text(encoding="utf-8"))
        for entry in entries:
            item = meta.get(entry.name, {})
            if item.get("source_version") != source_version_text(entry):
                errors.append(f"{entry.name}: metadata source_version mismatch")
            if item.get("tag") != entry.source_tag:
                errors.append(f"{entry.name}: metadata tag mismatch")
            if item.get("published_version") != prior_published.get(entry.name):
                errors.append(f"{entry.name}: published_version changed during source bump")
            if spec_version and item.get("spec_version") != spec_version:
                errors.append(f"{entry.name}: metadata spec_version mismatch")
    if include_bindings:
        bindings = json.loads((Path(root) / BINDINGS_FILE).read_text(encoding="utf-8"))
        pairs = {
            (g["specVersion"], lang, tag)
            for g in bindings["releaseGroups"] for lang, tag in g["releases"].items()
        }
        if prior_bindings:
            prior_pairs = {
                (g["specVersion"], lang, tag)
                for g in prior_bindings["releaseGroups"] for lang, tag in g["releases"].items()
            }
            missing_prior = prior_pairs - pairs
            if missing_prior:
                errors.append(f"prior bindings were modified or removed: {sorted(missing_prior)}")
        target = spec_version
        for entry in entries:
            key = BINDING_KEYS.get(entry.name, entry.name)
            if (target, key, entry.source_tag) not in pairs:
                errors.append(f"{entry.name}: target tag not in {target} binding group")
    return errors


def _load_plan_meta(path: str | Path) -> tuple[str | None, str | None]:
    data = json.loads(Path(path).read_text(encoding="utf-8"))
    return data.get("target_spec_version"), data.get("date")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--plan", required=True)
    parser.add_argument("--write", action="store_true")
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--preflight", action="store_true")
    parser.add_argument("--language", action="append", help="restrict to specific plan language (repeatable)")
    parser.add_argument("--spec-version", help="target SPEC_VERSION for metadata and additive binding group")
    parser.add_argument("--date", help="release date for changelog heading (YYYY-MM-DD)")
    parser.add_argument("--include-metadata", action="store_true", help="also update seed and registry-metadata.json (never changes published_version or install)")
    parser.add_argument("--include-bindings", action="store_true", help="also append target tag to the target binding group additively")
    parser.add_argument("--include-shared-docs", action="store_true", help="also replace current tag reference in spec/languages.md")
    parser.add_argument("--include-parity", action="store_true", help="also update source tag in per-language parity files")
    parser.add_argument("--include-snapshots", action="store_true", help="seed versioned API snapshots by copying prior file (native generator should still be run)")
    args = parser.parse_args(argv)
    if sum(1 for flag in (args.write, args.check, args.preflight) if flag) != 1:
        parser.error("choose exactly one of --write, --check, or --preflight")

    plan_spec, plan_date = _load_plan_meta(args.plan)
    spec_version = args.spec_version or plan_spec
    date = args.date or plan_date
    entries = load_plan(args.plan)
    if args.language:
        wanted = set(args.language)
        entries = [e for e in entries if e.name in wanted]
        if {e.name for e in entries} != wanted:
            parser.error("unknown language filter in plan")

    if args.preflight:
        errors = preflight(entries, include_metadata=args.include_metadata)
    elif args.write:
        prior_published = prior_bindings = None
        if args.include_metadata:
            prior_published = {
                k: v.get("published_version")
                for k, v in json.loads(Path(METADATA_FILE).read_text(encoding="utf-8")).items()
            }
        if args.include_bindings:
            prior_bindings = json.loads(Path(BINDINGS_FILE).read_text(encoding="utf-8"))
        errors = apply(
            entries, True, spec_version=spec_version, date=date,
            include_metadata=args.include_metadata, include_bindings=args.include_bindings,
            include_shared_docs=args.include_shared_docs, include_parity=args.include_parity,
            include_snapshots=args.include_snapshots,
        )
        if not errors:
            errors = check_applied(
                entries, include_metadata=args.include_metadata,
                include_bindings=args.include_bindings, spec_version=spec_version,
                prior_bindings=prior_bindings, prior_published=prior_published,
            )
    else:
        errors = check_applied(
            entries, include_metadata=args.include_metadata,
            include_bindings=args.include_bindings, spec_version=spec_version,
        )

    if errors:
        for error in errors:
            print(error)
        return 1
    label = "preflight ok" if args.preflight else ("applied" if args.write else "check ok")
    print(f"language version bump {label}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
