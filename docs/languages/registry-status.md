# Registry Publication Status

Public audit: 2026-11-29. The versioned registry URLs below record published
availability, not acceptance of package descriptions or consumer installation.
Current-state reconciliation: 2026-12-01 from existing records, not a new live audit.
Go `v2.13.0` is the reference release dated 2026-11-29 in the release docs and
published as a GitHub release. Unchanged pending rows retain their earlier
evidence.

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

Go `2.13.0`, Python `0.12.0`, TypeScript `0.11.0`, Java `0.13.0`, Rust
`0.12.0`, and Haskell `0.10.0` are released source tags with published registry
artifacts. Haskell's path-policy `IO` migration is part of this release; see each
implementation's changelog.

MATLAB and Octave source tags `matlab/v0.10.0` and `octave/v0.10.0` are
published. File Exchange records `0.10.0` (2026-12-01); Octave Packages remains `0.9.0`.
Runtime verification uses GNU Octave only, not native MATLAB.

## Tutorials, candidate scenarios, and reference applications

- [Tutorial plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/): delivery standards and the reference-application portfolio.
- [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/): candidate business goals and their existing related slices.
- [Unified Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/): cross-language tutorials, examples, and application paths.
- [Reference application portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio): planned and existing full host integrations.
- Per-language `REGISTRY.md` entries link their `Tutorial/` and `application/` source directories.

## Published Versions

This is the **Language Release Index** for registry versions. For independent
source tags and capability declarations, use the [implementation directory](index.md).
GitHub Latest represents the Go Reference Core only, not the last language package published.

