# Registry Publication Status

**Current-state reconciliation: 2027-01-01.** This reconciliation does not rerun
installation or production acceptance for every registry version.
2026-11-29 is the historical public audit date, not the latest verification date
for every entry; individual rows retain their own evidence dates and limits.

- **Source and contract:** Of 31 released Core Framework Implementations, 30 current source versions bind `0.5.0`; COBOL remains on supported `0.4.0`. The 12 Bridge/Sample snapshots bind `0.4.0`. Current source tags are pushed, not proof that every registry is updated.
- **Distribution versions:** The per-language tables below are the publication/index version list; no duplicate version inventory is maintained in this introduction. Source versions are in `language/registry-metadata.json` and the [language matrix](matrix.md).
- **Separate checks:** Canonical source tags, mirror/split default branches, distribution-repository tags, GitHub Releases, registry indexing, isolated consumer installation and production acceptance are distinct states, not substitutes for one another.
- **Distribution reconciliation:** Current tags and GitHub Releases are present for all 31 Core distribution repositories; the nine independently generated publication-source splits were refreshed through canonical builders. The five Sample mirrors retain their tag-only release policy. This does not refresh every registry index or consumer result.
- **Verification limits:** Contract binding does not establish full Go feature parity or every optional capability. The shared MATLAB/Octave core has GNU Octave 11.3.0 runtime evidence only; native MATLAB is unverified. See [release binding coverage](../project/status/contract-status.md#release-binding-coverage).

Registry descriptions, keywords and READMEs can lag source; page acceptance is
tracked in [Registry Pages and Package Introductions](registry-pages.md).
Per-language `REGISTRY.md`, `llms.txt` and `llms.md` entries are collected in
[language/REGISTRY-INDEX.md](https://github.com/axisvela/praxo-core/blob/main/language/REGISTRY-INDEX.md);
they do not prove that registry pages have refreshed.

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
| Go | Go module proxy / pkg.go.dev | `v2.27.0` | https://pkg.go.dev/github.com/axisvela/praxo-core-go/v2@v2.27.0 | source tag `go/v2.27.0` and module tag `v2.27.0` with GitHub Releases; proxy metadata and isolated module consumer verified 2027-01-01 (9 allow/deny and governed checks, vet/build/run, no replace); prior upgrade evidence remains version-scoped |
| Python | PyPI | `0.29.0` | https://pypi.org/project/praxo-core/0.29.0/ | published 0.29.0; current source tag `python/v0.29.0` pushed; PyPI version metadata verified 2027-01-01; prior 0.28.0 wheel and consumer evidence retained |
| TypeScript | npm | `0.29.0` | https://www.npmjs.com/package/@axisvela/praxo-core/v/0.29.0 | published 0.29.0 after staged approval; current source tag `typescript/v0.29.0` pushed; npm version metadata verified 2027-01-01; prior 0.28.0 tarball and consumer evidence retained |
| Java | Maven Central | `0.29.0` | https://repo1.maven.org/maven2/com/axisvela/praxo-core/0.29.0/ | published 0.29.0 on Maven Central (verified 2027-01-01); current source tag `java/v0.29.0` pushed and JAR Release built; prior 0.20.0 evidence retained |
| Rust | crates.io | `0.28.0` | https://crates.io/crates/praxo-core/0.28.0 | published 0.28.0; current source tag `rust/v0.28.0` pushed; crates.io metadata verified 2027-01-01 |
| C# | NuGet | `0.26.1` | https://www.nuget.org/packages/Praxo.Core/0.26.1 | published 0.26.1 (package metadata verified 2027-01-01); current source tag `csharp/v0.26.1` pushed; adapter `Praxo.Core.Kelivela` remains independently versioned |
| C | xmake | `0.16.0` | https://packages.xmake.io/packages/praxo-core | published on xmake; current source tag `c/v0.31.0` pushed with GitHub Release; prior source tag and Release `c/v0.30.1` published; `c/v0.30.0` remains immutable; vcpkg and Conan pending |
| C++ | xmake | `0.12.0` | https://packages.xmake.io/packages/praxo-core-cpp | published on xmake 0.12.0; current source tag `cpp/v0.26.0` pushed with GitHub Release; vcpkg and Conan pending |
| Elixir | Hex / HexDocs | `0.27.1` | https://hex.pm/packages/praxo_core/0.27.1; https://praxo-core.hexdocs.pm/0.27.1/ | published 0.27.1; current source tag `elixir/v0.27.1` pushed; registry presence verified 2027-01-01 |
| Erlang | Hex | `0.26.0` | https://hex.pm/packages/praxo_core_erlang/0.26.0 | published 0.26.0; current source tag `erlang/v0.26.0` pushed; registry presence verified 2027-01-01 |
| Ruby | RubyGems | `0.27.0` | https://rubygems.org/gems/praxo-core/versions/0.27.0 | published 0.27.0; current source tag `ruby/v0.27.0` pushed; registry presence verified 2027-01-01 |
| Lua | LuaRocks | `0.24.1-1` | https://luarocks.org/modules/hanhhuiwen/praxo-core/0.24.1-1 | published 0.24.1-1; current source tag `lua/v0.24.1` pushed; hosted rockspec verified 2027-01-01 |
| PHP | Packagist | `0.28.0` | https://packagist.org/packages/axisvela/praxo-core#v0.28.0 | source `php/v0.28.0` and split `v0.28.0` have GitHub Releases; Packagist API and rendered metadata list `v0.28.0` at split commit `4666a35bab73` (211 generated files) verified 2027-01-01; isolated Packagist Composer install of `0.28.0` without path repository/local fallback passed consumer allow/deny tests, autoload and `PluginProcessHost.php` checks |
| Dart | pub.dev | `0.23.1` | https://pub.dev/packages/praxo_core/versions/0.23.1 | published 0.23.1; current source tag `dart/v0.23.1` pushed; pub.dev metadata verified 2027-01-01; public API has dartdoc coverage |
| D | DUB | `0.21.0` | https://code.dlang.org/packages/praxo-core | recorded registry 0.21.0; current source `d/v0.23.0` and split `v0.23.0` have GitHub Releases; current split payload verified 2027-01-01; DUB index not refreshed by this check |
| Swift | SPM / Swift Package Index | `0.23.0` | https://swiftpackageindex.com/axisvela/praxo-core-swift | recorded index 0.23.0; current source `swift/v0.25.0` and split `v0.25.0` have GitHub Releases; current split payload verified 2027-01-01; SPI index and consumer smoke not reverified |
| MATLAB | MATLAB File Exchange | `0.10.0` | https://www.mathworks.com/matlabcentral/fileexchange/185166-praxo-core | published 2026-12-01; current source tag `matlab/v0.24.0` pushed with GitHub Release; prior `matlab/v0.23.0` pushed; citation `0.10.0`; MATLAB compatibility unverified |
| Octave | Octave Packages | `0.15.0` | https://gnu-octave.github.io/packages/praxo-core/ | indexed 2026-12-25 (package 0.15.0); current source tag `octave/v0.24.0` pushed with GitHub Release; prior `octave/v0.23.0` pushed; 0.21.0 package PR #913 open; consumer install smoke not recorded |
| PowerShell Core | PowerShell Gallery | `0.22.0` | https://www.powershellgallery.com/packages/praxo-core-ps/0.22.0 | published 0.22.0 (Publish-Module workflow passed 2027-01-01; local Gallery endpoint check unavailable); current source tag `powershell/v0.22.0` pushed |
| PowerShell Bridge | PowerShell Gallery | `0.1.0` | https://www.powershellgallery.com/packages/praxo-core-ps-br/0.1.0 | published |
| Perl | CPAN | `0.23.1` | https://metacpan.org/release/HANHUIWEN/Praxo-Core-0.23.1 | published 0.23.1; current source tag `perl/v0.23.1` pushed; MetaCPAN release page available 2027-01-01 (API index lag observed) |
| Haskell | Hackage | `0.24.0` | https://hackage.haskell.org/package/praxo-core-0.24.0 | published 0.24.0; current source tag `haskell/v0.24.0` pushed; Hackage metadata verified 2027-01-01 |
| R | r-universe | `0.28.1` | https://axisvela.r-universe.dev/praxocore | source PACKAGES and Linux/macOS/Windows/Wasm 0.28.1 artifacts verified 2027-01-01 in run `53132078821`; source/Wasm checks OK, other platform checks WARNING (not warning-free acceptance); source `r/v0.28.1` and mirror `v0.28.1` have GitHub Releases; CRAN not published |
| Nim | nim-lang/packages (Nimble) | `unversioned` | https://github.com/axisvela/praxo-core-nim | source `nim/v0.23.0` and split `v0.23.0` have GitHub Releases; current split payload verified 2027-01-01; nimpkgs recrawl pending |

### PHP 0.10.1 Defect and 0.10.2 Correction (2026-11-28)

Historical compatibility note: do not use PHP `0.10.1`, which omitted a runtime
file; `0.10.2` corrected it. Details and version-scoped acceptance evidence remain
in the [PHP publication record](https://github.com/axisvela/praxo-core/blob/main/language/php/PUBLISHING.md#published-defect).
Use the table above for current publication status, not this historical record.

## Uploaded or awaiting indexing

| Language | Registry | Version | Address | Status |
| --- | --- | --- | --- | --- |
| Julia | Julia General Registry | not registered | https://github.com/axisvela/PraxoCore.jl/releases/tag/0.25.0 | source `julia/v0.25.0` and split `0.25.0` have GitHub Releases; current split payload verified 2027-01-01; the 2026-12-30 archive/runtime evidence remains scoped to 0.24.0; General remains unavailable |
| V | VPM | `0.11.0` | https://vpm.vlang.io/packages/axisvela.praxocore | recorded registry 0.11.0; source `v/v0.23.0` and split `v0.23.0` have GitHub Releases; current split payload verified 2027-01-01; VPM index not reverified |
| Delphi / Free Pascal | OPM / GitHub release | `0.15.0` | https://github.com/axisvela/praxo-core/releases/tag/delphi%2Fv0.23.0 | OPM 0.15.0 (VersionAsString 0.15.0.0); current source tag `delphi/v0.24.0` pushed with GitHub Release; prior source tag and Release `delphi/v0.23.0` published; not a new OPM or DPM publication; Lazarus IDE/widgetsets unverified |

## Source-only or not published to a registry

| Language | Source tag | Registry state |
| --- | --- | --- |
| Fortran | `fortran/v0.25.0` | source tag pushed with GitHub Release; fpm registry upstream paused |
| COBOL | `cobol/v0.21.0` | no mainstream registry |
| OCaml | `ocaml/v0.25.0` | source `ocaml/v0.25.0` and split `v0.25.0` have GitHub Releases; split commit `70028bb5dfcf` matches 162 generated files including correlation and optional OTLP; canonical standalone package passed Dune/opam and consumer CI on 4.14.2 and 5.5.0 in `53135516899`; opam not published |
| Objective-C | `objc/v0.23.0` | current source tag `objc/v0.23.0` and mirror tag `v0.23.0` have GitHub Releases; tagged pod lint passed (run `53099975457`); `objc/v0.22.0` kept immutable; CocoaPods Trunk remains retired as a release target |
| Zig | `zig/v0.24.0` | current source tag `zig/v0.24.0` pushed with GitHub Release; no central registry |
| Tcl / Lisp / Prolog | `tcl/v0.2.0`, `lisp/v0.2.0`, `prolog/v0.2.0` | bridge source tags; packages for the historical `0.1.x` tags (`tcl/v0.1.0`, `lisp/v0.1.0`, `prolog/v0.1.1`) were not published to package registries, and the current `0.2.0` snapshots likewise have no separate registry package |

Use the [support policy](support.md) for maturity, behavior evidence, and
consumer-smoke distinctions. Package-registry availability is not evidence of production
readiness.

## Download Metrics

Historical registry download snapshots and the long-form series are maintained in
[`data/registry-downloads`](https://github.com/axisvela/praxo-core/blob/main/data/registry-downloads/summary.md).
These counts are registry activity, not adoption evidence; missing values are
not zero.
