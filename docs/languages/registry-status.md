# Registry Publication Status

Public audit: 2026-11-29. The versioned registry URLs below record published
availability, not acceptance of package descriptions or consumer installation.
Current-state reconciliation: 2026-12-27. Twenty-seven current Core source tags were checked on origin; four new Go/Python/TypeScript/Java tags and twelve Bridge/Sample tags are staged in source metadata and not created. Registry rows retain their individually recorded publication evidence, including the 2026-12-25 API/page checks and later 2026-12-26/27 updates in [Support](support.md); this is not a full live registry-page or consumer-install audit.
Go `v2.24.0` is the last published root/module release (verified on 2026-12-24); current source is staged at `2.25.0`.
Unchanged pending rows retain their earlier evidence.

This page summarizes where each language implementation is published. Source
tags, package-registry versions, conformance, and production verification are
separate claims. A registry version does not imply full Go feature parity or
production readiness.

Registry pages are release snapshots. Their descriptions, keywords, and READMEs
may lag the source repository and the documentation site. See
[Registry Pages and Package Introductions](registry-pages.md) for the page
checklist and the current pilot-page audit.

Each language source directory also has a registry-facing `REGISTRY.md`,
`llms.txt`, and `llms.md`; the central list is
[language/REGISTRY-INDEX.md](https://github.com/axisvela/praxo-core/blob/main/language/REGISTRY-INDEX.md). These are source
entries, not evidence that a registry page has been refreshed.

Go `2.25.0`, Python `0.27.0`, TypeScript `0.27.0`, and Java `0.27.0` are staged
current source versions; their planned source tags (`go/v2.25.0`, `python/v0.27.0`,
`typescript/v0.27.0`, `java/v0.27.0`) are not created yet. Published packages
remain Go module proxy `v2.24.0`, PyPI `0.26.0` and npm `0.26.0`; Java Maven
Central remains at `0.20.0` (Maven Central 0.26.0 publication deferred).
Rust `0.26.0`, C# `0.24.0`, C `0.29.1`, PHP `0.26.0`, Ruby `0.25.0`, and Lua
`0.22.0-1` are batch-2 source versions bound to contract `0.4.0`; their source tags
are pushed, and live registry metadata confirms crates.io `0.26.0`, NuGet `0.24.0`,
RubyGems `0.25.0`, LuaRocks `0.22.0-1` and Packagist `0.26.0` (C xmake remains at
its recorded `0.16.0`). Haskell's path-policy `IO` migration is part of this release;
see each implementation's changelog.

All 31 released Core Framework Implementations are bound to `0.4.0` in current
source metadata: 27 source tags are pushed and 4 are staged for the public
capability expansion. The 12 Bridge/Sample snapshots are staged on new `0.4.0`
tags while their old `0.2.0` tags remain historical. Recorded published versions include Dart `0.21.0`, Elixir
`0.25.0`, Perl `0.21.0`, R `0.26.2`, Erlang `0.24.0`, PowerShell `0.20.0`,
Swift `0.23.0` and Haskell `0.22.1`. Julia remains unregistered on General;
MATLAB File Exchange stays at `0.10.0` and Octave Packages at `0.15.0`.
The tables below distinguish source tags from distribution versions.
Runtime verification for the shared MATLAB/Octave core uses GNU Octave 11.3.0
only, not native MATLAB. Binding does not establish every optional capability;
see [release binding coverage](../project/status/contract-status.md#release-binding-coverage).

## Tutorials, candidate scenarios, and reference applications

- [Tutorial plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/): delivery standards and the reference-application portfolio.
- [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/): candidate business goals and their existing related slices.
- [Unified Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/): cross-language tutorials, examples, and application paths.
- [Reference application portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio): planned and existing full host integrations.
- Per-language `REGISTRY.md` entries link their `Tutorial/` and `application/` source directories.

## Published Versions

This is the **Language Release Index** for registry versions. For independent
source tags and capability declarations, use the [implementation directory](index.md).
GitHub Latest represents the root praxo-core common-part release only, not the last language package published or a Go module release.

| Language | Registry | Version | Address | Status |
| --- | --- | --- | --- | --- |
| Go | Go module proxy / pkg.go.dev | `v2.24.0` | https://pkg.go.dev/github.com/axisvela/praxo-core-go/v2@v2.24.0 | published v2.24.0; source tag `go/v2.25.0` staged (not created); portable configuration |
| Python | PyPI | `0.26.0` | https://pypi.org/project/praxo-core/0.26.0/ | published 2026-12-24; source tag `python/v0.27.0` staged (not created) |
| TypeScript | npm | `0.26.0` | https://www.npmjs.com/package/@axisvela/praxo-core/v/0.26.0 | published 0.26.0; source tag `typescript/v0.27.0` staged (not created); portable configuration |
| Java | Maven Central | `0.20.0` | https://repo1.maven.org/maven2/com/axisvela/praxo-core/0.20.0/ | published 0.20.0; source tag `java/v0.27.0` staged (not created); Maven Central 0.26.0 deferred |
| Rust | crates.io | `0.26.0` | https://crates.io/crates/praxo-core/0.26.0 | published 0.26.0; source tag `rust/v0.26.0`; portable configuration |
| C# | NuGet | `0.24.0` | https://www.nuget.org/packages/Praxo.Core/0.24.0 | published 0.24.0; source tag `csharp/v0.24.0`; portable configuration; adapter `Praxo.Core.Kelivela` 0.1.0 |
| C | xmake | `0.16.0` | https://packages.xmake.io/packages/praxo-core | published on xmake; source tag `c/v0.29.1`; vcpkg and Conan pending |
| C++ | xmake | `0.12.0` | https://packages.xmake.io/packages/praxo-core-cpp | published on xmake 0.12.0; source tag `cpp/v0.24.1`; vcpkg and Conan pending; pushed source tag |
| Elixir | Hex / HexDocs | `0.25.0` | https://hex.pm/packages/praxo_core/0.25.0; https://praxo-core.hexdocs.pm/0.25.0/ | published 0.25.0; source tag `elixir/v0.25.0`; pushed source tag |
| Erlang | Hex | `0.24.0` | https://hex.pm/packages/praxo_core_erlang/0.24.0 | published 0.24.0; source tag `erlang/v0.24.0`; pushed source tag |
| Ruby | RubyGems | `0.25.0` | https://rubygems.org/gems/praxo-core/versions/0.25.0 | published 0.25.0; source tag `ruby/v0.25.0` |
| Lua | LuaRocks | `0.22.0-1` | https://luarocks.org/modules/hanhhuiwen/praxo-core/0.22.0-1 | published 0.22.0-1; source tag `lua/v0.22.0` |
| PHP | Packagist | `0.26.0` | https://packagist.org/packages/axisvela/praxo-core#v0.26.0 | published 0.26.0; source tag `php/v0.26.0`; portable configuration |
| Dart | pub.dev | `0.21.0` | https://pub.dev/packages/praxo_core/versions/0.21.0 | published 0.21.0; source tag `dart/v0.21.0`; public API has dartdoc coverage; pushed source tag |
| D | DUB | `0.21.0` | https://code.dlang.org/packages/praxo-core | published 0.21.0; source tag `d/v0.21.0`; DMD plugin-process tests pass; pushed source tag |
| Swift | SPM / Swift Package Index | `0.23.0` | https://swiftpackageindex.com/axisvela/praxo-core-swift | published 0.23.0; source tag `swift/v0.23.0`; consumer smoke not recorded; pushed source tag |
| MATLAB | MATLAB File Exchange | `0.10.0` | https://www.mathworks.com/matlabcentral/fileexchange/185166-praxo-core | published 2026-12-01; source tag `matlab/v0.22.0`; citation `0.10.0`; MATLAB compatibility unverified; pushed source tag |
| Octave | Octave Packages | `0.15.0` | https://gnu-octave.github.io/packages/praxo-core/ | indexed 2026-12-25 (package 0.15.0); source tag `octave/v0.22.0`; 0.21.0 package PR #913 open; consumer install smoke not recorded; pushed source tag |
| PowerShell Core | PowerShell Gallery | `0.20.0` | https://www.powershellgallery.com/packages/praxo-core-ps/0.20.0 | published 0.20.0; source tag `powershell/v0.20.0`; published payload verified against the validated artifact; pushed source tag |
| PowerShell Bridge | PowerShell Gallery | `0.1.0` | https://www.powershellgallery.com/packages/praxo-core-ps-br/0.1.0 | published |
| Perl | CPAN | `0.21.0` | https://metacpan.org/release/HANHUIWEN/Praxo-Core-0.21.0 | published 0.21.0 on CPAN; source tag `perl/v0.21.0`; portable configuration; pushed source tag |
| Haskell | Hackage | `0.22.1` | https://hackage.haskell.org/package/praxo-core-0.22.1 | published 0.22.1; source tag `haskell/v0.22.1`; portable configuration library; pushed source tag |
| R | r-universe | `0.26.2` | https://axisvela.r-universe.dev/praxocore | published 0.26.2 on r-universe (source and all platform binaries published); source tag `r/v0.26.2`; CRAN not published; pushed source tag |
| Nim | nim-lang/packages (Nimble) | `unversioned` | https://github.com/axisvela/praxo-core-nim | split repository `v0.11.0` tagged; nimpkgs recrawl pending; source tag `nim/v0.21.0`; pushed source tag |

### PHP 0.10.1 Defect and 0.10.2 Correction (2026-11-28)

Packagist `axisvela/praxo-core==0.10.1` is broken: its split artifact omitted
`src/PluginProcessHost.php`, which `src/autoload.php` requires.
[CI 46030983730](https://github.com/axisvela/praxo-core/actions/runs/46030983730)
installed the package but failed at Composer autoload time. Do not use `0.10.1`.

`0.10.2` publishes the complete runtime payload from split commit `ff9d2fe`.
Packagist indexed `v0.10.2`, and a fresh external consumer installed that dist
without a path repository or local fallback. The consumer verified autoload,
plugin-host classes, allow with one effect, and deny with zero effects. The source
builder and isolated Composer checks pass 8 checks, alongside 166 native tests.

## Uploaded or awaiting indexing

| Language | Registry | Version | Address | Status |
| --- | --- | --- | --- | --- |
| Julia | Julia General Registry | not registered | https://github.com/axisvela/PraxoCore.jl/releases/tag/0.23.0 | source tag `julia/v0.23.0` (pushed); split tag `0.23.0` on PraxoCore.jl; General registration withdrawn after upstream review; mirror tag is not General availability |
| V | VPM | `0.11.0` | https://vpm.vlang.io/packages/axisvela.praxocore | published 0.11.0; source tag `v/v0.21.0`; split tag 0.21.0; VPM 0.21.0 index pending |
| Delphi / Free Pascal | OPM / GitHub release | `0.15.0` | https://github.com/axisvela/praxo-core/releases/tag/delphi%2Fv0.22.0 | published 0.15.0 on OPM (VersionAsString 0.15.0.0); 0.22.0 OPM zip/json on GitHub release; source tag `delphi/v0.22.0`; Lazarus IDE/widgetsets unverified; pushed source tag |

## Source-only or not published to a registry

| Language | Source tag | Registry state |
| --- | --- | --- |
| Fortran | `fortran/v0.23.0` | fpm registry upstream paused |
| COBOL | `cobol/v0.20.0` | no mainstream registry |
| OCaml | `ocaml/v0.23.0` | not published to opam; replacement submission pending; recorded split tag `v0.13.0`; see [publication status](https://github.com/axisvela/praxo-core/blob/main/language/ocaml/PUBLISHING.md) |
| Objective-C | `objc/v0.21.0` | CocoaPods publication deferred; requires macOS/Xcode and a Trunk token |
| Zig | `zig/v0.22.0` | no central registry |
| Tcl / Lisp / Prolog | `tcl/v0.1.0`, `lisp/v0.1.0`, `prolog/v0.1.1` | bridge packages; registry publication pending |

Use the [support policy](support.md) for maturity, behavior evidence, and
consumer-smoke distinctions. Package-registry availability is not evidence of production
readiness.

## Download Metrics

Historical registry download snapshots and the long-form series are maintained in
[`data/registry-downloads`](https://github.com/axisvela/praxo-core/blob/main/data/registry-downloads/summary.md).
These counts are registry activity, not adoption evidence; missing values are
not zero.
