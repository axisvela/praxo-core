# Language Support Matrix

**Contract:** `SPEC_VERSION` `0.5.0`
**Policy:** [Language implementation policy](../docs/contributing/language-policy.md)

This page is the canonical list of language implementations and their declared
scope. The table records current implementation stages and delivery forms, not
permanent language categories.

Language implementations are called **Framework Implementations**, not language
SDKs. `Core` remains the technical scope identifier in this matrix; package
names, imports, and release tags are unchanged. Shared-runtime samples and
bridges retain their own delivery forms.

Framework is the default target for independently implemented languages that
can support the shared core contract. Wire is an intermediate stage toward that
target. A final wire-only scope requires documented language/runtime technical
limitations and an explicit exception in the language's documentation and matrix.
Missing tooling or unfinished work is not such a limitation. The target does not
change today's scope, verification requirements, or release status.

`released` records a source release, not package-registry publication or a
production-readiness guarantee. Follow the [implementation support policy](../docs/languages/support.md)
and each language's installation instructions. Implementation type does not
imply every Go feature is available.

Historical public registry audit: 2026-11-26; initial reconciliation:
2026-12-01; current-state reconciliation: 2026-12-30. Reconciliation uses
existing publication records and recorded evidence, not a new live audit of
every registry page. Published versions and evidence URLs are in
[Registry Publication Status](../docs/languages/registry-status.md); immutable
README/POM defects are in the [page audit](../docs/languages/registry-pages.md).
Matching versions do not establish page acceptance or consumer installation.
Current Go published module release is `2.27.0` (source tag `go/v2.27.0` and module tag `v2.27.0` have GitHub Releases; proxy and isolated allow/deny consumer verified 2027-01-01), and active `SPEC_VERSION` is `0.5.0`. The historical Go
audit's release docs used 2026-11-26 and its proxy timestamp was 2026-11-25 UTC;
those historical dates describe that earlier audit, not the current `2.26.0`
Go source/module release.

## Current Stages and Delivery Forms

| Tier | Scope | Gate |
| --- | --- | --- |
| Core | Framework implementation of the declared core contract and public API | All 11 vector groups + API snapshot/parity |
| Wire | Intermediate stage toward Framework; currently declared serialization and wire surfaces only | Declared wire/subset vectors |
| Bridge | Process/stdio/HTTP client over a core runtime | Bridge contract tests |
| Sample | Usage sample for another implementation | Compiles against that package |

## Behavior Evidence

Contract delivery form and behavior evidence are separate. There is no public
capability tier. The wired set is the language set whose tests run in the
Behavior Lab.

- Scenario-isolated evidence: a named test per scenario. The strict lab gate
  applies to Go, Python, TypeScript, and Java.
- Native-suite evidence: the full native suite covers the scenarios, but a
  failure is not isolated to one scenario.
- All sixteen wired languages cover all twenty scenarios in the source.
  Parallel tools for COBOL, Lua, PHP, and Fortran delegate concurrency to
  caller-provided batch callbacks.
- Other declared implementations are outside the current Behavior Lab program;
  their contract conformance is unchanged.
- An unsupported cell is a recorded gap, not a failure or a pass.

## Maturity

Maturity is independent of the version tag. It records completion of the
declared scope and verification against the declared-scope gate. It does not imply
production readiness or full Go feature parity.

| Maturity | Meaning |
| --- | --- |
| `reference` | Go reference implementation. |
| `complete` | Released with all declared-scope gates passing. |
| `partial` | Released with documented scope gaps or pending required runtime/CI verification. |
| `sample` | Usage sample of another implementation, not an independent runtime. |
| `planned` | Planned; no source tag. |
| `gated` | Requires a named consumer or compatible runtime before implementation starts. |

`complete` describes contract conformance for the declared scope. It is not a
statement that every feature-coverage row in [the parity inventory](parity.md)
is `parity`; some rows may remain `partial` or `planned`. Operational evidence
for real providers, platforms, and production behavior is reported separately.

## Matrix


