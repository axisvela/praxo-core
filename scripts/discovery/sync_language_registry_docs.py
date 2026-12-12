from __future__ import annotations

import argparse
import json
import re
from pathlib import Path

from scripts.discovery.registry_catalog import content_links, examples_line, readme_routes, scenario_links
from scripts.discovery.registry_discovery import (
    community_entry, community_section, discovery, product_intro,
    render_root_llms as root_llms,
)

ROOT = Path(__file__).resolve().parents[2]
BLOCK_START = "## Registry and Coding-Agent Entry"
BLOCK_END = "## "
LANGUAGES = [
    {"dir": ".", "name": "Go", "package": "github.com/axisvela/praxo-core/v2", "registry": "Go module proxy / pkg.go.dev", "version": "v2.16.0", "source_version": "v2.16.0", "published_version": "v2.16.0", "tag": "v2.16.0", "install": "go get github.com/axisvela/praxo-core/v2@v2.16.0", "source_install": "Source checkout: . (see README)", "url": "https://pkg.go.dev/github.com/axisvela/praxo-core/v2", "status": "published v2.16.0; source tag v2.16.0; portable configuration", "tier": "Core (reference)", "docs": "https://axisvela.github.io/praxo-core/"},
    {"dir": "language/python", "name": "Python", "package": "praxo-core", "registry": "PyPI", "version": "0.17.0", "source_version": "0.17.0", "published_version": "0.17.0", "tag": "python/v0.17.0", "install": "pip install praxo-core==0.17.0", "source_install": "pip install ./language/python", "url": "https://pypi.org/project/praxo-core/0.17.0/", "status": "published 0.17.0; source tag python/v0.17.0", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/python/"},
    {"dir": "language/typescript", "name": "TypeScript", "package": "@axisvela/praxo-core", "registry": "npm", "version": "0.17.0", "source_version": "0.17.0", "published_version": "0.17.0", "tag": "typescript/v0.17.0", "install": "npm install @axisvela/praxo-core@0.17.0", "source_install": "npm install ./language/typescript", "url": "https://www.npmjs.com/package/@axisvela/praxo-core/v/0.17.0", "status": "published 0.17.0; source tag typescript/v0.17.0; portable configuration", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/typescript/"},
    {"dir": "language/java", "name": "Java", "package": "com.axisvela:praxo-core", "registry": "Maven Central", "version": "0.17.1", "source_version": "0.17.1", "published_version": "0.17.1", "tag": "java/v0.17.1", "install": "Maven: com.axisvela:praxo-core:0.17.1", "source_install": "Maven source build (see README)", "url": "https://repo1.maven.org/maven2/com/axisvela/praxo-core/0.17.1/", "status": "published 0.17.1; source tag java/v0.17.1; portable configuration", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/java/"},
    {"dir": "language/rust", "name": "Rust", "package": "praxo-core", "registry": "crates.io", "version": "0.17.0", "source_version": "0.17.0", "published_version": "0.16.0", "tag": "rust/v0.17.0", "install": "cargo add praxo-core@0.16.0", "source_install": "cargo add --path language/rust", "url": "https://crates.io/crates/praxo-core/0.16.0", "status": "published 0.16.0; source tag rust/v0.17.0; portable configuration; 0.17.0 publication pending", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/rust/"},
    {"dir": "language/csharp", "name": "C#", "package": "Praxo.Core", "registry": "NuGet", "version": "0.16.0", "source_version": "0.16.0", "published_version": "0.15.1", "tag": "csharp/v0.16.0", "install": "dotnet add package Praxo.Core --version 0.15.1", "source_install": "ProjectReference to language/csharp/Praxo.Core", "url": "https://www.nuget.org/packages/Praxo.Core/0.15.1", "status": "published 0.15.1 on NuGet; source tag csharp/v0.16.0; portable configuration; 0.16.0 publication pending; Praxo.Core.Kelivela 0.1.0 published", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/csharp/"},
    {"dir": "language/ruby", "name": "Ruby", "package": "praxo-core", "registry": "RubyGems", "version": "0.16.0", "source_version": "0.16.0", "published_version": "0.16.0", "source_install": "From language/ruby: gem build praxo-core.gemspec, then gem install ./praxo-core-0.16.0.gem", "tag": "ruby/v0.16.0", "install": "gem install praxo-core -v 0.16.0", "url": "https://rubygems.org/gems/praxo-core/versions/0.16.0", "status": "published 0.16.0; source tag ruby/v0.16.0", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/ruby/"},
    {"dir": "language/php", "name": "PHP", "package": "axisvela/praxo-core", "registry": "Packagist", "version": "0.16.0", "source_version": "0.17.0", "published_version": "0.16.0", "source_install": "Composer path repository: language/php", "tag": "php/v0.17.0", "install": "composer require axisvela/praxo-core:0.16.0", "url": "https://packagist.org/packages/axisvela/praxo-core/0.16.0", "status": "published 0.16.0 on Packagist; source tag php/v0.17.0; split v0.17.0 pushed; 0.17.0 re-index pending", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/php/"},
    {"dir": "language/dart", "name": "Dart", "package": "praxo_core", "registry": "pub.dev", "version": "0.12.2", "source_version": "0.12.2", "published_version": "0.12.2", "source_install": "dart pub add praxo_core --path language/dart", "tag": "dart/v0.12.2", "install": "dart pub add praxo_core:0.12.2", "url": "https://pub.dev/packages/praxo_core/versions/0.12.2", "status": "published 0.12.2; source tag dart/v0.12.2", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/dart/"},
    {"dir": "language/elixir", "name": "Elixir", "package": "praxo_core", "registry": "Hex", "version": "0.16.3", "source_version": "0.16.3", "published_version": "0.16.3", "tag": "elixir/v0.16.3", "install": '{:praxo_core, "~> 0.16.3"}', "source_install": '{:praxo_core, path: "language/elixir"}', "url": "https://hex.pm/packages/praxo_core/0.16.3", "status": "published 0.16.3 on Hex; source tag elixir/v0.16.3", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/elixir/"},
    {"dir": "language/erlang", "name": "Erlang", "package": "praxo_core_erlang", "registry": "Hex", "version": "0.15.1", "source_version": "0.15.1", "published_version": "0.15.1", "source_install": '{praxo_core, {path, "language/erlang"}}', "tag": "erlang/v0.15.1", "install": '{praxo_core, "0.15.1", {pkg, praxo_core_erlang}}', "url": "https://hex.pm/packages/praxo_core_erlang/0.15.1", "status": "published 0.15.1 on Hex; source tag erlang/v0.15.1", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/erlang/"},
    {"dir": "language/lua", "name": "Lua", "package": "praxo-core", "registry": "LuaRocks", "version": "0.13.0-1", "source_version": "0.13.0-1", "published_version": "0.13.0-1", "source_install": "luarocks make language/lua/praxo-core-0.13.0-1.rockspec", "tag": "lua/v0.13.0", "install": "luarocks install praxo-core 0.13.0-1", "url": "https://luarocks.org/modules/hanhhuiwen/praxo-core/0.13.0-1", "status": "published 0.13.0-1; source tag lua/v0.13.0", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/lua/"},
    {"dir": "language/perl", "name": "Perl", "package": "Praxo::Core", "registry": "CPAN (MetaCPAN index)", "version": "0.12.2", "source_version": "0.12.2", "published_version": "0.10.0", "source_install": "cpanm ./language/perl", "tag": "perl/v0.12.2", "install": "cpanm Praxo::Core@0.10.0", "url": "https://metacpan.org/dist/Praxo-Core", "status": "published baseline 0.10.0 on CPAN; source tag perl/v0.12.2; portable configuration; 0.12.2 publication pending", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/perl/"},
    {"dir": "language/ocaml", "name": "OCaml", "package": "praxo-core", "registry": "opam (pending)", "version": "0.11.1", "source_version": "0.15.0", "published_version": "", "source_install": "Source checkout: language/ocaml (see README build instructions)", "tag": "ocaml/v0.15.0", "install": "", "url": "https://github.com/axisvela/praxo-core-ocaml", "status": "not published; split repository tagged v0.13.0; opam replacement submission pending; source tag ocaml/v0.15.0", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/ocaml/"},
    {"dir": "language/haskell", "name": "Haskell", "package": "praxo-core", "registry": "Hackage", "version": "0.14.0", "source_version": "0.14.0", "published_version": "0.13.0", "source_install": "cabal build --project-dir=language/haskell", "tag": "haskell/v0.14.0", "install": "cabal install --lib praxo-core-0.13.0", "url": "https://hackage.haskell.org/package/praxo-core-0.13.0", "status": "published 0.13.0 on Hackage; source tag haskell/v0.14.0; portable configuration; 0.14.0 publication pending", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/haskell/"},
    {"dir": "language/julia", "name": "Julia", "package": "PraxoCore", "registry": "Julia General (pending)", "version": "0.10.0", "source_version": "0.14.0", "published_version": "", "source_install": 'Pkg.develop(path="language/julia")', "tag": "julia/v0.14.0", "install": "", "url": "https://github.com/axisvela/PraxoCore.jl", "status": "source tag julia/v0.14.0; General Registry pending", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/julia/"},
    {"dir": "language/swift", "name": "Swift", "package": "praxo-core-swift", "registry": "Swift Package Index", "version": "0.13.0", "source_version": "0.14.0", "published_version": "0.13.0", "source_install": '.package(path: "language/swift")', "tag": "swift/v0.14.0", "install": '.package(url: "https://github.com/axisvela/praxo-core-swift.git", exact: "0.13.0")', "url": "https://swiftpackageindex.com/axisvela/praxo-core-swift", "status": "published 0.13.0 on SPI; source tag swift/v0.14.0; 0.14.0 split/index pending", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/swift/"},
    {"dir": "language/nim", "name": "Nim", "package": "praxo_core", "registry": "Nimble/nim-lang packages (unverified)", "version": "0.9.0", "source_version": "0.13.0", "published_version": "", "source_install": "Source checkout: language/nim (see README build instructions)", "tag": "nim/v0.13.0", "install": "", "url": "https://github.com/axisvela/praxo-core-nim", "status": "source tag nim/v0.13.0; split repository tagged v0.11.0; nimpkgs recrawl pending", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/nim/"},
    {"dir": "language/v", "name": "V", "package": "axisvela.praxocore", "registry": "VPM", "version": "0.11.0", "source_version": "0.12.0", "published_version": "0.11.0", "source_install": "Source checkout: language/v (see README build instructions)", "tag": "v/v0.12.0", "install": "v install axisvela.praxocore", "url": "https://vpm.vlang.io/packages/axisvela.praxocore", "status": "published 0.11.0 on VPM; source tag v/v0.12.0; 0.12.0 index pending", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/v/"},
    {"dir": "language/d", "name": "D", "package": "praxo-core", "registry": "DUB", "version": "0.11.0", "source_version": "0.12.0", "published_version": "0.11.0", "source_install": "dub build --root=language/d", "tag": "d/v0.12.0", "install": "dub add praxo-core@0.11.0", "url": "https://code.dlang.org/packages/praxo-core", "status": "published 0.11.0 on DUB; source tag d/v0.12.0; 0.12.0 index pending", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/d/"},
    {"dir": "language/powershell", "name": "PowerShell", "package": "praxo-core-ps", "registry": "PowerShell Gallery", "version": "0.12.0", "source_version": "0.12.0", "published_version": "0.12.0", "source_install": "Install-Module praxo-core-ps", "tag": "powershell/v0.12.0", "install": "Install-Module praxo-core-ps -RequiredVersion 0.12.0", "url": "https://www.powershellgallery.com/packages/praxo-core-ps/0.12.0", "status": "published 0.12.0; source tag powershell/v0.12.0", "tier": "Core (.NET)", "docs": "https://axisvela.github.io/praxo-core/languages/powershell/"},
    {"dir": "language/r", "name": "R", "package": "praxocore", "registry": "r-universe", "version": "0.17.0", "source_version": "0.17.0", "published_version": "0.16.0", "tag": "r/v0.17.0", "install": 'install.packages("praxocore", repos = "https://axisvela.r-universe.dev")', "source_install": "R CMD INSTALL language/r", "url": "https://axisvela.r-universe.dev/praxocore", "status": "published 0.16.0 on r-universe; source tag r/v0.17.0; portable configuration; 0.17.0 publication pending; CRAN not published", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/r/", "registry_title": "Native R Framework for PRAXO-CORE", "llms_title": "PRAXO-CORE R Framework", "intro": "PRAXO-CORE (also written praxocore) is a native R agent framework for governed agent execution, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the R-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness."},
    {"dir": "language/matlab", "name": "MATLAB", "package": "PRAXO-CORE", "registry": "MATLAB File Exchange", "version": "0.10.0", "source_version": "0.13.0", "published_version": "0.10.0", "source_install": "Source checkout: language/matlab and language/matlab-octave-core (see README)", "tag": "matlab/v0.13.0", "install": "File Exchange entry 185166 (0.10.0)", "url": "https://www.mathworks.com/matlabcentral/fileexchange/185166-praxo-core", "status": "published 0.10.0 on MATLAB File Exchange; source tag matlab/v0.13.0; MATLAB runtime unverified", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/matlab/"},
    {"dir": "language/octave", "name": "GNU Octave", "package": "praxo-core", "registry": "Octave Packages", "version": "0.9.0", "source_version": "0.13.0", "published_version": "0.9.0", "source_install": "Source checkout: language/octave and language/matlab-octave-core (see README)", "tag": "octave/v0.13.0", "install": "pkg install -forge praxo-core", "url": "https://gnu-octave.github.io/packages/praxo-core/", "status": "published 0.9.0 on Octave Packages; source tag octave/v0.13.0; Octave 11.3.0 verification", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/octave/"},
    {"dir": "language/delphi", "name": "Delphi / Free Pascal", "package": "PRAXO-CORE", "registry": "GitHub release (OPM listing unverified)", "version": "0.13.0", "source_version": "0.13.0", "published_version": "0.12.2", "source_install": "Source checkout: language/delphi (see README)", "tag": "delphi/v0.13.0", "install": "Download 0.12.2.0 OPM assets from https://github.com/axisvela/praxo-core/releases/tag/delphi%2Fv0.12.2", "url": "https://github.com/axisvela/praxo-core/releases/tag/delphi%2Fv0.12.2", "status": "published 0.12.2 GitHub OPM assets in src layout; source tag delphi/v0.13.0; portable configuration; 0.13.0 publication pending; OPM listing unverified; FPC 3.2.2 Windows i386 evidence only, Lazarus IDE/widgetsets unverified", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/delphi/"},
    {"dir": "language/objc", "name": "Objective-C", "package": "praxo-core-objc", "registry": "Source", "version": "0.8.0", "source_version": "0.12.0", "published_version": "", "source_install": "See README/SETUP.md", "tag": "objc/v0.12.0", "install": "", "url": "", "status": "source-only; source tag objc/v0.12.0", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/objc/"},
    {"dir": "language/c", "name": "C", "package": "praxo-core-c", "registry": "xmake", "version": "0.16.0", "source_version": "0.19.0", "published_version": "0.16.0", "source_install": "CMake source build (see README)", "tag": "c/v0.19.0", "install": "xrepo install praxo-core", "url": "https://packages.xmake.io/packages/praxo-core", "status": "published on xmake 0.16.0; source tag c/v0.19.0; vcpkg and Conan submissions open", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/c/"},
    {"dir": "language/cpp", "name": "C++", "package": "praxo-core-cpp", "registry": "xmake", "version": "0.12.0", "source_version": "0.15.0", "published_version": "0.12.0", "source_install": "CMake source build (see README)", "tag": "cpp/v0.15.0", "install": "xrepo install praxo-core-cpp", "url": "https://packages.xmake.io/packages/praxo-core-cpp", "status": "published on xmake 0.12.0; source tag cpp/v0.15.0; next xmake update pending; vcpkg and Conan submissions open", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/cpp/"},
    {"dir": "language/fortran", "name": "Fortran", "package": "praxo-core-fortran", "registry": "Source / CMake", "version": "0.13.0", "source_version": "0.16.0", "published_version": "", "source_install": "Source build (see README)", "tag": "fortran/v0.16.0", "install": "", "url": "", "status": "source-only; source tag fortran/v0.16.0", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/fortran/"},
    {"dir": "language/cobol", "name": "COBOL", "package": "praxo-core-cobol", "registry": "Source", "version": "0.9.0", "source_version": "0.12.0", "published_version": "", "source_install": "Source build (see README)", "tag": "cobol/v0.12.0", "install": "", "url": "", "status": "source-only; source tag cobol/v0.12.0", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/cobol/"},
    {"dir": "language/zig", "name": "Zig", "package": "praxo-core-zig", "registry": "Source", "version": "0.11.0", "source_version": "0.13.0", "published_version": "", "source_install": "Source build (see README)", "tag": "zig/v0.13.0", "install": "", "url": "", "status": "source-only; source tag zig/v0.13.0", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/zig/"},
    {"dir": "language/matlab-octave-core", "name": "MATLAB/Octave shared core", "package": "shared implementation", "registry": "shared source", "version": "0.10.0", "source_version": "0.10.0", "published_version": "", "source_install": "Not a standalone package", "tag": "", "install": "", "url": "", "status": "shared implementation released through matlab/v0.10.0 and octave/v0.10.0; use MATLAB or Octave package", "tier": "Shared", "docs": "https://axisvela.github.io/praxo-core/languages/"},
]


for entry in LANGUAGES:
    entry.setdefault("source_version", entry["version"])
    entry.setdefault("source_install", entry["install"])
    entry.setdefault("published_version", "")
    entry["spec_version"] = "0.3.0" if entry["name"] in {"Go","Python","TypeScript","Java","Rust","C#","PowerShell","PHP","Ruby","Lua","C","C++","Swift","Julia","Dart","Haskell","R","Fortran","MATLAB","GNU Octave","Perl","Delphi / Free Pascal","OCaml","Objective-C","Elixir","Erlang","Nim","V","D","Zig","COBOL"} else "0.2.0"

MANIFEST = ROOT / "language" / "registry-metadata.json"
ADAPTER_STATUS = ROOT / "docs" / "languages" / "adapter-status.md"
CAPABILITY_SECTIONS = (
    ("Model (OpenAI-Compatible)", "OpenAI-compatible model"),
    ("Model (Anthropic Native)", "Anthropic model"),
    ("Model (Gemini Native)", "Gemini model"),
    ("MCP", "MCP client"),
    ("Harmovela", "Harmovela sink"),
    ("OpenTelemetry", "OpenTelemetry sink"),
    ("Delegation", "Subagent delegation"),
    ("Retriever", "Retriever"),
)
_CAPABILITIES: dict[str, dict[str, tuple[str, str]]] | None = None


def adapter_capabilities() -> dict[str, dict[str, tuple[str, str]]]:
    global _CAPABILITIES
    if _CAPABILITIES is not None:
        return _CAPABILITIES
    text = ADAPTER_STATUS.read_text(encoding="utf-8")
    result: dict[str, dict[str, tuple[str, str]]] = {}
    for heading, label in CAPABILITY_SECTIONS:
        match = re.search(
            r"## " + re.escape(heading) + r"\n(.*?)(?=\n## |\Z)", text, re.DOTALL
        )
        if not match:
            raise ValueError("adapter-status.md: missing section " + heading)
        rows: dict[str, tuple[str, str]] = {}
        for line in match.group(1).splitlines():
            if not line.startswith("| ") or line.startswith("| Language") or line.startswith("| ---"):
                continue
            cells = [cell.strip() for cell in line.strip("|").split("|")]
            language = cells[0]
            if language.startswith("All other") or language.startswith("Other"):
                continue
            if language in rows:
                raise ValueError(
                    "adapter-status.md: duplicate " + label + " row for " + language
                )
            rows[language] = (cells[1], " | ".join(cells[2:]).strip())
        result[label] = rows
    _CAPABILITIES = result
    return result


def capability_rows(entry: dict) -> list[tuple[str, str, str]] | None:
    if entry["name"] == "MATLAB/Octave shared core":
        return None
    capabilities = adapter_capabilities()
    rows: list[tuple[str, str, str]] = []
    for _, label in CAPABILITY_SECTIONS:
        status, notes = capabilities[label].get(entry["name"], ("not implemented", ""))
        rows.append((label, status, notes))
    return rows


def capabilities_registry(entry: dict) -> str:
    rows = capability_rows(entry)
    if rows is None:
        return ""
    lines = ["## Capabilities and Status", "", "| Adapter | Status | Detail |", "| --- | --- | --- |"]
    for label, status, notes in rows:
        lines.append(f"| {label} | {status} | {notes} |")
    return "\n".join(lines) + "\n\n"


def capabilities_llms(entry: dict) -> str:
    rows = capability_rows(entry)
    if rows is None:
        return ""
    lines = ["## Capabilities and Status", ""]
    for label, status, notes in rows:
        suffix = f" ({notes})" if notes and notes != "-" else ""
        lines.append(f"- {label}: {status}{suffix}")
    return "\n".join(lines) + "\n\n"


def published_available(entry: dict) -> bool:
    return bool(
        entry.get("published_version") and entry.get("url")
        and entry["status"].startswith("published")
        and "source-only" not in entry["status"]
        and "shared implementation" not in entry["status"]
    )


def published_version_label(entry: dict) -> str:
    return f"`{entry['published_version']}`" if published_available(entry) else "not published"


def published_install_label(entry: dict) -> str:
    return f"`{entry['install']}`" if published_available(entry) else "not published"


def manifest_data() -> dict[str, dict]:
    fields = (
        "dir", "package", "registry", "source_version", "published_version", "spec_version",
        "install", "source_install", "tag", "status", "docs", "url", "tier",
    )
    return {
        entry["name"]: {field: entry[field] for field in fields} | {"discovery": discovery(entry)}
        for entry in LANGUAGES
    }


def rel_link(target: str, entry_dir: Path) -> str:
    return Path(target).relative_to(ROOT).as_posix() if entry_dir == ROOT else "../../" + Path(target).relative_to(ROOT).as_posix()


def entry_paths(entry: dict) -> tuple[Path, Path, Path, Path]:
    directory = ROOT / entry["dir"]
    return (
        directory / "README.md",
        directory / "REGISTRY.md",
        directory / "llms.txt",
        directory / "llms.md",
    )


def block(entry: dict, directory: Path) -> str:
    base = "https://github.com/axisvela/praxo-core/blob/main"
    relative = Path(entry["dir"]).as_posix()
    prefix = base if relative == "." else f"{base}/{relative}"
    coding = f"{base}/docs/getting-started/coding-agents.md"
    registry = f"[{entry['registry']}]({entry['url']})" if entry["url"] else entry["registry"]
    if relative == ".":
        registry = "[Language Release Index](docs/languages/registry-status.md)"
    routes = (
        "- [Language implementations](language)\n"
        "- [Examples](docs/getting-started/examples.md)\n"
        "- [Scenario tutorials](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/)\n"
        "- [Reference applications](#reference-applications)\n"
        if relative == "."
        else readme_routes(entry)
    )
    return (
        f"{BLOCK_START}\n\n"
        f"{routes}"
        f"- Registry introduction: [REGISTRY.md]({prefix}/REGISTRY.md)\n"
        f"- Machine-readable entry: [llms.txt]({prefix}/llms.txt) and [llms.md]({prefix}/llms.md)\n"
        f"- Coding-agent contract: [docs/getting-started/coding-agents.md]({coding})\n"
        f"- Registry: {registry}\n"
        f"{community_entry(entry)}"
    )


def insert_block(readme: Path, entry: dict) -> None:
    directory = readme.parent
    if not readme.is_file():
        readme.write_text(
            f"# PRAXO-CORE {entry['name']}\n\n"
            + product_intro(entry) + "\n\n"
            + block(entry, directory),
            encoding="utf-8",
        )
        return
    text = readme.read_text(encoding="utf-8")
    intro_end = text.find("\n## ")
    intro_end = len(text) if intro_end == -1 else intro_end
    if "praxocore" not in text[:intro_end].lower():
        text = text[:intro_end].rstrip() + "\n\n" + product_intro(entry) + "\n" + text[intro_end:]
    if BLOCK_START in text:
        pattern = re.compile(
            r"## Registry and Coding-Agent Entry\n.*?(?=\n## |\Z)",
            re.DOTALL,
        )
        text = pattern.sub(block(entry, directory).rstrip() + "\n", text, count=1)
        readme.write_text(text, encoding="utf-8")
        return
    marker = "\n## "
    index = text.find(marker)
    if index == -1:
        text = text.rstrip() + "\n\n" + block(entry, directory)
    else:
        text = text[:index] + "\n" + block(entry, directory) + text[index:]
    readme.write_text(text, encoding="utf-8")


def render_registry(entry: dict, directory: Path) -> str:
    summary = product_intro(entry)
    registry = f"[{entry['registry']}]({entry['url']})" if entry["url"] else entry["registry"]
    published_version = published_version_label(entry)
    published_install = published_install_label(entry)
    examples = examples_line(directory)
    registry_title = entry.get("registry_title") or f"PRAXO-CORE {entry['name']} Registry Introduction"
    return f"""# {registry_title}

## Positioning

{summary}

**Status:** {entry['status']}. Source version `{entry['source_version']}`, source
tag `{entry['tag'] or 'not tagged'}`. Published registry version: {published_version}. Registry
pages are release snapshots; verify the published version before relying on a feature.

## Package

| Field | Value |
| --- | --- |
| Package | `{entry['package']}` |
| Registry | {registry} |
| Source version | `{entry['source_version']}` |
| Published registry version | {published_version} |
| Install (published) | {published_install} |
| Install (source/release prepared) | `{entry['source_install']}` |
| Source tag | `{entry['tag'] or 'not tagged'}` |
| Tier | {entry['tier']} |
| Contract | `SPEC_VERSION` `{entry['spec_version']}` |
| Documentation | {entry['docs']} |

## Get Started

Follow the [language README]({entry['docs']}) for runtime prerequisites,
installation, a first run, and local verification. The package table distinguishes
published installation from source builds; a pending registry is not available.

## Examples, Tutorials, and Applications

{examples}{content_links(directory)}- [llms.txt](llms.txt): compact machine-readable entry for this language.
- [llms.md](llms.md): Markdown version of the same entry.
- [Coding-agent contract]({rel_link(ROOT / 'docs/getting-started/coding-agents.md', directory)}): explicit
  scope, final-argument authorization, denial tests, and verification commands.

{capabilities_registry(entry)}## Boundaries

- PRAXO-CORE is an embeddable, MIT-licensed execution kernel, not a hosted
  model, workflow engine, identity provider, or safety controller.
- Do not infer exactly-once execution, complete sandbox isolation, production
  security certification, live-provider behavior, or physical safety from this
  package.
- Check the registry page and source tag for the exact version; source READMEs
  and canonical documentation may be newer than a published registry page.
- Reference application sources are not end-to-end portfolio acceptance. See each
  README and the [verification evidence](https://axisvela.github.io/praxo-core/project/evaluation/verification-evidence/).

{community_section(entry)}
""".rstrip() + "\n"


def render_llms(entry: dict, directory: Path, markdown: bool) -> str:
    registry = f"[{entry['registry']}]({entry['url']})" if entry["url"] else entry["registry"]
    coding = rel_link(ROOT / "docs/getting-started/coding-agents.md", directory)
    heading = "#"
    published_version = published_version_label(entry)
    published_install = published_install_label(entry)
    examples = examples_line(directory)
    llms_title = entry.get("llms_title") or f"PRAXO-CORE {entry['name']}"
    body = f"""{heading} {llms_title}

{product_intro(entry)}

This is a language-specific discovery entry, not a guarantee of indexing or adoption.

## Package

- package: `{entry['package']}`
- registry: {registry}
- source_version: `{entry['source_version']}`
- published_version: {published_version}
- install_published: {published_install}
- install_source: `{entry['source_install']}`
- source_tag: `{entry['tag'] or 'not tagged'}`
- tier: {entry['tier']}
- contract: `SPEC_VERSION` `{entry['spec_version']}`
- documentation: {entry['docs']}

## Start

- README: `README.md`
- Registry introduction: `REGISTRY.md`
- Markdown entry: `llms.md`
- Compact entry: `llms.txt`
{examples}{content_links(directory)}- Coding-agent contract: {coding}

{capabilities_llms(entry)}## Boundaries

- In-process framework; not a model provider, hosted service, workflow engine,
  identity provider, or safety controller.
- No exactly-once, sandbox-isolation, production-security, real-time, or
  physical-safety claim.
- Registry pages are release snapshots. Verify the published version and read the
  canonical documentation for behavior and limits.
- Reference application sources are not end-to-end portfolio acceptance.

{community_section(entry)}
"""
    return (body if markdown else body.replace("## ", "# ")).rstrip() + "\n"


def root_language_rows() -> list[tuple[str, str, str, str, str]]:
    rows: list[tuple[str, str, str, str, str]] = []
    for entry in LANGUAGES:
        if "shared implementation" in entry["status"]:
            continue
        registry = f"[{entry['registry']}]({entry['url']})" if entry["url"] else entry["registry"]
        rows.append(
            (
                entry["name"],
                f"`{entry['package']}`",
                registry,
                published_version_label(entry),
                entry["docs"],
            )
        )
    return rows


def render_root_registry(entry: dict | None = None) -> str:
    rows = "\n".join("| " + " | ".join(row) + " |" for row in root_language_rows())
    return f"""# PRAXO-CORE Registry Introduction

**Status:** multi-language framework. Go is the reference implementation; each
language implementation has its own package, documented scope, and evidence.

## Positioning

PRAXO-CORE (also written praxocore) is an embeddable, MIT-licensed agent framework with explicit policy
controls, checkpoints, and event tracing. It is not a Go-only framework.

## Get Started

Choose a package below, then follow its language documentation for prerequisites,
installation, and a first run. The [consumer starters](docs/getting-started/coding-agents.md)
exercise published packages with deterministic allow/deny checks; live models
require separately configured providers and credentials.

## Languages

| Language | Package | Registry | Published version | Documentation |
| --- | --- | --- | --- | --- |
{rows}

Source releases, package-registry publication, conformance, and production
verification are separate claims. Check each language's registry page and
documentation before relying on a version or feature.

## Canonical source and dedicated repositories

- Canonical source: https://github.com/axisvela/praxo-core
- Language implementations: https://github.com/axisvela/praxo-core/tree/main/language
- Dedicated language repositories are listed in the
  [language repository index](docs/languages/repositories.md).

## Examples

- Task-oriented catalog: [docs Examples](docs/getting-started/examples.md)
- Repository catalog: [language/go/examples/README.md](language/go/examples/README.md)
- Live model: [language/go/examples/live-model](language/go/examples/live-model/README.md)
- Scenario tutorials: [language/go/Tutorial](language/go/Tutorial/README.md)
- Reference application: [language/go/application](language/go/application/README.md)
- Language examples: `language/<language>/examples/`
{scenario_links()}

## Boundaries

- PRAXO-CORE is an embeddable, MIT-licensed execution kernel, not a hosted
  model, workflow engine, identity provider, or safety controller.
- Do not infer exactly-once execution, complete sandbox isolation, production
  security certification, live-provider behavior, or physical safety from a
  package.
- Registry pages are release snapshots; the canonical documentation may be newer.
- Reference application source does not establish end-to-end portfolio acceptance.

{community_section(entry)}
""".rstrip() + "\n"


def render_root_llms(entry: dict | None = None) -> str:
    return root_llms(root_language_rows(), scenario_links(), entry)


def write_entry(entry: dict) -> None:
    readme, registry, llms_txt, llms_md = entry_paths(entry)
    directory = readme.parent
    directory.mkdir(parents=True, exist_ok=True)
    insert_block(readme, entry)
    if entry["dir"] == ".":
        registry.write_text(render_root_registry(entry), encoding="utf-8")
        llms_md.write_text(render_root_llms(entry), encoding="utf-8")
        return
    registry.write_text(render_registry(entry, directory), encoding="utf-8")
    llms_txt.write_text(render_llms(entry, directory, markdown=False), encoding="utf-8")
    llms_md.write_text(render_llms(entry, directory, markdown=True), encoding="utf-8")


def coding_agent_files() -> dict[Path, str]:
    path = ROOT / "docs/getting-started/agent-integration.json"
    data = json.loads(path.read_text(encoding="utf-8"))
    metadata = manifest_data()
    for entry in data["languages"]:
        published = metadata[entry["language"]]
        entry.update(
            version=published["published_version"].removeprefix("v"),
            install=published["install"], registryPage=published["url"], package=published["package"],
        )
    files = {path: json.dumps(data, indent=2, ensure_ascii=False) + "\n"}
    versions = {entry["language"]: entry["version"] for entry in data["languages"]}
    for prefix in ("", "zh-CN/"):
        page = ROOT / "docs" / prefix / "getting-started/coding-agents.md"
        sections = page.read_text(encoding="utf-8").split("\n## ", 2)
        sections[1] = re.sub(
            r"^(\| ([^|]+) \| `[^`]+` \| )`[^`]+`( \|[^\n]*)$",
            lambda match: match[1] + f"`{versions[match[2]]}`" + match[3]
            if match[2] in versions else match[0],
            sections[1], flags=re.MULTILINE,
        )
        files[page] = "\n## ".join(sections)
    return files


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    missing: list[str] = []
    expected = coding_agent_files()
    for entry in LANGUAGES:
        readme, registry, llms_txt, llms_md = entry_paths(entry)
        if args.check:
            if not readme.is_file():
                missing.append(str(readme.relative_to(ROOT)))
            else:
                text = readme.read_text(encoding="utf-8")
                match = re.search(r"## Registry and Coding-Agent Entry\n.*?(?=\n## |\Z)", text, re.DOTALL)
                if not match or match[0].strip() != block(entry, readme.parent).strip():
                    missing.append(f"{readme.relative_to(ROOT)}: stale registry block")
                if "praxocore" not in text.split("\n## ", 1)[0].lower():
                    missing.append(f"{readme.relative_to(ROOT)}: missing product alias in introduction")
            expected[registry] = render_root_registry(entry) if entry["dir"] == "." else render_registry(entry, registry.parent)
            expected[llms_md] = render_root_llms(entry) if entry["dir"] == "." else render_llms(entry, registry.parent, True)
            if entry["dir"] != ".":
                expected[llms_txt] = render_llms(entry, registry.parent, False)
            elif not llms_txt.is_file():
                missing.append(str(llms_txt.relative_to(ROOT)))
        else:
            write_entry(entry)
    expected[MANIFEST] = json.dumps(manifest_data(), indent=2, sort_keys=True) + "\n"
    for path, text in expected.items():
        if not args.check:
            path.write_text(text, encoding="utf-8")
        elif not path.is_file():
            missing.append(str(path.relative_to(ROOT)))
        elif (json.loads(path.read_text(encoding="utf-8")) != json.loads(text) if path == MANIFEST
              else path.read_text(encoding="utf-8") != text):
            missing.append(f"{path.relative_to(ROOT)}: stale registry metadata or coding-agent entry")
    if missing:
        print("\n".join(missing))
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
