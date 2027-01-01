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
examples over their host Core. JavaScript, Kotlin, Clojure, Groovy, and Scala
also have sample/tutorial discovery mirrors for examples and reference
applications linked to the TypeScript or Java Core; they are not independent
Core packages unless promoted to a separately versioned Core.

## Behavior Evidence {#behavior-evidence}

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

### Parallel tool execution semantics {#parallel-tool-execution-semantics}

`maxParallelTools` / `max_parallel_tools` is a ceiling, not a promise of native
threads. The documented contract allows the implementations to satisfy it in
three different ways:

| Semantics | Implementations | Meaning |
| --- | --- | --- |
| Bounded concurrent execution | Go, Python, TypeScript, Java, Rust, C#, C++, Ruby, Elixir, Erlang, R, C (Unix; Windows retains sequential fallback) | The Core schedules up to the configured number of workers and preserves call/result order and the first-error rule. Tool callbacks must be safe for concurrent use. |
| Caller-delegated batch dispatch | COBOL, Lua, PHP, Fortran | The Core prepares calls and preserves ordering/error semantics, but the caller-supplied batch callback owns concurrency and its own bounds. Without the callback, or for Fortran HITL runs, execution is sequential. |
| Sequential or bounded batch observer | Swift, Dart, Objective-C, Julia, Nim, Perl, and implementations without a parallel option | Calls are observed in bounded order without creating native threads; the option does not increase concurrency. |

Each per-language parity inventory records its exact evidence; the table above
does not add a capability or guarantee beyond those rows.

See the [Behavior Lab matrix](behavior-lab-matrix.md) for every cell and
evidence type. Contract maturity does not imply full behavior parity.

## Optional Go Reference Surfaces

