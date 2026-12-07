# Language Implementation Support

Go is the reference implementation. The normative contract, implementation
scope, source tags, and CI coverage are recorded in the
[language support matrix](https://github.com/axisvela/praxo-core/blob/main/spec/languages.md).

## Framework Target

The default target for every independently implemented language is a native
Framework implementation of the shared core contract. Wire is an intermediate
stage, not a permanent product category. A language remains wire-only as its
final scope only when documented language or runtime technical limitations
prevent a complete Framework implementation.

An unavailable toolchain, unfinished work, low demand, or an unassigned
maintainer is not evidence that a language cannot support Framework behavior.
Consumer and maintenance gates control when work starts, not the final target.
The target does not imply current availability, a delivery date, every optional
Go integration, or production readiness.

## Current Stages and Delivery Forms

| Type | Meaning |
| --- | --- |
| Framework (`Core`) | Native framework behavior within the declared public scope, with shared behavior vectors |
| Wire | An intermediate implementation of serialization and declared wire surfaces, progressing toward Framework |
| Bridge | A client of the maintained runtime through a process or HTTP boundary |
| Sample | Usage of an existing language implementation, not another independent runtime |

Implementation type is not a stability rating or a promise of every Go feature.
C exposes both wire-level JSON primitives and a public Core API.
Read each implementation's current public API and limitations before adopting it.
Bridge and Sample describe how users access a runtime, not proof that their
languages are incapable of Framework support. Shared-runtime languages can
reuse the host Framework rather than duplicate its agent loop. Sample-only
implementations such as Kotlin, VB.NET, and Scala remain in the monorepo as
examples over their host Core; they do not need an independent repository or
package unless promoted to a separately versioned Core.

## Behavior Evidence

All independently implemented Core SDKs in the current wired set are expected to
cover the same declared agent behavior. There is no public capability tier.
Contract delivery form (`Core`, `Wire`, `Bridge`, `Sample`) is separate from
behavior evidence.

- The wired set is the language set whose tests run in the Behavior Lab.
- Scenario-isolated evidence: a named test per scenario. The strict lab gate
  applies to Go, Python, TypeScript, and Java.
- Native-suite evidence: the full native suite covers the scenarios, but a
  failure is not isolated to one scenario. The matrix records the evidence type
  per cell.
- All sixteen wired languages cover all twenty scenarios in the source.
  Parallel tools for COBOL, Lua, PHP, and Fortran delegate concurrency to
  caller-provided batch callbacks.
- An unsupported cell is a recorded gap, not a failure or a pass.

See the [Behavior Lab matrix](behavior-lab-matrix.md) for every cell and
evidence type. Contract maturity does not imply full behavior parity.

## Support Model

All released Core implementations follow the same best-effort maintenance
policy. There is no response-time SLA, full Go feature parity, or guarantee of
every provider integration. Runtime, toolchain, registry, and verification
limits are recorded per language in this matrix and the linked evidence pages.

Only a genuinely deprecated or experimental implementation should carry an
explicit exception; do not infer one from contract maturity, a source tag, or
registry availability.

## Versions and Distribution

- The Go core, language Core implementations, adapters, and contract versions are independent.
- Version tags and maturity are separate: a source tag records a release, while
  maturity records declared-scope completion and verification.
- Each Core implementation declares its supported `SPEC_VERSION`.
- A source release tag does not establish package-registry availability.
- Use the installation or source-build instructions on the language page.

### Source, registry, and consumer smoke

These are separate claims. A source tag records a repository release; a registry
version records what a package manager can fetch; a consumer smoke records an
install and run outside the repository. Do not cite one as evidence for another.
Current-state reconciliation: 2026-12-01, using existing publication records,
not a new live registry audit. Versioned evidence URLs are in
[Registry Publication Status](registry-status.md); known immutable README/POM
defects are in the [page audit](registry-pages.md). Publication is not page
acceptance, and no new consumer smoke or remote correction is claimed here.

| Language | Source tag | Registry version | Consumer install smoke |
| --- | --- | --- | --- |
| Go | `v2.15.0` | Go proxy `v2.14.0` | Source tag v2.15.0; published registry v2.14.0; new consumer smoke pending |
| Python | `python/v0.15.0` | PyPI `praxo-core==0.14.0` published | Source 0.15.1 prepared; 0.15.1 publish pending |
| TypeScript | `typescript/v0.14.0` | npm `@axisvela/praxo-core@0.13.2` published as `latest` | Source 0.14.0 prepared; 0.14.0 publish pending |
| Java | `java/v0.15.2` | Maven Central `com.axisvela:praxo-core:0.14.0` published | Source 0.15.2 prepared; 0.15.2 publish pending |
| Rust | `rust/v0.15.0` | crates.io `praxo-core==0.14.1` published | Source 0.15.1 prepared; 0.15.1 publish pending |
| C# | `csharp/v0.15.1` | NuGet `Praxo.Core==0.14.0` and `Praxo.Core.Kelivela==0.1.0` published | Source 0.15.1 prepared; 0.15.1 publish pending |
| Elixir | `elixir/v0.14.0` | Hex `praxo_core==0.14.0` published | 0.14.0 published; consumer smoke not rerun |
| Erlang | `erlang/v0.13.0` | Hex `praxo_core_erlang==0.13.0` published | 0.13.0 published; consumer smoke not rerun |
| Ruby | `ruby/v0.14.0` | RubyGems `praxo-core==0.14.0` published | source and registry 0.14.0; consumer smoke not rerun |
| Lua | `lua/v0.12.0` | LuaRocks `praxo-core==0.12.0-1` published | source and registry 0.12.0-1; consumer smoke not rerun |
| PHP | `php/v0.14.0` | Packagist `axisvela/praxo-core==0.14.0` published; split tag `v0.14.0` at `e57e658d` | Fresh registry-dist install, compatibility/governed allow/deny and missing-plugin negative control passed on 2026-12-06; see the PHP publishing evidence |
| Dart | `dart/v0.11.0` | pub.dev `praxo_core==0.11.0` published | source and registry 0.11.0; consumer smoke not rerun |
| D | `d/v0.11.0` | DUB `praxo-core==0.10.0` published | DMD conformance and plugin-process tests pass locally |
| Swift | `swift/v0.13.0` | SPM split tag `0.11.0` published; last recorded SPI index `0.9.0`; re-indexing pending | Not recorded; split publication is not consumer smoke |
| Julia | `julia/v0.13.0` | Mirror tag `0.10.0`; General Registry PR #178224 pending | Not recorded |
| MATLAB | `matlab/v0.12.0` | MATLAB File Exchange `185166` published (`0.10.0`); source tag `matlab/v0.11.0` | Citation `0.10.0`; broad compatibility and native MATLAB execution unverified |
| Octave | `octave/v0.12.0` | Indexed in Octave Packages as `0.9.0` (2026-11-26); source tag `octave/v0.10.0` | Consumer install smoke not recorded; Octave 11.3.0 local execution only |
| R | `r/v0.15.0` | r-universe `praxocore==0.14.0` published; CRAN not published | Source 0.14.0 prepared; publish pending |
| Perl | `perl/v0.11.2` | CPAN `Praxo-Core==0.10.0` published baseline | 0.11.2 PAUSE upload accepted; MetaCPAN release record observed 2026-12-07; index/install verification pending |
| PowerShell | `powershell/v0.12.0` | PowerShell Gallery `praxo-core-ps==0.12.0` published | Source 0.12.0 adds governed 0.3.0 options, explicit tool scopes, and named EXEC/ERR/OBS acceptance; published payload verified against the validated artifact |
| Nim | `nim/v0.12.0` | Split repository tagged; nimpkgs recrawl pending | Source 0.11.0 prepared; publish pending |
| OCaml | `ocaml/v0.14.0` | Not published to opam; replacement submission pending | Split source aligned to `0.11.1`; native-fixture package suite validated locally; registry acceptance pending |
| Haskell | `haskell/v0.13.0` | Hackage `praxo-core==0.13.0` published | 0.13.0 published; consumer smoke not rerun |
| Delphi / Free Pascal | `delphi/v0.12.2` (prepared, tag not created) | Verified GitHub OPM asset baseline `0.12.2.0`; `0.12.0` descriptor defective; `0.12.2` packaging patch not published; OPM listing unverified | Local FPC 3.2.2 Windows i386 raw/declared-unit allow/deny; Lazarus IDE/widgetsets and commercial Delphi unverified |

### Registry freshness against code

Code manifests are the version source of truth. A registry is current only when
its latest version matches the manifest at the release tag.

| Language | Code/manifest version | Registry latest | Status |
| --- | --- | --- | --- |
| Go | `v2.15.0` | Go proxy `v2.14.0` | source 2.15.0; registry 2.14.0 |
| Python | `python/v0.15.0` | PyPI `0.14.0` | source 0.15.1; registry 0.14.0 published 2026-11-30 |
| TypeScript | `typescript/v0.14.0` | npm `0.13.2` | source 0.14.0; registry 0.13.2 |
| Java | `java/v0.15.2` | Maven Central `0.14.0` | source 0.15.2; registry 0.14.0 published 2026-11-29 |
| Rust | `rust/v0.15.0` | crates.io `0.14.1` | source 0.15.0; registry 0.14.1 |
| C# | `csharp/v0.15.1` | NuGet `0.14.0` | source 0.15.1; registry 0.14.0; adapter 0.1.0 |
| Elixir | `elixir/v0.14.0` | Hex `0.14.0` | source 0.14.0; registry 0.14.0 |
| Erlang | `erlang/v0.13.0` | Hex `0.13.0` | source 0.13.0; registry 0.13.0 |
| Ruby | `ruby/v0.14.0` | RubyGems `0.14.0` | source 0.14.0; registry 0.14.0 |
| PHP | 0.14.0 | Packagist `0.14.0` | source, split tag and registry 0.14.0; isolated registry consumer verified |
| Lua | 0.12.0-1 | LuaRocks `0.12.0-1` | source 0.12.0-1; registry 0.12.0-1 |
| Dart | `dart/v0.11.0` | pub.dev `0.11.0` | source 0.11.0; registry 0.11.0 |
| Julia | `julia/v0.13.0` | not registered; General Registry PR #178224 pending | source 0.13.0; mirror tag `0.10.0`; merge pending |
| MATLAB | `matlab/v0.12.0` | File Exchange `185166` (`0.10.0`) | source 0.12.0; source tag `matlab/v0.11.0`; MATLAB runtime unverified |
| Octave | `octave/v0.12.0` | Octave Packages `0.9.0` | source 0.12.0; source tag `octave/v0.11.0`; registry remains `0.9.0`; Octave-only verification |
| Perl | `perl/v0.11.2` | CPAN `0.10.0` | source 0.11.2; registry baseline 0.10.0; 0.11.2 index/install verification pending |
| PowerShell | `powershell/v0.12.0` | PowerShell Gallery `0.12.0` | source 0.12.0; registry 0.12.0; published payload verified |
| Haskell | `haskell/v0.13.0` | Hackage `0.13.0` | source 0.13.0; registry 0.13.0 |
| R | `r/v0.15.0` | r-universe `0.14.0` | source 0.15.0; registry 0.14.0 |
| Nim | `nim/v0.12.0` | unversioned Nimble entry; split repository tagged | source 0.12.0; split tag 0.11.0; nimpkgs recrawl pending; no versioned registry acceptance claimed |
| OCaml | `ocaml/v0.14.0` | not published to opam; replacement submission pending | source 0.14.0; split source aligned and native-fixture package validated |
| Swift | `swift/v0.13.0` | SPM split `0.11.0`; last recorded SPI index `0.9.0` | source 0.13.0; registry 0.11.0; SPI re-indexing pending |
| V | `v/v0.11.0` | split repository `0.8.0` tagged | source 0.11.0; VPM submission pending; not accepted |
| Delphi / Free Pascal | `delphi/v0.12.2` | GitHub release assets `0.12.2` | source 0.12.2 packaging patch prepared, tag not created; published 0.12.0 descriptor defective; OPM listing and Lazarus IDE/widgetsets unverified |
| D | `d/v0.11.0` | DUB `0.10.0` | source 0.11.0; registry 0.10.0 |

Do not install a source-tag-only language from a registry, and do not assume a
registry package contains the source tag's latest behavior. The language page is
the installation source of truth.

The release notes below are historical capability context, not a current
installation index. Use the tables above and
[Registry Publication Status](registry-status.md) for current versions.

- Python publishes `praxo-core==0.5.0` on PyPI from source tag
  `python/v0.5.0`. TypeScript publishes `@axisvela/praxo-core@0.4.1` on npm from
  source tag `typescript/v0.4.1`; the package has npm provenance and an
  agent-framework-first README and metadata.
- Java source tag `java/v0.7.0` adds MCP Streamable HTTP support to the stdio
  client and the Harmovela sink under `com.axisvela.praxo.adapters` with Maven
  groupId `com.axisvela` and Java packages under `com.axisvela.praxo`. Maven
  Central publishes `com.axisvela:praxo-core:0.6.0`. The earlier `java/v0.2.3`
  tag retains `io.axisvela.praxo`.
- PHP source tag `php/v0.4.0` adds HITL interrupt decisions to streaming runs,
  cancellation, SSE validation, final authorization, lifecycle cleanup, and
  caller-provided cooperative parallel tool dispatch through `batchToolInvoker`.
  Packagist publishes `axisvela/praxo-core==0.4.1` from the split repository
  `axisvela/praxo-core-php`; `v0.4.0`, `v0.3.0`, and `v0.2.0` remain available. The Core
  does not create threads. A Composer install smoke is not yet recorded.
- Ruby source tag `ruby/v0.4.0` adds HITL interrupt decisions to middleware
  hooks, final-tool allowlist checks, reauthorization, lifecycle cleanup,
  cancellation, stream callbacks, a native SSE parser, bounded parallel tools,
  and run-scoped call limits. RubyGems publishes `praxo-core==0.5.0`;
  `0.4.1`, `0.4.0`, `0.3.0`, and `0.2.0` remain available. The recorded
  clean-project smoke covers `0.4.1`.
- C++ source tag `cpp/v0.5.0` adds HITL interrupt decisions to middleware hooks,
  final-tool allowlist checks, reauthorization, lifecycle cleanup, cancellation,
  stream callbacks, a native SSE parser, bounded parallel tools, and run-scoped
  call limits.
- Lua source tag `lua/v0.4.0` adds HITL interrupt decisions to middleware hooks,
  final-tool allowlist checks, reauthorization, lifecycle cleanup, cancellation,
  stream callbacks, a native SSE parser, and caller-provided batch tool dispatch.
  Rock revision `0.4.0-1` is built and published by
  `.github/workflows/release-lua.yml`; LuaRocks also retains `0.3.0-1` and
  `0.2.0-1`. The workflow installs the generated source rock in a clean tree and
  runs the installed smoke; registry install smoke is not yet recorded.
- C# source tag `csharp/v0.5.0` adds the OpenAI-compatible model adapter,
  Harmovela sink, and stdio MCP client under `Adapters/` to streaming runs,
  cancellation, bounded parallel tools, SSE validation, and HITL interrupt
  decisions. NuGet publishes `Praxo.Core==0.5.0`; a local .NET consumer install
  is not yet recorded.
- D publishes `praxo-core==0.1.0` on DUB/code.dlang.org from the split
  repository `axisvela/praxo-core-d` (tag `v0.1.0`); source tag `d/v0.2.0`
  remains in this repository. `dub fetch praxo-core` succeeded.
- Dart has source tag `dart/v0.2.0` and publishes `praxo_core==0.2.0` on
  pub.dev under publisher `axisvela.com`. A clean project installed `0.1.1`,
  imported `package:praxo_core/praxo_core.dart`, and ran a minimal agent.
- Rust source tag `rust/v0.5.0` adds provider-neutral model types and the
  OpenAI-compatible, Harmovela, and MCP adapters under `adapters::` to all
  eleven vector groups, native tests, `tool.Gateway`, `jsonschema.Schema`,
  streaming callbacks, cancellation, bounded parallel tools, HITL interrupt
  decisions, and an API snapshot. crates.io publishes `praxo-core==0.5.0`; the
  recorded clean temporary-project install smoke covers `0.1.4` and reported
  `SDK_VERSION` `0.1.4` and `SPEC_VERSION` `0.2.0`. VFS and plugin hosts are not
  included.
- R source tag `r/v0.7.1` adds the OpenAI-compatible adapter, Harmovela sink,
  and stdio MCP client to policy, middleware, lifecycle cleanup, cancellation,
  streaming callbacks, an SSE parser, bounded parallel tools, HITL interrupt
  decisions, and an API snapshot. Unix uses `mclapply`; Windows uses a PSOCK
  cluster. r-universe publishes `praxocore==0.7.1` from `language/r`; CRAN
  publication is not claimed. The release workflow runs `R CMD build` and
  `R CMD check`.
- C source tag `c/v0.7.0` adds human-in-the-loop interrupt decisions on top of
  policy authorization, ordered middleware, lifecycle cleanup, final-tool
  allowlist checks, middleware reauthorization, cancellation, streaming
  callbacks, an SSE parser, and bounded parallel tools. Unix uses pthread
  workers with per-thread arenas; Windows keeps the sequential path.
- Fortran source tag `fortran/v0.7.0` adds HITL interrupt decisions to all
  eleven vector groups, native tests, an API snapshot, PII/middleware,
  policy-backed middleware/lifecycle authorization, cancellation, stream
  callbacks, a native SSE parser, and caller-provided batch tool dispatch. HITL
  runs use the sequential tool path. It is not a package-registry release;
  asynchronous provider streaming is outside the declared surface, and the
  bounded JSON Schema subset remains partial. Version `0.3.0` replaced the ASCII matcher with RE2/Unicode and
  requires a native C++ library; the historical `0.2.2` tag retains the old
  matcher without that RE2/C++ requirement.
- COBOL has source tag `cobol/v0.4.0` with all eleven vector groups, HITL
  interrupt decisions, native and contract tests, caller-owned scoped
  registries, and an API snapshot. It adds middleware, lifecycle, cancellation,
  streaming, SSE, and caller-provided batch tool dispatch, reaching 20/20
  behavior scenarios. Parallel tools are
  delegated to the batch dispatcher rather than native threads. It is not a
  package-registry release; most remaining Go surfaces are partial and the
  registry has no concurrency or custom spec provider.
- Haskell has source tag `haskell/v0.3.0` with all eleven vector groups, native
  tests, API snapshot/parity, and runtime/middleware helpers. Hackage publishes
  `praxo-core==0.3.0`; the release workflow is
  `.github/workflows/release-haskell.yml`. Production readiness is not claimed.
- Delphi/Free Pascal has source tag `delphi/v0.3.0` with all eleven vector groups,
  native tests, and API snapshot/parity under Free Pascal 3.2.2. OPM assets
  are published on the `delphi/v0.3.0` GitHub release; maintainer submission
  is pending. The commercial Delphi compiler and other targets are not
  claimed.
- MATLAB has source tag `matlab/v0.3.0` with all eleven vector groups, native
  tests, and API snapshot/parity. MATLAB and Octave share
  `language/matlab-octave-core/+praxo`. MATLAB File Exchange `185166` (`0.3.0`)
  is published; MATLAB runtime compatibility and live-provider behavior are not
  claimed.
- Octave has source tag `octave/v0.3.0` with all eleven vector groups, native
  tests, and API snapshot/parity under GNU Octave 11.3.0. It shares
  `language/matlab-octave-core/+praxo` with MATLAB. The package archive is
  published on the `octave/v0.3.0` GitHub release; Octave Packages now indexes
  0.9.0, as recorded in the current registry status.
- OCaml has source tag `ocaml/v0.4.0` with all eleven vector groups, native
  tests, and API snapshot/parity. The split package repository
   `axisvela/praxo-core-ocaml` prepared package `praxo-core` 0.3.0 with module `Praxo_core`;
   this is not opam registry publication. PR #31222 closed. Native `ocamlopt` compilation and
  live-provider behavior are not claimed.
- Elixir source tag `elixir/v0.6.0` adds the Harmovela sink and stdio MCP client
  under `adapters/` to policy hooks, middleware, final-tool allowlist checks,
  reauthorization, lifecycle cleanup, cancellation, stream callbacks, a native
  SSE parser, bounded parallel tools, HITL interrupt decisions, and run-scoped
  call limits. Hex publishes `praxo_core==0.6.0`; `0.5.1`, `0.4.1`, `0.4.0`,
  `0.3.0`, and `0.2.0` remain available. HexDocs are published at
  <https://praxo-core.hexdocs.pm/0.6.0/>.
- Nim, V, and Objective-C have source tags `nim/v0.8.0`, `v/v0.8.0`, and
  `objc/v0.8.0`. They include all eleven vector groups, native tests, and API
  snapshots. Nim publishes package `praxo_core` from
  `axisvela/praxo-core-nim`; the split repository is tagged `v0.8.0`, and
  nim-lang/packages points at it. A registry install smoke is not yet recorded.
  V publishes package `praxo-core` from `axisvela/praxo-core-v`; the split
  repository is tagged `0.8.0`, while VPM submission is pending and registry
  availability remains unverified. Objective-C remains source-only. Swift
   publishes SPM tag `0.9.0` from `axisvela/praxo-core-swift`; Swift Package
   Swift Package Index lists split package `0.9.0` with streaming scope. Production readiness and complete Go parity are not
  claimed; optional Go hooks and provider adapters are not included.
- Erlang source tag `erlang/v0.5.0` adds HITL interrupt decisions to policy
  hooks, middleware, final-tool allowlist checks, reauthorization, lifecycle
  cleanup, cancellation, stream callbacks, a native SSE parser, bounded parallel
  tools, and run-scoped call limits. Hex publishes
  `praxo_core_erlang==0.5.0`; `0.4.0`, `0.3.1`, and `0.2.0` remain available.
  Live-provider behavior, HTTP streaming, and production readiness are not
  claimed.
- Lisp has source tag `lisp/v0.1.0` for the SBCL bridge over the bridge CLI. It
  does not provide a native Lisp loop; forwarding, UTF-8, error, and exit-code
  checks pass locally and in Linux CI. Consumer details and package-registry
  publication remain pending.
- Tcl has source tag `tcl/v0.1.0` for the Bridge wrapper over the bridge CLI. It
  does not provide a native Tcl loop; forwarding, UTF-8, error, and exit-code
  tests pass locally and in Linux CI, while package-registry publication remains
  pending.
- Prolog has source tag `prolog/v0.1.1` for the SWI-Prolog bridge over the bridge
  CLI. It does not provide a native Prolog loop; forwarding, UTF-8, error, and
  exit-code tests pass. Package-registry publication and production readiness
  are not claimed.

## Feature Boundaries

Python, TypeScript, Java, Rust, R, and C# include human-in-the-loop interrupt
decisions. Python, TypeScript, Java, and C# also include streaming and an
OpenAI-compatible adapter. This does not imply those features exist in every
other implementation.
`complete` records declared-scope conformance; the parity inventory may still
contain `partial` or `planned` rows for features outside that scope. Passing
shared vectors does not prove complete feature parity with Go, live
provider verification, production readiness, or package publication. It also
does not prove an adapter is available or integration-verified. See
[Adapter Status](adapter-status.md) for the contract-complete /
adapter-available / integration-verified layers.

VFS backends, plugin hosts, scheduling, and optional integrations must be
evaluated against the specific Core's README and API reference.

## Contribution Gates

Core changes require the declared vector groups, parity inventory, API checks,
and language tests. Wire, Bridge, and Sample implementations have narrower gates.
See [language policy](../contributing/language-policy.md) and
[Core design](../contributing/core-design.md). Security-sensitive behavior requires
language-specific tests in addition to shared fixtures.