| Language | Tier | Status | Tag | Maturity | Notes |
| --- | --- | --- | --- | --- | --- |
| Go | Core (reference) | released | `go/v2.27.0` | reference | Reference implementation with safe-default policy/tool-scope guards; OpenAI-compatible, Anthropic, and Gemini adapters with SSE streaming; optional KELIVELA sandbox adapter source; portable configuration; execution contract 0.5.0; source tag `go/v2.27.0` and split tag `v2.27.0` with GitHub Releases; Go module proxy publishes `v2.27.0`; isolated published consumer passed 2027-01-01 |
| Python | Core | released | `python/v0.29.0` | complete | 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, OpenAI adapter, Harmovela sink, stdio MCP client, OpenTelemetry transport-seam sink, subagent delegation, retriever seam, and external policy decision service integration; OpenAI-compatible, Anthropic, and Gemini SSE streaming; execution contract 0.5.0; source tag `python/v0.29.0`; PyPI publishes `praxo-core==0.29.0` |
| TypeScript | Core | released | `typescript/v0.29.0` | complete | 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, OpenAI adapter, Harmovela sink, stdio MCP client, OpenTelemetry transport-seam sink, subagent delegation, retriever seam, and authenticated HTTP service with OIDC/JWKS; OpenAI-compatible, Anthropic, and Gemini SSE streaming; execution contract 0.5.0; source tag `typescript/v0.29.0`; npm publishes `@axisvela/praxo-core@0.29.0`; 0.17.0 adds portable configuration |
| Java | Core | released | `java/v0.29.0` | complete | 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, OpenAI adapter, Harmovela sink, stdio and Streamable HTTP MCP clients, OpenTelemetry transport-seam sink, subagent delegation, retriever seam, API snapshot, authenticated service example with CI-verified OIDC/JWKS, and OpenAI-compatible, Anthropic, and Gemini SSE streaming; execution contract 0.5.0; source tag `java/v0.29.0`; Maven Central publishes `com.axisvela:praxo-core:0.29.0`; 0.17.1 added portable configuration |
| Rust | Core | released | `rust/v0.28.0` | complete | 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, native tests, `tool.Gateway`, `jsonschema.Schema`, streaming/cancellation/parallel tools, optional `http-ureq` OpenAI-compatible HTTP client, Anthropic and Gemini SSE streaming, OpenTelemetry transport-seam sink, subagent delegation, retriever seam, a service example with OIDC/JWKS, and a compiler-derived API/parity gate; execution contract 0.5.0; source tag `rust/v0.28.0`; crates.io `praxo-core==0.28.0`; 0.17.0 adds portable configuration |
| C | Core | released | `c/v0.31.0` | complete | 11 vectors, safe-default policy/tool-scope guards, native tests; public Core API plus wire JSON primitives; policy/middleware/lifecycle, HITL interrupt decisions, cancellation, streaming, SSE, OpenAI-compatible and Anthropic and Gemini SSE streaming, MCP/OTel transport seams, retriever, synchronous delegation, bounded parallel tools (pthread on Unix; sequential on Windows); process plugin host; execution contract 0.5.0; source tag `c/v0.31.0`; xmake package praxo-core 0.16.0; vcpkg and Conan submissions open |
| C# | Core (.NET) | released | `csharp/v0.26.1` | complete | 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, API snapshot, OpenAI adapter, Harmovela sink, stdio MCP client, OpenTelemetry transport-seam sink, subagent delegation, retriever seam, authenticated service example with OIDC/JWKS, OpenAI-compatible, Anthropic, and Gemini SSE streaming, cancellation/parallel tools; execution contract 0.5.0; source tag `csharp/v0.26.1`; NuGet `Praxo.Core==0.26.1`; 0.16.0 adds portable configuration; `Praxo.Core.Kelivela==0.1.0`; README updated |
| Visual Basic | Sample (.NET) | released | `visual-basic/v0.10.0` | sample | VB.NET sample with explicit governed AgentOptions, policy, named tool scope and allow/deny zero-effect check; sample source version `0.10.0`; host `csharp/v0.26.1`; source tag `visual-basic/v0.10.0`; no separate package |
| PowerShell | Core (.NET) | released | `powershell/v0.22.0` | complete | C# shared-runtime Core wrapper with governed 0.4.0 options, explicit tool scopes, safe-default policy/tool-scope guards inherited from the C# Core, MCP, OTel, retriever, and delegation helpers; source `0.22.0`, PowerShell Gallery publishes `praxo-core-ps==0.22.0`; 11 vectors via C# Core; named EXEC-01..06, ERR, and OBS acceptance via C# delegation; PowerShell API snapshot/parity; agent loop delegated to C# Core; source tag `powershell/v0.22.0` is pushed to origin (registry published version stated separately) |
| Shell | Bridge | released | `shell/v0.2.0` | complete | Wraps the bridge CLI reporting SPEC_VERSION 0.4.0; source version `0.2.0`; source tag `shell/v0.2.0` |
| PHP | Core | released | `php/v0.28.0` | complete | 11 vectors, safe-default policy/tool-scope guards, HITL interrupts, API snapshot, streaming/cancellation/SSE, OpenAI-compatible and Anthropic and Gemini SSE streaming, caller-provided cooperative parallel tools, OpenTelemetry sink, synchronous delegation, retriever seam, and a service example with OIDC/JWKS; execution contract 0.5.0; source tag `php/v0.28.0` and split tag `v0.28.0` with GitHub Releases; Packagist `axisvela/praxo-core==0.28.0` metadata and isolated Composer consumer verified 2027-01-01 |
| Swift | Core | released | `swift/v0.25.0` | complete | execution contract 0.5.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, XCTest, API snapshot, OpenAI-compatible and Anthropic and Gemini SSE streaming, stdio and Streamable HTTP MCP clients, OTel transport seam, retriever, synchronous delegation in monorepo source scope; source tag `swift/v0.25.0`; split tag `v0.24.0` on praxo-core-swift also pushed (earlier SPM tag 0.23.0 retained); Swift Package Index publishes `0.23.0` (recorded 2026-12-26); consumer smoke and macOS runtime verification remain separate pending claims |
| Julia | Core | released | `julia/v0.25.0` | complete | execution contract 0.5.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, JSON.jl, API snapshot, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel transport seam, retriever, synchronous delegation; source tag `julia/v0.25.0`; split tag `0.24.0` on PraxoCore.jl; General Registry registration withdrawn after upstream policy review; not registered; source tag `julia/v0.25.0` is pushed to origin (registry published version stated separately) |
| R | Core | released | `r/v0.28.1` | complete | execution contract 0.5.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, base-R JSON, policy/middleware, HITL interrupts, safe-default policy/tool-scope guards, lifecycle cleanup, cancellation, streaming, SSE parser, bounded parallel tools, API snapshot; OpenAI-compatible and Anthropic and Gemini SSE streaming, Harmovela, stdio MCP, OpenTelemetry, retriever, and synchronous delegation seams; working source `0.28.1`; r-universe `praxocore==0.28.1`; source and platform artifacts verified 2027-01-01 with platform check WARNING limits; CRAN not published; source tag `r/v0.28.1` and mirror tag `v0.28.1` with GitHub Releases |
| Haskell | Core | released | `haskell/v0.24.0` | complete | execution contract 0.5.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, native tests, API snapshot/parity, MCP/OTel transport seams, OpenAI-compatible and Anthropic and Gemini SSE streaming, retriever, synchronous delegation; GHC 9.12.2; source tag `haskell/v0.24.0`; Hackage publishes `praxo-core==0.24.0`; 0.15.2 adds public portable-configuration loader and assembly with sdist fixtures; path-policy helpers now require `IO`, see the Haskell changelog for migration; source tag `haskell/v0.24.0` is pushed to origin (registry published version stated separately) |
| Fortran | Core | released | `fortran/v0.25.0` | complete | execution contract 0.5.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, safe-default policy/tool-scope guards, HITL interrupts, native tests, API snapshot; upstream RE2/Unicode patterns, cancellation, streaming, SSE, OpenAI-compatible and Anthropic and Gemini SSE streaming, MCP/OTel transport seams, retriever, synchronous delegation, and caller-provided batch tools; JSON/schema limits remain documented; source tag `fortran/v0.25.0` is pushed to origin (registry published version stated separately) |
| Lisp | Bridge | released | `lisp/v0.2.0` | complete | SBCL bridge over the bridge CLI reporting SPEC_VERSION 0.4.0; forwarding, UTF-8, errors, and exit codes verified locally and in CI; source version `0.2.0`; source tag `lisp/v0.2.0`; consumer details pending |
| JavaScript | Sample (TypeScript) | released | `javascript/v0.9.0` | sample | Uses the TypeScript Core with explicit governed options, policy, named scope and allow/deny zero-effect sample check; sample source version `0.9.0`; host `typescript/v0.29.0`; source tag `javascript/v0.9.0`; no separate package |
| C++ | Core | released | `cpp/v0.26.0` | complete | execution contract 0.5.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, safe-default policy/tool-scope guards, HITL interrupts, core tests, API snapshot, middleware/lifecycle authorization, cancellation, streaming, SSE, OpenAI-compatible and Anthropic and Gemini SSE streaming, MCP/OTel transport seams, retriever, synchronous delegation, parallel tools, and run-scoped call limits; source tag `cpp/v0.26.0`; xmake package praxo-core-cpp 0.12.0; vcpkg and Conan submissions open; source tag `cpp/v0.26.0` is pushed to origin (registry published version stated separately) |
| Dart | Core | released | `dart/v0.23.1` | complete | execution contract 0.5.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, core tests, API snapshot, OpenAI-compatible and Anthropic and Gemini SSE streaming, MCP, OTel, retriever, synchronous delegation; working source `0.23.1`, pub.dev `praxo_core==0.23.1`; 0.10.0 adds dartdoc coverage across the public API; source tag `dart/v0.23.1` is pushed to origin (registry published version stated separately) |
| Ruby | Core | released | `ruby/v0.27.0` | complete | 11 vectors, safe-default policy/tool-scope guards, HITL interrupts, core tests, API snapshot, middleware/lifecycle authorization, cancellation, streaming, SSE, OpenAI-compatible and Anthropic and Gemini SSE streaming, parallel tools, run-scoped call limits, OpenTelemetry sink, subagent delegation, retriever seam, and a service example with OIDC/JWKS; execution contract 0.5.0; source tag `ruby/v0.27.0`; Ruby source repo `axisvela/praxo-core-ruby`; RubyGems `praxo-core==0.27.0` |
| Kotlin | Sample (JVM) | released | `kotlin/v0.11.0` | sample | Uses the Java Core with explicit governed options, policy, named scope and allow/deny zero-effect sample check; sample source version `0.11.0`; host `java/v0.29.0`; source tag `kotlin/v0.11.0`; no separate package |
| Scala | Sample (JVM) | released | `scala/v0.11.0` | sample | Uses the Java Core with explicit governed options, policy, named scope and allow/deny zero-effect sample check; sample source version `0.11.0`; host `java/v0.29.0`; source tag `scala/v0.11.0`; no separate package |
| MATLAB | Core | released | `matlab/v0.24.0` | complete | execution contract 0.5.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, native tests, API snapshot/parity, MCP transport-seam client, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel, retriever, synchronous delegation; source tag `matlab/v0.24.0`; MATLAB File Exchange publishes `0.10.0` (listing 185166; citation version 0.10.0); shared policy hardening verified only under Octave; broad compatibility labels and MATLAB runtime unverified; source tag `matlab/v0.24.0` is pushed to origin (registry published version stated separately) |
| Octave | Core | released | `octave/v0.24.0` | complete | execution contract 0.5.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, native tests, API snapshot/parity, MCP transport-seam client, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel, retriever, synchronous delegation under GNU Octave 11.3.0; source tag `octave/v0.24.0`; Octave Packages publishes `0.15.0`; 0.21.0 package PR #913 open; shared path-policy hardening; source tag `octave/v0.24.0` is pushed to origin (registry published version stated separately) |
| Perl | Core | released | `perl/v0.23.1` | complete | execution contract 0.5.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, API snapshot, OpenAI/Anthropic/Gemini/MCP/Harmovela, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel, retriever, synchronous delegation; working source `0.23.1`, CPAN publishes `Praxo-Core==0.23.1`; 0.12.3 adds portable configuration; distribution root package `Praxo::Core`; 0.9.0 adds examples, tutorials, reference-application status, and community to README.pod; source tag `perl/v0.23.1` is pushed to origin (registry published version stated separately) |
| Delphi | Core | released | `delphi/v0.24.0` | complete | execution contract 0.5.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, native tests, API snapshot/parity, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel, retriever, synchronous delegation; src layout; OPM publishes `0.15.0` (listed VersionAsString 0.15.0.0; GitHub source Release `delphi/v0.24.0` published; old `0.12.2` OPM assets on earlier GitHub releases are historical, not current OPM listings); portable configuration; source tag `delphi/v0.24.0` is pushed to origin; FPC 3.2.2 Windows i386 local evidence and Linux FPC CI; Lazarus IDE/widgetsets and commercial Delphi unverified |
| OCaml / Caml | Core | released | `ocaml/v0.25.0` | complete | execution contract 0.5.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, native tests, API snapshot/parity, MCP transport-seam client, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel transport seam, retriever, synchronous delegation, process plugin host; OCaml 4.14.2 bytecode; module `Praxo_core`; opt-in middleware integrated; not published to opam; resubmission pending; source tag `ocaml/v0.25.0` is pushed to origin (registry published version stated separately) |
| Objective-C | Core | released | `objc/v0.23.0` | complete | execution contract 0.5.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, native tests, API snapshot/parity, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel, retriever, synchronous delegation; working source `0.23.0`; last historical CocoaPods pod version 0.1.1 is not a current registry publication; opt-in middleware integrated; macOS CI verified (no Windows GNUstep CI job); source tag `objc/v0.23.0` and Release are published and tagged pod lint passed (run `52714175408`); CocoaPods Trunk is retired as a release target |
| Elixir | Core | released | `elixir/v0.27.1` | complete | execution contract 0.5.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, safe-default policy/tool-scope guards, HITL interrupts, native tests, API snapshot/parity, policy/middleware/lifecycle, cancellation, streaming, SSE, OpenAI-compatible and Anthropic and Gemini SSE streaming, parallel tools, run-scoped call limits, OpenAI-compatible, Harmovela, stdio MCP, OpenTelemetry, subagent delegation, and retriever adapters; working source `0.27.1`, Hex `praxo_core==0.27.1`; 0.13.0 adds a KELIVELA sandbox adapter and example without changing `SPEC_VERSION`; source tag `elixir/v0.27.1` is pushed to origin (registry published version stated separately) |
| Nim | Core | released | `nim/v0.23.0` | complete | execution contract 0.5.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, native tests, API snapshot/parity, MCP transport-seam client, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel, retriever, synchronous delegation; source tag `nim/v0.23.0`; opt-in middleware integrated; source tag `nim/v0.23.0` is pushed to origin (registry published version stated separately) |
| V | Core | released | `v/v0.23.0` | complete | execution contract 0.5.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, native tests, API snapshot/parity, MCP transport-seam client, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel, retriever, synchronous delegation; opt-in middleware integrated; split repo `axisvela/praxo-core-v`; current source version `0.23.0`; VPM 0.11.0 published (recorded VPM registry version; VPM index not reverified online 2026-12-30); source tag `v/v0.23.0` and split tag `v0.22.0` are pushed to origin |
| D | Core | released | `d/v0.23.0` | complete | execution contract 0.5.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, API snapshot, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel, retriever, synchronous delegation; working source `0.23.0`; DUB `praxo-core==0.21.0`; source tag `d/v0.23.0` is pushed to origin (registry published version stated separately) |
| Erlang | Core | released | `erlang/v0.26.0` | complete | execution contract 0.5.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, safe-default policy/tool-scope guards, HITL interrupts, native tests, API snapshot/parity, policy/middleware/lifecycle, cancellation, streaming, SSE, parallel tools, run-scoped call limits, OTel, retriever, synchronous delegation; OpenAI-compatible and Anthropic and Gemini SSE streaming; OTP 29; working source `0.26.0`, Hex `praxo_core_erlang==0.26.0`; 0.12.0 adds a KELIVELA sandbox adapter without changing `SPEC_VERSION`; source tag `erlang/v0.26.0` is pushed to origin (registry published version stated separately) |
| Ada | Core | planned | none | planned | Native loop target; GNAT toolchain; consumer and maintainer required |
| Mojo | Core | planned | none | planned | Native loop target; toolchain and CI maturity gate |
| Kotlin/Native | Core | planned | none | planned | High-value mobile/desktop/native ecosystem; current JVM sample reuses Java Core and a native loop requires a named consumer and maintainer |
| Gleam | Core | planned | none | planned | Type-safe BEAM ecosystem; shared-runtime decision with Erlang/Elixir and a named consumer and maintainer required |
| Odin | Core | planned | none | planned | Native systems and edge target; requires a named consumer and maintainer |
| F# | Sample (.NET) | released | `fsharp/v0.10.0` | sample | F# consumer sample with explicit governed options, policy, named scope and allow/deny zero-effect check; sample source version `0.10.0`; host `csharp/v0.26.1`; source tag `fsharp/v0.10.0`; no separate package |
| Clojure | Sample (JVM) | released | `clojure/v0.11.0` | sample | Clojure consumer sample with explicit governed options, policy, named scope and allow/deny zero-effect check; sample source version `0.11.0`; host `java/v0.29.0`; source tag `clojure/v0.11.0`; no separate package |
| Solidity | Wire | planned | none | planned | Candidate contract integration; scope and technical limitations require investigation |
| OpenCL | Sample | released | `opencl/v0.11.0` | sample | Compute integration sample using the C Core JSON API and checking SPEC_VERSION 0.4.0; sample source version `0.11.0`; host `c/v0.31.0`; source tag `opencl/v0.11.0`; no separate package |
| Groovy | Sample (JVM) | released | `groovy/v0.11.0` | sample | Groovy consumer sample with explicit governed options, policy, named scope and allow/deny zero-effect check; sample source version `0.11.0`; host `java/v0.29.0`; source tag `groovy/v0.11.0`; no separate package |
| TCL | Bridge | released | `tcl/v0.2.0` | complete | Tcl 8.6 wrapper over the bridge CLI reporting SPEC_VERSION 0.4.0; forwarding, UTF-8, errors, and exit codes tested locally and in CI; source version `0.2.0`; source tag `tcl/v0.2.0`; package-registry publication pending |
| Zig | Core | released | `zig/v0.24.0` | complete | execution contract 0.5.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, API snapshot, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel, retriever, synchronous delegation; working source `0.24.0`; `zig/v0.1.0` remains wire; source tag `zig/v0.24.0` is pushed to origin (registry published version stated separately) |
| Lua | Core | released | `lua/v0.24.1` | complete | 11 vectors, safe-default policy/tool-scope guards, HITL interrupts, core tests, API snapshot, middleware/lifecycle authorization, cancellation, streaming, SSE, OpenAI-compatible and Anthropic and Gemini SSE streaming, batch tool dispatch, OpenTelemetry sink, retriever seam, and synchronous delegation; working source `0.24.1-1` (rock revision for `lua/v0.24.1`), rockspec `0.24.1-1`; LuaRocks `praxo-core==0.24.1-1`; release workflow; execution contract 0.5.0 |
| COBOL | Core | released | `cobol/v0.21.0` | complete | execution contract 0.4.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, safe-default policy/tool-scope guards, HITL interrupts, native/contract tests, API snapshot; MCP, Harmovela, OpenAI-compatible (including SSE streaming via a caller-supplied delta program), Anthropic (including SSE streaming), Gemini, OTel, retriever, and synchronous delegation transport seams; caller-owned scoped registries and native behavior coverage; source tag `cobol/v0.21.0` is pushed to origin (registry published version stated separately) |
| Prolog | Bridge | released | `prolog/v0.2.0` | complete | SWI-Prolog wrapper over the bridge CLI reporting SPEC_VERSION 0.4.0; forwarding, UTF-8, errors, and exit codes tested; source version `0.2.0`; source tag `prolog/v0.2.0` |

