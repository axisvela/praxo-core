# Registry Publication Status

Public audit: 2026-11-29. The versioned registry URLs below record published
availability, not acceptance of package descriptions or consumer installation.
Current-state reconciliation: 2026-12-30. All 31 original minor Core source tags, C patch `c/v0.30.1` and Objective-C patch `objc/v0.22.1` are pushed. Go `v2.26.0`, PyPI `0.28.0` and npm `0.28.0` passed published-package consumer checks. Java `java/v0.28.0` has JAR/Release assets only; Maven Central remains `0.20.0`. Registry rows retain their individually recorded evidence; this is not a full live registry-page or consumer-install audit.
Go `v2.26.0` is the latest published module release; source tag `go/v2.27.0` are staged in source metadata and not created.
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

Current source versions for the 30 active Core implementations are recorded in
`language/registry-metadata.json`; their 30 new minor source tags are staged in
source metadata and not created. The prior Core source tags remain pushed.
Published packages remain at their recorded registry versions: Go module proxy
`v2.26.0`, PyPI `0.28.0` and npm `0.28.0`, crates.io `0.27.0`, NuGet `0.25.0`,
RubyGems `0.26.0`, LuaRocks `0.23.0-1`, Packagist `0.27.0`, and C xmake `0.16.0`;
Java Maven Central remains at `0.20.0` with `java/v0.28.0` JAR/Release assets only.
COBOL remains on source `0.21.0` bound to contract `0.4.0`. See each
implementation's changelog and the tables below for per-language source and
registry versions.

