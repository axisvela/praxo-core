from __future__ import annotations

import argparse
import json
import re
from pathlib import Path

from scripts.discovery.jvm_install import llms_lines as jvm_llms_lines
from scripts.discovery.jvm_install import registry_rows as jvm_registry_rows
from scripts.discovery.registry_catalog import content_links, examples_line, readme_routes, scenario_links
from scripts.discovery.registry_discovery import (
    community_entry, community_section, discovery, product_intro,
    render_root_llms as root_llms,
)

ROOT = Path(__file__).resolve().parents[2]
BLOCK_START = "## Registry and Coding-Agent Entry"
BLOCK_END = "## "
LANGUAGES = [
    {"dir": ".", "name": "Go", "package": "github.com/axisvela/praxo-core-go/v2", "registry": "Go module proxy / pkg.go.dev", "version": "v2.27.0", "source_version": "v2.27.0", "published_version": "v2.27.0", "tag": "go/v2.27.0", "install": "go get github.com/axisvela/praxo-core-go/v2", "source_install": "Source checkout: language/go (see README)", "url": "https://pkg.go.dev/github.com/axisvela/praxo-core-go/v2", "status": "published v2.27.0; source tag go/v2.27.0 and module tag v2.27.0 with GitHub Releases; isolated published-package allow/deny consumer passed 2027-01-01; portable configuration", "tier": "Core (reference)", "docs": "https://axisvela.github.io/praxo-core/"},
    {"dir": "language/python", "name": "Python", "package": "praxo-core", "registry": "PyPI", "version": "0.29.0", "source_version": "0.29.0", "published_version": "0.29.0", "tag": "python/v0.29.0", "install": "pip install praxo-core", "source_install": "pip install ./language/python", "url": "https://pypi.org/project/praxo-core/", "status": "published 0.29.0; source tag python/v0.29.0; portable configuration", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/python/"},
    {"dir": "language/typescript", "name": "TypeScript", "package": "@axisvela/praxo-core", "registry": "npm", "version": "0.29.0", "source_version": "0.29.0", "published_version": "0.29.0", "tag": "typescript/v0.29.0", "install": "npm install @axisvela/praxo-core", "source_install": "npm install ./language/typescript", "url": "https://www.npmjs.com/package/@axisvela/praxo-core", "status": "published 0.29.0 after staged approval; source tag typescript/v0.29.0; portable configuration", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/typescript/"},
    {"dir": "language/java", "name": "Java", "package": "com.axisvela:praxo-core", "registry": "Maven Central", "version": "0.29.0", "source_version": "0.29.0", "release_jar_version": "0.29.0", "published_version": "0.29.0", "tag": "java/v0.29.0", "install": "Maven: com.axisvela:praxo-core", "source_install": "Maven source build (see README)", "url": "https://repo1.maven.org/maven2/com/axisvela/praxo-core/", "status": "published 0.29.0 on Maven Central; source tag java/v0.29.0 pushed and JAR Release built; Maven Central publication verified 2027-01-01", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/java/"},
    {"dir": "language/rust", "name": "Rust", "package": "praxo-core", "registry": "crates.io", "version": "0.28.0", "source_version": "0.28.0", "published_version": "0.28.0", "tag": "rust/v0.28.0", "install": "cargo add praxo-core", "source_install": "cargo add --path language/rust", "url": "https://crates.io/crates/praxo-core", "status": "published 0.28.0; source tag rust/v0.28.0; portable configuration", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/rust/"},
    {"dir": "language/csharp", "name": "C#", "package": "Praxo.Core", "registry": "NuGet", "version": "0.26.1", "source_version": "0.26.1", "published_version": "0.26.1", "tag": "csharp/v0.26.1", "install": "dotnet add package Praxo.Core", "source_install": "ProjectReference to language/csharp/Praxo.Core", "url": "https://www.nuget.org/packages/Praxo.Core", "status": "published 0.26.1 on NuGet; source tag csharp/v0.26.1; portable configuration; Praxo.Core.Kelivela 0.1.0 published", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/csharp/"},
    {"dir": "language/ruby", "name": "Ruby", "package": "praxo-core", "registry": "RubyGems", "version": "0.27.0", "source_version": "0.27.0", "published_version": "0.27.0", "source_install": "From language/ruby: gem build praxo-core.gemspec, then gem install ./praxo-core-0.27.0.gem", "tag": "ruby/v0.27.0", "install": "gem install praxo-core", "url": "https://rubygems.org/gems/praxo-core", "status": "published 0.27.0; source tag ruby/v0.27.0", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/ruby/"},
    {"dir": "language/php", "name": "PHP", "package": "axisvela/praxo-core", "registry": "Packagist", "version": "0.28.0", "source_version": "0.28.0", "published_version": "0.28.0", "source_install": "Composer path repository: language/php", "tag": "php/v0.28.0", "install": "composer require axisvela/praxo-core", "url": "https://packagist.org/packages/axisvela/praxo-core", "status": "published 0.28.0 on Packagist; source tag php/v0.28.0 and split v0.28.0 with GitHub Releases; Packagist metadata and isolated Composer consumer verified 2027-01-01 at split commit 4666a35bab73 (no path repository or local fallback); portable configuration", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/php/"},
    {"dir": "language/dart", "name": "Dart", "package": "praxo_core", "registry": "pub.dev", "version": "0.23.1", "source_version": "0.23.1", "published_version": "0.23.1", "source_install": "dart pub add praxo_core --path language/dart", "tag": "dart/v0.23.1", "install": "dart pub add praxo_core", "url": "https://pub.dev/packages/praxo_core", "status": "published 0.23.1; source tag dart/v0.23.1", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/dart/"},
    {"dir": "language/elixir", "name": "Elixir", "package": "praxo_core", "registry": "Hex", "version": "0.27.1", "source_version": "0.27.1", "published_version": "0.27.1", "tag": "elixir/v0.27.1", "install": "{:praxo_core, \"~> 0.27.1\"}", "source_install": "{:praxo_core, path: \"language/elixir\"}", "url": "https://hex.pm/packages/praxo_core", "status": "published 0.27.1 on Hex; source tag elixir/v0.27.1", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/elixir/"},
    {"dir": "language/erlang", "name": "Erlang", "package": "praxo_core_erlang", "registry": "Hex", "version": "0.26.0", "source_version": "0.26.0", "published_version": "0.26.0", "source_install": "{praxo_core, {path, \"language/erlang\"}}", "tag": "erlang/v0.26.0", "install": "{praxo_core, \"0.26.0\", {pkg, praxo_core_erlang}}", "url": "https://hex.pm/packages/praxo_core_erlang", "status": "published 0.26.0 on Hex; source tag erlang/v0.26.0", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/erlang/"},
    {"dir": "language/lua", "name": "Lua", "package": "praxo-core", "registry": "LuaRocks", "version": "0.24.1-1", "source_version": "0.24.1-1", "published_version": "0.24.1-1", "source_install": "luarocks make language/lua/praxo-core-0.24.1-1.rockspec", "tag": "lua/v0.24.1", "install": "luarocks install praxo-core", "url": "https://luarocks.org/modules/hanhhuiwen/praxo-core", "status": "published 0.24.1-1; source tag lua/v0.24.1", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/lua/"},
    {"dir": "language/perl", "name": "Perl", "package": "Praxo::Core", "registry": "CPAN (MetaCPAN index)", "version": "0.23.1", "source_version": "0.23.1", "published_version": "0.23.1", "source_install": "cpanm ./language/perl", "tag": "perl/v0.23.1", "install": "cpanm Praxo::Core", "url": "https://metacpan.org/dist/Praxo-Core", "status": "published 0.23.1 on CPAN; source tag perl/v0.23.1; portable configuration", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/perl/"},
    {"dir": "language/ocaml", "name": "OCaml", "package": "praxo-core", "registry": "opam (pending)", "version": "0.25.0", "source_version": "0.25.0", "published_version": "", "source_install": "Source checkout: language/ocaml (see README build instructions)", "tag": "ocaml/v0.25.0", "install": "", "url": "https://github.com/axisvela/praxo-core-ocaml", "status": "not published to opam; opam replacement submission pending; source tag ocaml/v0.25.0 and split v0.25.0 with GitHub Releases; canonical 0.5.0 package passed OCaml 4.14.2 and 5.5.0 CI; split payload synchronized 2027-01-01", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/ocaml/"},
    {"dir": "language/haskell", "name": "Haskell", "package": "praxo-core", "registry": "Hackage", "version": "0.24.0", "source_version": "0.24.0", "published_version": "0.24.0", "source_install": "cabal build --project-dir=language/haskell", "tag": "haskell/v0.24.0", "install": "cabal install --lib praxo-core", "url": "https://hackage.haskell.org/package/praxo-core", "status": "published 0.24.0 on Hackage; source tag haskell/v0.24.0; portable configuration", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/haskell/"},
    {"dir": "language/julia", "name": "Julia", "package": "PraxoCore", "registry": "Julia General (not registered)", "version": "0.25.0", "source_version": "0.25.0", "published_version": "", "source_install": "Pkg.develop(path=\"language/julia\")", "tag": "julia/v0.25.0", "install": "", "url": "https://github.com/axisvela/PraxoCore.jl", "status": "not published to General; registration withdrawn after upstream policy review; source tag julia/v0.25.0 and split 0.25.0 with GitHub Releases; split payload synchronized 2027-01-01; prior 0.24.0 archive consumer evidence retained", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/julia/"},
    {"dir": "language/swift", "name": "Swift", "package": "praxo-core-swift", "registry": "Swift Package Index", "version": "0.25.0", "source_version": "0.25.0", "published_version": "0.23.0", "source_install": ".package(path: \"language/swift\")", "tag": "swift/v0.25.0", "install": ".package(url: \"https://github.com/axisvela/praxo-core-swift.git\", from: \"0.23.0\")", "url": "https://swiftpackageindex.com/axisvela/praxo-core-swift", "status": "published 0.23.0 on SPI; source tag swift/v0.25.0 and split v0.25.0 with GitHub Releases; split payload synchronized 2027-01-01; SPI index and consumer acceptance remain separate", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/swift/"},
    {"dir": "language/nim", "name": "Nim", "package": "praxo_core", "registry": "Nimble/nim-lang packages (unverified)", "version": "0.23.0", "source_version": "0.23.0", "published_version": "", "source_install": "Source checkout: language/nim (see README build instructions)", "tag": "nim/v0.23.0", "install": "", "url": "https://github.com/axisvela/praxo-core-nim", "status": "source tag nim/v0.23.0 and split v0.23.0 with GitHub Releases; split payload synchronized 2027-01-01; nimpkgs recrawl pending", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/nim/"},
    {"dir": "language/v", "name": "V", "package": "axisvela.praxocore", "registry": "VPM", "version": "0.23.0", "source_version": "0.23.0", "published_version": "0.11.0", "source_install": "Source checkout: language/v (see README build instructions)", "tag": "v/v0.23.0", "install": "v install axisvela.praxocore", "url": "https://vpm.vlang.io/packages/axisvela.praxocore", "status": "published 0.11.0 on VPM; source tag v/v0.23.0 and split v0.23.0 with GitHub Releases; split payload synchronized 2027-01-01; VPM index not reverified", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/v/"},
    {"dir": "language/d", "name": "D", "package": "praxo-core", "registry": "DUB", "version": "0.23.0", "source_version": "0.23.0", "published_version": "0.21.0", "source_install": "dub build --root=language/d", "tag": "d/v0.23.0", "install": "dub add praxo-core", "url": "https://code.dlang.org/packages/praxo-core", "status": "published 0.21.0 on DUB; source tag d/v0.23.0 pushed", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/d/"},
    {"dir": "language/powershell", "name": "PowerShell", "package": "praxo-core-ps", "registry": "PowerShell Gallery", "version": "0.22.0", "source_version": "0.22.0", "published_version": "0.22.0", "source_install": "Install-Module praxo-core-ps", "tag": "powershell/v0.22.0", "install": "Install-Module praxo-core-ps", "url": "https://www.powershellgallery.com/packages/praxo-core-ps", "status": "published 0.22.0 on PowerShell Gallery (Publish-Module workflow passed); source tag powershell/v0.22.0", "tier": "Core (.NET)", "docs": "https://axisvela.github.io/praxo-core/languages/powershell/"},
    {"dir": "language/r", "name": "R", "package": "praxocore", "registry": "r-universe", "version": "0.28.1", "source_version": "0.28.1", "published_version": "0.28.1", "tag": "r/v0.28.1", "install": "install.packages(\"praxocore\", repos = \"https://axisvela.r-universe.dev\")", "source_install": "R CMD INSTALL language/r", "url": "https://axisvela.r-universe.dev/praxocore", "status": "published 0.28.1 on r-universe; source PACKAGES and platform artifacts verified 2027-01-01; source/wasm checks OK and Linux/macOS/Windows checks WARNING; source tag r/v0.28.1 with GitHub Release; CRAN not published", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/r/", "registry_title": "Native R Framework for PRAXO-CORE", "llms_title": "PRAXO-CORE R Framework", "intro": "PRAXO-CORE (also written praxocore) is a native R agent framework for governed agent execution, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the R-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness."},
    {"dir": "language/matlab", "name": "MATLAB", "package": "PRAXO-CORE", "registry": "MATLAB File Exchange", "version": "0.24.0", "source_version": "0.24.0", "published_version": "0.10.0", "source_install": "Source checkout: language/matlab and language/matlab-octave-core (see README)", "tag": "matlab/v0.24.0", "install": "File Exchange entry 185166", "url": "https://www.mathworks.com/matlabcentral/fileexchange/185166-praxo-core", "status": "published 0.10.0 on MATLAB File Exchange; source tag matlab/v0.24.0 pushed; MATLAB runtime unverified", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/matlab/"},
    {"dir": "language/octave", "name": "GNU Octave", "package": "praxo-core", "registry": "Octave Packages", "version": "0.24.0", "source_version": "0.24.0", "published_version": "0.15.0", "source_install": "Source checkout: language/octave and language/matlab-octave-core (see README)", "tag": "octave/v0.24.0", "install": "pkg install -forge praxo-core", "url": "https://gnu-octave.github.io/packages/praxo-core/", "status": "published 0.15.0 on Octave Packages; source tag octave/v0.24.0 pushed; 0.21.0 package PR #913 open; Octave 11.3.0 verification", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/octave/"},
    {"dir": "language/delphi", "name": "Delphi / Free Pascal", "package": "PRAXO-CORE", "registry": "GitHub release / OPM", "version": "0.24.0", "source_version": "0.24.0", "published_version": "0.15.0", "source_install": "Source checkout: language/delphi (see README)", "tag": "delphi/v0.24.0", "install": "Download Delphi assets from https://github.com/axisvela/praxo-core/releases", "url": "https://github.com/axisvela/praxo-core/releases", "status": "published 0.15.0 on OPM (OPM VersionAsString 0.15.0.0); source tag delphi/v0.24.0 pushed; 0.22.0 OPM zip/json on GitHub release; Lazarus IDE/widgetsets unverified; DPM deferred; FPC 3.2.2 evidence", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/delphi/"},
    {"dir": "language/objc", "name": "Objective-C", "package": "praxo-core-objc", "registry": "Source", "version": "0.23.0", "source_version": "0.23.0", "published_version": "", "source_install": "See README/SETUP.md", "tag": "objc/v0.23.0", "install": "", "url": "", "status": "source tag objc/v0.23.0 with GitHub Release; tagged CocoaPods lint passed (run 53099975457); CocoaPods Trunk retired as a release target", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/objc/"},
    {"dir": "language/c", "name": "C", "package": "praxo-core-c", "registry": "xmake", "version": "0.31.0", "source_version": "0.31.0", "published_version": "0.16.0", "source_install": "CMake source build (see README)", "tag": "c/v0.31.0", "install": "xrepo install praxo-core", "url": "https://packages.xmake.io/packages/praxo-core", "status": "published on xmake 0.16.0; source tag c/v0.31.0 pushed; xmake 0.29.1 PR #11589 open; vcpkg and Conan submissions open", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/c/"},
    {"dir": "language/cpp", "name": "C++", "package": "praxo-core-cpp", "registry": "xmake", "version": "0.26.0", "source_version": "0.26.0", "published_version": "0.12.0", "source_install": "CMake source build (see README)", "tag": "cpp/v0.26.0", "install": "xrepo install praxo-core-cpp", "url": "https://packages.xmake.io/packages/praxo-core-cpp", "status": "published on xmake 0.12.0; source tag cpp/v0.26.0 pushed; xmake 0.24.1 PR #11589 open; SPEC_VERSION 0.5.0", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/cpp/"},
    {"dir": "language/fortran", "name": "Fortran", "package": "praxo-core-fortran", "registry": "Source / CMake", "version": "0.25.0", "source_version": "0.25.0", "published_version": "", "source_install": "Source build (see README)", "tag": "fortran/v0.25.0", "install": "", "url": "", "status": "source-only; source tag fortran/v0.25.0 pushed; Source Release published", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/fortran/"},
    {"dir": "language/cobol", "name": "COBOL", "package": "praxo-core-cobol", "registry": "Source", "version": "0.21.0", "source_version": "0.21.0", "published_version": "", "source_install": "Source build (see README)", "tag": "cobol/v0.21.0", "install": "", "url": "", "status": "source-only; source tag cobol/v0.21.0 (pushed; SPEC_VERSION 0.4.0)", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/cobol/"},
    {"dir": "language/zig", "name": "Zig", "package": "praxo-core-zig", "registry": "Source", "version": "0.24.0", "source_version": "0.24.0", "published_version": "", "source_install": "Source build (see README)", "tag": "zig/v0.24.0", "install": "", "url": "", "status": "source-only; source tag zig/v0.24.0 pushed; SPEC_VERSION 0.5.0", "tier": "Core", "docs": "https://axisvela.github.io/praxo-core/languages/zig/"},
    {"dir": "language/matlab-octave-core", "name": "MATLAB/Octave shared core", "package": "shared implementation", "registry": "shared source", "version": "0.10.0", "source_version": "0.10.0", "published_version": "", "source_install": "Not a standalone package", "tag": "", "install": "", "url": "", "status": "shared implementation released through matlab/v0.10.0 and octave/v0.10.0; use MATLAB or Octave package", "tier": "Shared", "docs": "https://axisvela.github.io/praxo-core/languages/"},
]


def _tag_spec_versions() -> dict[tuple[str, str], str]:
    data = json.loads((ROOT / "spec" / "implementation-bindings.json").read_text(encoding="utf-8"))
    pairs: dict[tuple[str, str], str] = {}
    for group in data["releaseGroups"]:
        for language, tag in group["releases"].items():
            key = (language, tag)
            if key in pairs and pairs[key] != group["specVersion"]:
                raise ValueError(f"conflicting spec bindings for {key}")
            pairs[key] = group["specVersion"]
    for row in data.get("historicalReleaseBindings", []):
        key = (row["language"], row["releaseTag"])
        if key in pairs and pairs[key] != row["specVersion"]:
            raise ValueError(f"conflicting spec bindings for {key}")
        pairs[key] = row["specVersion"]
    return pairs


_SPEC_BY_NAME_TAG = _tag_spec_versions()
_BINDING_KEYS = {"GNU Octave": "Octave", "OCaml": "OCaml / Caml", "Delphi / Free Pascal": "Delphi"}

for entry in LANGUAGES:
    entry.setdefault("source_version", entry["version"])
    entry.setdefault("source_install", entry["install"])
    entry.setdefault("published_version", "")
    if entry["name"] == "MATLAB/Octave shared core":
        entry["spec_version"] = "0.2.0"
    else:
        bkey = _BINDING_KEYS.get(entry["name"], entry["name"])
        try:
            entry["spec_version"] = _SPEC_BY_NAME_TAG[(bkey, entry["tag"])]
        except KeyError as error:
            raise ValueError(f"no release binding for seed entry {entry['name']} {entry['tag']}") from error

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


def recommended_version(entry: dict) -> str:
    if published_available(entry):
        return entry["published_version"].removeprefix("v")
    return entry["source_version"].removeprefix("v")


def publication_label(entry: dict) -> str:
    if entry.get("tier") == "Shared":
        return "shared source; not a standalone package"
    if "source-only" in entry.get("status", ""):
        return "source-only; not published to a registry"
    if published_available(entry):
        return f"published on {entry['registry']}"
    return "not published to a registry"


def manifest_data() -> dict[str, dict]:
    fields = (
        "dir", "package", "registry", "source_version", "published_version", "spec_version",
        "install", "source_install", "tag", "status", "docs", "url", "tier",
    )

    def project(entry: dict) -> dict:
        data = {field: entry[field] for field in fields}
        if "release_jar_version" in entry:
            data["release_jar_version"] = entry["release_jar_version"]
        return data | {"discovery": discovery(entry)}

    return {entry["name"]: project(entry) for entry in LANGUAGES}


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
    install = published_install_label(entry)
    examples = examples_line(directory)
    registry_title = entry.get("registry_title") or f"PRAXO-CORE {entry['name']} Registry Introduction"
    return f"""# {registry_title}

## Positioning

{summary}

**Status:** {publication_label(entry)}. Current version `{entry['source_version']}`, source
tag `{entry['tag'] or 'not tagged'}`. Registry pages are release snapshots; verify
the installed package version before relying on a feature.

## Package

| Field | Value |
| --- | --- |
| Package | `{entry['package']}` |
| Registry | {registry} |
| Version | `{entry['source_version']}` |
| Install | {install} |
| Install (source/release prepared) | `{entry['source_install']}` |
{jvm_registry_rows(entry)}| Source tag | `{entry['tag'] or 'not tagged'}` |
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
- Check the installed registry page and source tag for the exact version; source
  READMEs and canonical documentation may be newer than a published registry page.
- Reference application sources are not end-to-end portfolio acceptance. See each
  README and the [verification evidence](https://axisvela.github.io/praxo-core/project/evaluation/verification-evidence/).

{community_section(entry)}
""".rstrip() + "\n"


def render_llms(entry: dict, directory: Path, markdown: bool) -> str:
    registry = f"[{entry['registry']}]({entry['url']})" if entry["url"] else entry["registry"]
    coding = rel_link(ROOT / "docs/getting-started/coding-agents.md", directory)
    heading = "#"
    install = published_install_label(entry)
    examples = examples_line(directory)
    llms_title = entry.get("llms_title") or f"PRAXO-CORE {entry['name']}"
    body = f"""{heading} {llms_title}

{product_intro(entry)}

This is a language-specific discovery entry, not a guarantee of indexing or adoption.

## Package

- package: `{entry['package']}`
- registry: {registry}
- version: `{entry['source_version']}`
- install: {install}
- install_source: `{entry['source_install']}`
{jvm_llms_lines(entry)}- source_tag: `{entry['tag'] or 'not tagged'}`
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
- Registry pages are release snapshots. Verify the installed package version and
  read the canonical documentation for behavior and limits.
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
                f"`{entry['source_version']}`",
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
shipped with the packages exercise deterministic allow/deny checks; live models
require separately configured providers and credentials.

## Languages

| Language | Package | Registry | Current version | Documentation |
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
            version=recommended_version(published),
            sourceVersion=published["source_version"].removeprefix("v"),
            install=published["install"], registryPage=published["url"], package=published["package"],
        )
    files = {path: json.dumps(data, indent=2, ensure_ascii=False) + "\n"}
    versions = {entry["language"]: entry["version"] for entry in data["languages"]}
    source_versions = {entry["language"]: entry["sourceVersion"] for entry in data["languages"]}
    for prefix in ("", "zh-CN/"):
        page = ROOT / "docs" / prefix / "getting-started/coding-agents.md"
        sections = page.read_text(encoding="utf-8").split("\n## ", 2)
        sections[1] = re.sub(
            r"^(\| ([^|]+) \| `[^`]+` \| )`[^`]+`( \| )`[^`]+`( \|[^\n]*)$",
            lambda match: (
                match[1] + f"`{versions[match[2]]}`" + match[3] + f"`{source_versions[match[2]]}`" + match[4]
                if match[2] in versions else match[0]
            ),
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