The Go reference includes optional host and integration capabilities that are
not shared Core contract requirements: `pkg/vfs`/`localfs`/`vfstools`,
`pkg/sandbox`, WASM plugin hosts, plugin bridge/TCK tooling, evaluation, prompt
templates, flow orchestration, formatter, scheduler, shared HTTP client, and
Go-specific optional adapters. These are demand-driven and may be omitted when
a language runtime cannot support them or no product consumer needs them; a
`planned` parity row for such a surface is not a conformance failure. Core
priorities are shared contract gaps and the provider adapters an implementation
actually exposes. See the [per-language parity guide](https://github.com/axisvela/praxo-core/blob/main/spec/parity/README.md#optional-go-reference-surfaces).

## Support Model

The project is maintenance-oriented: security, correctness, compatibility,
dependency updates and reliable distribution take priority over breadth.
Independent `0.x` SDKs advance toward `1.0` separately using the
[SDK 1.0 readiness checklist](../project/status/compatibility-policy.md#sdk-1-0-readiness);
Go remains on `v2`. This decision changes neither declared capability/maturity
nor existing support scope, and does not mean all current artifacts are accepted.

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
Current-state reconciliation: 2026-12-30; Go proxy, PyPI, npm and several other
rows carry 2026-12-30 verification records, while Java Maven Central and other
rows retain their individually recorded verification dates below rather than a
new full live registry audit. Versioned evidence URLs are in
[Registry Publication Status](registry-status.md); known immutable README/POM
defects are in the [page audit](registry-pages.md). Publication is not page
acceptance. Java's local starter and service-desk checks are recorded below;
other rows do not claim new consumer smoke or remote corrections.

The source-tag column below records pushed source tags. Consumer evidence states its test date and scope; registry presence is not a package-install smoke.
Scope: this first 24-row table lists the 24 Core implementations with dedicated consumer-smoke tracking rows (each cell states whether an install smoke was actually run or not). The remaining 7 Core implementations (C, C++, COBOL, Fortran, Objective-C, V and Zig) are covered in the freshness table below and in the source/registry tables of [Registry Publication Status](registry-status.md).

| Language | Source tag | Registry version | Consumer install smoke |
| --- | --- | --- | --- |
| Go | `go/v2.27.0` | Go proxy `v2.26.0` | source tag pushed; source and registry 2.26.0; module download, unchanged v2.25.0 consumer upgrade and allow/deny checks passed 2026-12-30 |
| Python | `python/v0.29.0` | PyPI `praxo-core==0.29.0` published | source tag 0.29.0; PyPI 0.29.0 metadata verified 2027-01-01; prior 0.28.0 wheel digest, isolated install, allow/deny and conformance evidence retained 2026-12-30 |
| TypeScript | `typescript/v0.29.0` | npm `@axisvela/praxo-core@0.29.0` published as `latest` | source tag 0.29.0; npm 0.29.0 version metadata verified 2027-01-01; prior 0.28.0 staged approval, tarball digest and isolated consumer evidence retained |
| Java | `java/v0.29.0` | Maven Central `com.axisvela:praxo-core:0.29.0` published | source tag 0.29.0; Maven Central 0.29.0 publication verified 2027-01-01; JAR Release assets built; prior 0.20.0 local consumer and service desk evidence retained |
| Rust | `rust/v0.28.0` | crates.io `praxo-core==0.28.0` published | source tag 0.28.0; crates.io 0.28.0 metadata verified 2027-01-01; local source consumer test could not fetch index due TLS |
| C# | `csharp/v0.26.1` | NuGet `Praxo.Core==0.26.1` and `Praxo.Core.Kelivela==0.1.0` published | source tag 0.26.1; NuGet 0.26.1 package metadata verified 2027-01-01; prior 0.25.0 allow/deny starter evidence retained |
| Elixir | `elixir/v0.27.1` | Hex `praxo_core==0.27.1` published | source tag 0.27.1; Hex 0.27.1 registry presence verified 2027-01-01 |
| Erlang | `erlang/v0.26.0` | Hex `praxo_core_erlang==0.26.0` published | source tag 0.26.0; Hex 0.26.0 registry presence verified 2027-01-01 |
| Ruby | `ruby/v0.27.0` | RubyGems `praxo-core==0.27.0` published | source tag 0.27.0; RubyGems 0.27.0 registry presence verified 2027-01-01 |
| Lua | `lua/v0.24.1` | LuaRocks `praxo-core==0.24.1-1` published | source tag 0.24.1; LuaRocks 0.24.1-1 hosted rockspec verified 2027-01-01 |
| PHP | `php/v0.28.0` | Packagist `axisvela/praxo-core==0.28.0` published | source tag `php/v0.28.0` and split `v0.28.0` with GitHub Releases; Packagist metadata and isolated Composer consumer verified 2027-01-01 at `4666a35bab73` |
| Dart | `dart/v0.23.1` | pub.dev `praxo_core==0.23.1` published | source tag 0.23.1; pub.dev 0.23.1 registry presence verified 2027-01-01 |
| D | `d/v0.23.0` | DUB `praxo-core==0.21.0` published | source and DUB 0.21.0; DUB listing verified 2026-12-26; DMD conformance and plugin-process tests pass in CI |
| Swift | `swift/v0.25.0` | SPI `0.23.0` indexed | SPI page Latest Release verified as `0.23.0` on 2026-12-26; consumer smoke not recorded |
| Julia | `julia/v0.25.0` | Not registered on General (withdrawn); split tag `0.24.0` | Split tag `0.24.0` on PraxoCore.jl; downloaded archive instantiate, conformance and native test suites passed 2026-12-30; General unavailable |
| MATLAB | `matlab/v0.24.0` | MATLAB File Exchange `185166` published (`0.10.0`) | shared core and isolated MATLAB source package verified under GNU Octave 11.3.0 on 2026-12-25; native MATLAB execution unverified; registry 0.10.0 |
| Octave | `octave/v0.24.0` | Octave Packages `praxo-core` published `0.15.0` (verified 2026-12-25); 0.21.0 package PR #913 open | native GNU Octave 11.3.0 tests and isolated `pkg install` verified on 2026-12-25; published consumer install smoke not recorded |
| R | `r/v0.28.1` | r-universe `praxocore==0.28.0` published; CRAN not published | source tag 0.28.1; r-universe 0.28.0 source tarball verified 2027-01-01, 0.28.1 rebuild pending; CRAN not published |
| Perl | `perl/v0.23.1` | CPAN `Praxo-Core==0.23.1` published | source tag 0.23.1; MetaCPAN release page available 2027-01-01 (API index lag observed) |
| PowerShell | `powershell/v0.22.0` | PowerShell Gallery `praxo-core-ps==0.22.0` published | source tag 0.22.0; Publish-Module workflow passed 2027-01-01; local Gallery endpoint check unavailable |
| Nim | `nim/v0.23.0` | Split tag `v0.22.0`; nimpkgs recrawl pending | Consumer installation not recorded |
| OCaml | `ocaml/v0.25.0` | Not published to opam; split tag `v0.24.0` published | Synced via canonical generator after LF/CRLF ownership fix; downloaded tag archive matches all 140 generated files; opam CI package checks passed |
| Haskell | `haskell/v0.24.0` | Hackage `praxo-core==0.24.0` published | source tag 0.24.0; Hackage 0.24.0 metadata verified 2027-01-01 |
| Delphi / Free Pascal | `delphi/v0.24.0` | Source Release `v0.23.0` published; OPM listed `0.15.0` | source notes Release published 2026-12-30; DPM not attempted; OPM remains 0.15.0; Lazarus IDE/widgetsets unverified |

### Registry freshness against code

Generated from `language/registry-metadata.json`, not a live latest-version audit.
Existing manifest checks validate source versions; equal recorded distribution versions
do not establish installation, contract or adoption acceptance. Platform limits and
consumer evidence remain in the table above. See [Status Reporting](../contributing/status-reporting.md).

| Language | Code/manifest version | Recorded distribution version | Version comparison |
| --- | --- | --- | --- |
| C | `0.31.0` | [xmake `0.16.0`](https://packages.xmake.io/packages/praxo-core) | recorded versions differ |
| C# | `0.26.1` | [NuGet `0.26.1`](https://www.nuget.org/packages/Praxo.Core) | recorded versions equal |
| C++ | `0.26.0` | [xmake `0.12.0`](https://packages.xmake.io/packages/praxo-core-cpp) | recorded versions differ |
| COBOL | `0.21.0` | no recorded publication | availability not inferred |
| D | `0.23.0` | [DUB `0.21.0`](https://code.dlang.org/packages/praxo-core) | recorded versions differ |
| Dart | `0.23.1` | [pub.dev `0.23.1`](https://pub.dev/packages/praxo_core) | recorded versions equal |
| Delphi / Free Pascal | `0.24.0` | [GitHub release / OPM `0.15.0`](https://github.com/axisvela/praxo-core/releases) | recorded versions differ |
| Elixir | `0.27.1` | [Hex `0.27.1`](https://hex.pm/packages/praxo_core) | recorded versions equal |
| Erlang | `0.26.0` | [Hex `0.26.0`](https://hex.pm/packages/praxo_core_erlang) | recorded versions equal |
| Fortran | `0.25.0` | no recorded publication | availability not inferred |
| Octave | `0.24.0` | [Octave Packages `0.15.0`](https://gnu-octave.github.io/packages/praxo-core/) | recorded versions differ |
| Go | `2.27.0` | [Go module proxy / pkg.go.dev `v2.27.0`](https://pkg.go.dev/github.com/axisvela/praxo-core-go/v2) | recorded versions equal |
| Haskell | `0.24.0` | [Hackage `0.24.0`](https://hackage.haskell.org/package/praxo-core) | recorded versions equal |
| Java | `0.29.0` | [Maven Central `0.29.0`](https://repo1.maven.org/maven2/com/axisvela/praxo-core/) | recorded versions equal |
| Julia | `0.25.0` | no recorded publication | availability not inferred |
| Lua | `0.24.1-1` | [LuaRocks `0.24.1-1`](https://luarocks.org/modules/hanhhuiwen/praxo-core) | recorded versions equal |
| MATLAB | `0.24.0` | [MATLAB File Exchange `0.10.0`](https://www.mathworks.com/matlabcentral/fileexchange/185166-praxo-core) | recorded versions differ |
| Nim | `0.23.0` | no recorded publication | availability not inferred |
| OCaml | `0.25.0` | no recorded publication | availability not inferred |
| Objective-C | `0.23.0` | no recorded publication | availability not inferred |
| PHP | `0.28.0` | [Packagist `0.28.0`](https://packagist.org/packages/axisvela/praxo-core) | recorded versions equal |
| Perl | `0.23.1` | [CPAN (MetaCPAN index) `0.23.1`](https://metacpan.org/dist/Praxo-Core) | recorded versions equal |
| PowerShell | `0.22.0` | [PowerShell Gallery `0.22.0`](https://www.powershellgallery.com/packages/praxo-core-ps) | recorded versions equal |
| Python | `0.29.0` | [PyPI `0.29.0`](https://pypi.org/project/praxo-core/) | recorded versions equal |
| R | `0.28.1` | [r-universe `0.28.1`](https://axisvela.r-universe.dev/praxocore) | recorded versions equal |
| Ruby | `0.27.0` | [RubyGems `0.27.0`](https://rubygems.org/gems/praxo-core) | recorded versions equal |
| Rust | `0.28.0` | [crates.io `0.28.0`](https://crates.io/crates/praxo-core) | recorded versions equal |
| Swift | `0.25.0` | [Swift Package Index `0.23.0`](https://swiftpackageindex.com/axisvela/praxo-core-swift) | recorded versions differ |
| TypeScript | `0.29.0` | [npm `0.29.0`](https://www.npmjs.com/package/@axisvela/praxo-core) | recorded versions equal |
| V | `0.23.0` | [VPM `0.11.0`](https://vpm.vlang.io/packages/axisvela.praxocore) | recorded versions differ |
| Zig | `0.24.0` | no recorded publication | availability not inferred |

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
  0.12.0, with the 0.14.0 package PR #907 open, as recorded in the current
  registry status.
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