| Language | Registry | Version | Address | Status |
| --- | --- | --- | --- | --- |
| Go | Go module proxy / pkg.go.dev | `v2.13.0` | https://pkg.go.dev/github.com/axisvela/praxo-core/v2@v2.13.0 | published; source tag v2.13.0 |
| Python | PyPI | `0.13.0` | https://pypi.org/project/praxo-core/0.13.0/ | published 2026-11-29; rendered-page re-audit pending |
| TypeScript | npm | `0.12.0` | https://www.npmjs.com/package/@axisvela/praxo-core/v/0.12.0 | published 2026-11-29; latest; rendered-page re-audit pending |
| Java | Maven Central | `0.14.0` | https://repo1.maven.org/maven2/com/axisvela/praxo-core/0.14.0/ | published 2026-11-29; SCM tag `java/v0.14.0` |
| Rust | crates.io | `0.13.0` | https://crates.io/crates/praxo-core/0.13.0 | published 2026-11-29 |
| C# | NuGet | `0.13.0` | https://www.nuget.org/packages/Praxo.Core/0.13.0 | published 2026-11-29; source tag `csharp/v0.13.0` |
| C | xmake | `0.16.0` | https://packages.xmake.io/packages/praxo-core | published on xmake; source tag `c/v0.15.0`; vcpkg and Conan pending |
| C++ | xmake | `0.12.0` | https://packages.xmake.io/packages/praxo-core-cpp | published on xmake; source tag `cpp/v0.11.0`; vcpkg and Conan pending |
| Elixir | Hex / HexDocs | `0.12.0` | https://hex.pm/packages/praxo_core/0.12.0; https://praxo-core.hexdocs.pm/0.12.0/ | published; README reordered with tutorials, reference-application status, and community |
| Erlang | Hex | `0.11.0` | https://hex.pm/packages/praxo_core_erlang/0.11.0 | published; README includes scenario tutorials, reference-application status, and community |
| Ruby | RubyGems | `0.12.0` | https://rubygems.org/gems/praxo-core/versions/0.12.0 | published 2026-11-29; source tag `ruby/v0.12.0` |
| Lua | LuaRocks | `0.10.0-1` | https://luarocks.org/modules/hanhhuiwen/praxo-core/0.10.0-1 | published; split repository `v0.9.1` tagged |
| PHP | Packagist | `0.13.0` | https://packagist.org/packages/axisvela/praxo-core#v0.13.0 | published; split tag `v0.11.0` pushed; indexing pending |
| Dart | pub.dev | `0.10.0` | https://pub.dev/packages/praxo_core/versions/0.10.0 | published; public API has dartdoc coverage |
| D | DUB | `0.10.0` | https://code.dlang.org/packages/praxo-core/versions/0.10.0 | published; source tag `d/v0.10.0`; DMD plugin-process tests pass |
| Swift | SPM / Swift Package Index | `0.11.0` | https://swiftpackageindex.com/axisvela/praxo-core-swift | SPM split tag `0.11.0` published; last recorded SPI index `0.9.0`; re-indexing pending; consumer smoke not recorded |
| MATLAB | MATLAB File Exchange | `0.10.0` | https://www.mathworks.com/matlabcentral/fileexchange/185166-praxo-core | published 2026-12-01; source tag `matlab/v0.10.0`; citation `0.10.0`; MATLAB compatibility unverified |
| Octave | Octave Packages | `0.9.0` | https://gnu-octave.github.io/packages/praxo-core/ | indexed 2026-11-26; source tag `octave/v0.10.0`; consumer install smoke not recorded |
| PowerShell Core | PowerShell Gallery | `0.11.3` | https://www.powershellgallery.com/packages/praxo-core-ps/0.11.3 | published 0.11.3 |
| PowerShell Bridge | PowerShell Gallery | `0.1.0` | https://www.powershellgallery.com/packages/praxo-core-ps-br/0.1.0 | published |
| Perl | CPAN | `0.9.0` | https://metacpan.org/dist/Praxo-Core | published; README.pod includes examples, tutorials, reference-application status, and community |
| Haskell | Hackage | `0.11.0` | https://hackage.haskell.org/package/praxo-core-0.11.0 | published 2026-11-29; source tag `haskell/v0.11.0` |
| R | r-universe | `0.14.0` | https://axisvela.r-universe.dev/praxocore | actual build HEAD `9b417e3`; checks have warnings, not all clean; CRAN not published |
| Nim | nim-lang/packages (Nimble) | `unversioned` | https://github.com/axisvela/praxo-core-nim | split repository `v0.9.0` tagged; nimpkgs recrawl pending |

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
| Julia | Julia General Registry | not registered | https://github.com/JuliaRegistries/General/pull/178224 | mirror tag `0.10.0`; General PR pending review |
| V | VPM | unverified | https://github.com/axisvela/praxo-core-v | registry availability unverified; split repo `0.8.0` tagged; VPM submission pending |
| Delphi / Free Pascal | OPM / GitHub release | `0.9.0` | https://github.com/axisvela/praxo-core/releases/tag/delphi%2Fv0.9.0 | 0.9.0 OPM assets published; OPM listing pending |

## Source-only or not published to a registry

| Language | Source tag | Registry state |
| --- | --- | --- |
| Fortran | `fortran/v0.14.0` | fpm registry upstream paused |
| COBOL | `cobol/v0.10.0` | no mainstream registry |
| OCaml | `ocaml/v0.12.0` | not published to opam; replacement submission pending; split source aligned to `0.11.1` and validated locally; see [publication status](https://github.com/axisvela/praxo-core/blob/main/language/ocaml/PUBLISHING.md) |
| Objective-C | `objc/v0.9.0` | CocoaPods publication deferred; requires macOS/Xcode and a Trunk token |
| Zig | `zig/v0.10.0` | no central registry |
| Tcl / Lisp / Prolog | `tcl/v0.1.0`, `lisp/v0.1.0`, `prolog/v0.1.1` | bridge packages; registry publication pending |

Use the [support policy](support.md) for maturity, behavior evidence, and
consumer-smoke distinctions. Package-registry availability is not evidence of production
readiness.

## Download Metrics

Historical registry download snapshots and the long-form series are maintained in
[`data/registry-downloads`](https://github.com/axisvela/praxo-core/blob/main/data/registry-downloads/summary.md).
These counts are registry activity, not adoption evidence; missing values are
not zero.