## CI Coverage

Each CI job cell lists `<workflow>.yml` / `<job key>` from `.github/workflows/`.
Listed `ci-*.yml` workflows run on push, pull request, and manual dispatch with
path-based job filters; the PowerShell Bridge release workflow runs on tag
pushes and manual dispatch as described in its row.

| Language | CI job | Scope |
| --- | --- | --- |
| Go | `ci-core.yml` / `test`, `ci-core.yml` / `spec-conformance` | Linux/Windows/macOS matrix go test/vet/build and API snapshot; internal spec conformance tests |
| Python | `ci-python.yml` / `python-conformance` | vectors, API snapshot/signatures, unittest, wheel/sdist build and smoke checks |
| TypeScript | `ci-typescript.yml` / `typescript-conformance` | build, API check, conformance vectors, node:test, packed-package smoke and governance vectors |
| Java | `ci-java.yml` / `java-conformance`, `ci-java.yml` / `java-self-tests-windows` | Maven build, vectors, API snapshot, self-tests on Linux and Windows |
| Rust | `ci-rust.yml` / `rust-conformance` | cargo test (default and http-ureq), conformance vectors, API snapshot, gate regressions |
| C | `ci-native.yml` / `c-conformance` | API snapshot, CMake build, ctest, sanitizer build and focused tests, installed C package consumer |
| C# | `ci-dotnet.yml` / `csharp-conformance` | C# build, vectors, API snapshot, core and Kelivela tests |
| Visual Basic | `ci-dotnet.yml` / `csharp-conformance` | VbSample executed against C# Core in the csharp-conformance job |
| PowerShell | `ci-dotnet.yml` / `powershell-core` | C# Core and PowerShell wrapper builds, conformance runs, C# tests, PowerShell tests/artifact checks and API snapshot |
| Shell | `ci-bridge.yml` / `bridge` | Go bridge tests, bridge CLI version, Shell and PowerShell wrapper load/version checks |
| PHP | `ci-php.yml` / `php-conformance` | vectors, API snapshot, native tests, plugin process and examples |
| Swift | `ci-swift.yml` / `swift-conformance` | packaged swift test, praxo-conformance run, API snapshot and artifact consumer |
| Julia | `ci-optional.yml` / `julia-conformance` | conformance vectors, API snapshot, native tests, parity check and package checks |
| R | `ci-optional.yml` / `r-conformance` | vectors, API snapshot, native and spec 0.4.0 tests and artifact consumer |
| Haskell | `ci-optional.yml` / `haskell-conformance` | run-tests.py (native tests, conformance vectors, API snapshot), artifact consumer, Cabal offline build |
| Fortran | `ci-native.yml` / `fortran-conformance` | run-tests.py (native tests, conformance vectors, API snapshot), artifact consumer, process plugin host |
| Lisp | `ci-core.yml` / `lisp-bridge` | bridge forwarding, UTF-8 JSON, errors, exit codes via bindings/lisp/test_bridge.py on Linux SBCL |
| JavaScript | `ci-typescript.yml` / `javascript-sample` | TypeScript build, Node sample and sample application runs |
| C++ | `ci-native.yml` / `cpp-conformance` | CMake build, ctest, installed C++ consumer, API snapshot, artifact consumer and plugin process |
| Dart | `ci-optional.yml` / `dart-conformance` | vectors, API snapshot, native tests, parity check and artifact consumer |
| Ruby | `ci-ruby.yml` / `ruby-conformance` | vectors, API snapshot, native tests, package build checks and examples |
| Kotlin | `ci-java.yml` / `kotlin-sample` | Kotlin sample compiled and run against Java Core |
| Scala | `ci-java.yml` / `scala-sample` | Scala sample run via scala-cli against Java Core |
| MATLAB | `ci-optional2.yml` / `matlab-conformance` | run-tests.py suite and API snapshot executed under GNU Octave on ubuntu-latest; native MATLAB runtime unverified |
| Octave | `ci-optional2.yml` / `octave-conformance`, `ci-optional2.yml` / `octave-package` | GNU Octave tests and API snapshot; package archive build and install smoke |
| Perl | `ci-optional2.yml` / `perl-conformance` | vectors, API snapshot, native tests, spec 0.4.0/parity and artifact consumer checks |
| Delphi | `ci-delphi.yml` / `delphi-conformance` | Linux FPC on ubuntu-latest: run-tests.py (native tests, API snapshot), artifact/HTTP consumers, OPM packaging regressions and consumers; Lazarus IDE/widgetsets and commercial Delphi unverified |
| OCaml / Caml | `ci-optional2.yml` / `ocaml-conformance`, `ocaml-package.yml` / `package` | bytecode native tests and artifact consumer on ubuntu-24.04; opam package lint/install and tests on OCaml 4.14.2 and 5.5.0 |
| Objective-C | `ci-optional2.yml` / `objc-conformance` | macOS CI (macos-latest, clang): run-tests.py (native tests, API snapshot), CocoaPods podspec test and artifact consumer |
| Elixir | `ci-elixir.yml` / `elixir-conformance` | API snapshot, native tests, conformance run, parity check and artifact consumer; OTP 29 + Elixir 1.20.4 |
| Nim | `ci-optional2.yml` / `nim-conformance` | package tests, API snapshot, conformance binary, native tests and plugin process; Nim 2.2.12 |
| V | `ci-optional2.yml` / `v-conformance` | package tests, API snapshot, conformance binary, native tests and artifact consumer; V 0.5.2 |
| D | `ci-optional2.yml` / `d-conformance` | package tests, native tests, conformance binary, plugin process tests and API snapshot |
| Erlang | `ci-erlang.yml` / `erlang-conformance` | run-tests.py, API snapshot, artifact consumer; OTP 29 |
| F# | `ci-dotnet.yml` / `csharp-conformance` | Praxo.FSharp.Sample executed against C# Core in the csharp-conformance job |
| Clojure | `ci-java.yml` / `clojure-sample` | Clojure sample and application runs against Java Core classes |
| OpenCL | `ci-native.yml` / `opencl-sample` | OpenCL C sample compile and execution on Linux PoCL using C Core JSON sources |
| Groovy | `ci-java.yml` / `groovy-sample` | Groovy sample run against Java Core classes |
| TCL | `ci-core.yml` / `tcl-bridge` | bridge forwarding, UTF-8 JSON, errors, exit codes via bindings/tcl/test_bridge.py |
| Zig | `ci-optional2.yml` / `zig-conformance` | conformance binary, module tests, API snapshot, artifact consumer and plugin process tests |
| Lua | `ci-lua.yml` / `lua-conformance` | package build checks, vectors, API snapshot, native tests and installed rock verification |
| COBOL | `ci-native.yml` / `cobol-conformance` | run-tests.py (native tests, conformance vectors, API snapshot), artifact consumer and plugin process tests |
| Prolog | `ci-core.yml` / `prolog-bridge` | bridge forwarding, UTF-8 JSON, errors, exit codes via bindings/prolog/test_bridge.py with SWI-Prolog |