All 30 released Core Framework Implementations are bound to `0.5.0` in current
source metadata: all 30 new minor Core source tags are staged in source metadata and not created,
while the prior Core tags remain historical bindings. COBOL remains bound to supported `0.4.0`. The 12
Bridge/Sample snapshots carry `0.4.0` tags while their old `0.2.0` tags remain
historical. Recorded published versions include Dart `0.22.0`, Elixir `0.26.0`,
Perl `0.22.0`, R `0.27.0`, Erlang `0.25.0`, PowerShell `0.21.0`, Swift `0.23.0`
and Haskell `0.23.0`. Julia remains unregistered on General; MATLAB File Exchange
stays at `0.10.0` and Octave Packages at `0.15.0`. The tables below distinguish
source tags from distribution versions. Runtime verification for the shared
MATLAB/Octave core uses GNU Octave 11.3.0 only, not native MATLAB. Binding does not
establish every optional capability; see
[release binding coverage](../project/status/contract-status.md#release-binding-coverage).

## Tutorials, candidate scenarios, and reference applications

- [Tutorial plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/): delivery standards and the reference-application portfolio.
- [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/): candidate business goals and their existing related slices.
- [Unified Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/): cross-language tutorials, examples, and application paths.
- [Reference application portfolio](../project/status/delivery-history.md#reference-application-portfolio): planned and existing full host integrations.
- Per-language `REGISTRY.md` entries link their `Tutorial/` and `application/` source directories.

## Published Versions

This is the **Language Release Index** for registry versions. For independent
source tags and capability declarations, use the [implementation directory](index.md).
GitHub Latest represents the root praxo-core common-part release only, not the last language package published or a Go module release.

| Language | Registry | Version | Address | Status |
| --- | --- | --- | --- | --- |
| Go | Go module proxy / pkg.go.dev | `v2.26.0` | https://pkg.go.dev/github.com/axisvela/praxo-core-go/v2@v2.26.0 | published v2.26.0; source tag `go/v2.27.0` staged in source metadata and not created; module download and unchanged-consumer upgrade verified 2026-12-30 |
| Python | PyPI | `0.28.0` | https://pypi.org/project/praxo-core/0.28.0/ | published 0.28.0; current source tag `python/v0.29.0` staged in source metadata and not created; installed wheel allow/deny and conformance verified 2026-12-30 |
| TypeScript | npm | `0.28.0` | https://www.npmjs.com/package/@axisvela/praxo-core/v/0.28.0 | published 0.28.0 after staged approval; current source tag `typescript/v0.29.0` staged in source metadata and not created; registry tarball digest and consumer verified |
| Java | Maven Central | `0.20.0` | https://repo1.maven.org/maven2/com/axisvela/praxo-core/0.20.0/ | current source tag `java/v0.29.0` staged in source metadata and not created; prior 0.28.0 JAR Release built; no Maven Central publication |
| Rust | crates.io | `0.27.0` | https://crates.io/crates/praxo-core/0.27.0 | published 0.27.0; current source tag `rust/v0.28.0` staged in source metadata and not created; registry presence verified |
| C# | NuGet | `0.25.0` | https://www.nuget.org/packages/Praxo.Core/0.25.0 | published 0.25.0; current source tag `csharp/v0.26.1` staged in source metadata and not created; adapter `Praxo.Core.Kelivela` remains independently versioned |
| C | xmake | `0.16.0` | https://packages.xmake.io/packages/praxo-core | published on xmake; current source tag `c/v0.31.0` staged in source metadata and not created; prior source tag and Release `c/v0.30.1` published with macOS source-test portability correction; `c/v0.30.0` remains immutable; vcpkg and Conan pending |
| C++ | xmake | `0.12.0` | https://packages.xmake.io/packages/praxo-core-cpp | published on xmake 0.12.0; current source tag `cpp/v0.26.0` staged in source metadata and not created; vcpkg and Conan pending |
| Elixir | Hex / HexDocs | `0.26.0` | https://hex.pm/packages/praxo_core/0.26.0; https://praxo-core.hexdocs.pm/0.26.0/ | published 0.26.0; current source tag `elixir/v0.27.1` staged in source metadata and not created; registry presence verified |
| Erlang | Hex | `0.25.0` | https://hex.pm/packages/praxo_core_erlang/0.25.0 | published 0.25.0; current source tag `erlang/v0.26.0` staged in source metadata and not created; registry presence verified |
| Ruby | RubyGems | `0.26.0` | https://rubygems.org/gems/praxo-core/versions/0.26.0 | published 0.26.0; current source tag `ruby/v0.27.0` staged in source metadata and not created |
| Lua | LuaRocks | `0.23.0-1` | https://luarocks.org/modules/hanhhuiwen/praxo-core/0.23.0-1 | published 0.23.0-1; current source tag `lua/v0.24.1` staged in source metadata and not created |
| PHP | Packagist | `0.27.0` | https://packagist.org/packages/axisvela/praxo-core#v0.27.0 | published 0.27.0; current source tag `php/v0.28.0` staged in source metadata and not created; Packagist API source/dist commit matches PHP mirror commit `fe93bff14e3e` |
| Dart | pub.dev | `0.22.0` | https://pub.dev/packages/praxo_core/versions/0.22.0 | published 0.22.0; current source tag `dart/v0.23.1` staged in source metadata and not created; public API has dartdoc coverage |
| D | DUB | `0.21.0` | https://code.dlang.org/packages/praxo-core | recorded registry 0.21.0; current source tag `d/v0.23.0` staged in source metadata and not created; prior source and split tags `d/v0.22.0` / `v0.22.0` pushed; DMD plugin-process tests pass |
| Swift | SPM / Swift Package Index | `0.23.0` | https://swiftpackageindex.com/axisvela/praxo-core-swift | recorded index 0.23.0; current source tag `swift/v0.25.0` staged in source metadata and not created; prior source and split tags `swift/v0.24.0` / `v0.24.0` pushed; consumer smoke not recorded |
| MATLAB | MATLAB File Exchange | `0.10.0` | https://www.mathworks.com/matlabcentral/fileexchange/185166-praxo-core | published 2026-12-01; current source tag `matlab/v0.24.0` staged in source metadata and not created; prior `matlab/v0.23.0` pushed; citation `0.10.0`; MATLAB compatibility unverified |
| Octave | Octave Packages | `0.15.0` | https://gnu-octave.github.io/packages/praxo-core/ | indexed 2026-12-25 (package 0.15.0); current source tag `octave/v0.24.0` staged in source metadata and not created; prior `octave/v0.23.0` pushed; 0.21.0 package PR #913 open; consumer install smoke not recorded |
| PowerShell Core | PowerShell Gallery | `0.21.0` | https://www.powershellgallery.com/packages/praxo-core-ps/0.21.0 | published 0.21.0 (user-verified package page and completed Publish-Module workflow); current source tag `powershell/v0.22.0` staged in source metadata and not created; local Save-Module endpoint check could not resolve source |
| PowerShell Bridge | PowerShell Gallery | `0.1.0` | https://www.powershellgallery.com/packages/praxo-core-ps-br/0.1.0 | published |
| Perl | CPAN | `0.22.0` | https://metacpan.org/release/HANHUIWEN/Praxo-Core-0.22.0 | published 0.22.0; current source tag `perl/v0.23.1` staged in source metadata and not created; MetaCPAN release metadata verified |
| Haskell | Hackage | `0.23.0` | https://hackage.haskell.org/package/praxo-core-0.23.0 | published 0.23.0; current source tag `haskell/v0.24.0` staged in source metadata and not created; versioned Cabal metadata verified |
| R | r-universe | `0.27.0` | https://axisvela.r-universe.dev/praxocore | published 0.27.0 on r-universe (source and all platform binaries published, verified online 2026-12-28); current source tag `r/v0.28.1` staged in source metadata and not created; CRAN not published |
| Nim | nim-lang/packages (Nimble) | `unversioned` | https://github.com/axisvela/praxo-core-nim | split repository `v0.22.0` tagged; nimpkgs recrawl pending; current source tag `nim/v0.23.0` staged in source metadata and not created |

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
| Julia | Julia General Registry | not registered | https://github.com/axisvela/PraxoCore.jl/releases/tag/0.24.0 | current source tag `julia/v0.25.0` staged in source metadata and not created; prior current source tag `julia/v0.25.0` staged in source metadata and not created; prior `julia/v0.24.0` and split tag `0.24.0` published; downloaded tag archive passed instantiate, conformance and native suites on 2026-12-30; General remains unavailable |
| V | VPM | `0.11.0` | https://vpm.vlang.io/packages/axisvela.praxocore | recorded registry 0.11.0; current source tag `v/v0.23.0` staged in source metadata and not created; prior current source tag `v/v0.23.0` staged in source metadata and not created; prior `v/v0.22.0` and split tag `v0.22.0` pushed; VPM index not reverified |
| Delphi / Free Pascal | OPM / GitHub release | `0.15.0` | https://github.com/axisvela/praxo-core/releases/tag/delphi%2Fv0.23.0 | OPM 0.15.0 (VersionAsString 0.15.0.0); current source tag `delphi/v0.24.0` staged in source metadata and not created; prior source tag and Release `delphi/v0.23.0` published; not a new OPM or DPM publication; Lazarus IDE/widgetsets unverified |

## Source-only or not published to a registry

| Language | Source tag | Registry state |
| --- | --- | --- |
| Fortran | `fortran/v0.25.0` (staged in source metadata and not created) | fpm registry upstream paused |
| COBOL | `cobol/v0.21.0` | no mainstream registry |
| OCaml | `ocaml/v0.25.0` | current source tag `ocaml/v0.25.0` staged in source metadata and not created; prior current source tag `ocaml/v0.25.0` staged in source metadata and not created; prior `ocaml/v0.24.0` and split tag `v0.24.0` published; downloaded tag archive matches all 140 generated files; canonical package CI passed opam install on 4.14.2 and 5.5.0; opam not published |
| Objective-C | `objc/v0.23.0` (staged in source metadata and not created; prior source Release and mirror `v0.22.1` published) | tagged pod lint passed (run `52714175408`); `objc/v0.22.0` kept immutable; CocoaPods Trunk retired as a release target (no maintainer macOS/iOS release environment) |
| Zig | `zig/v0.24.0` (staged in source metadata and not created) | no central registry |
| Tcl / Lisp / Prolog | `tcl/v0.2.0`, `lisp/v0.2.0`, `prolog/v0.2.0` | bridge source tags; packages for the historical `0.1.x` tags (`tcl/v0.1.0`, `lisp/v0.1.0`, `prolog/v0.1.1`) were not published to package registries, and the current `0.2.0` snapshots likewise have no separate registry package |

Use the [support policy](support.md) for maturity, behavior evidence, and
consumer-smoke distinctions. Package-registry availability is not evidence of production
readiness.

## Download Metrics

Historical registry download snapshots and the long-form series are maintained in
[`data/registry-downloads`](https://github.com/axisvela/praxo-core/blob/main/data/registry-downloads/summary.md).
These counts are registry activity, not adoption evidence; missing values are
not zero.