All 43 released Matrix rows above have CI coverage. The six planned rows (Ada,
Mojo, Kotlin/Native, Gleam, Odin, Solidity) have no source release or CI job yet.

## Required Gates per Contract Tier

### Core

- All 11 groups in `spec/vectors`.
- API snapshot checked into the language tree.
- Parity inventory for the declared scope.
- CI job for build, vectors, and tests.
- Wire names preserve the Go casing, including `image_url` and `runId`.

### Wire

- `toolcall`, `jsonschema`, `plugin`, and the declared wire fixtures.
- No agent loop or provider adapter is implied.
- Error codes match `spec/wire/errors.json`.

### Bridge

- `spec/bridge.md` commands and JSON-Lines framing.
- Error codes and exit codes match the bridge contract.
- No rewriting of tool-call markup or policy decisions.

### Sample

- Compiles against the host package.
- Documented as a sample, not a contract implementation.

## Behavior Evidence Gates

- A wired language runs the shared Behavior Lab scenarios or records an explicit
  unsupported reason for each missing cell.
- Scenario-isolated evidence preserves authorization, lifecycle, cancellation,
  and ordering semantics. Native-suite coverage is recorded as suite evidence.
- New scenarios and new wired languages are demand-driven; unsupported cells stay
  explicit in the report and matrix.

## Toolchain Policy

Development toolchains may be installed in a developer-controlled directory.
The repository must not depend on a specific drive or user-specific install
path. CI installs the toolchain from the public distribution.

## Parity Layout

`spec/parity.md` remains the inventory for the original core languages. As new
languages land, per-language inventories are added under `spec/parity/` and the
linter enforces only the declared tier.

## Related Documents

- [Multilingual Core design](../docs/contributing/core-design.md)
- [Core support policy](../docs/languages/support.md)
- [Language implementation policy](../docs/contributing/language-policy.md)
