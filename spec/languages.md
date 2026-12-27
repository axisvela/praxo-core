# Language Support Matrix

**Contract:** `SPEC_VERSION` `0.4.0`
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

Historical public registry audit: 2026-11-26; current-state reconciliation:
2026-12-01 using existing publication records, not a new live audit. Published versions and evidence URLs are in
[Registry Publication Status](../docs/languages/registry-status.md); immutable
README/POM defects are in the [page audit](../docs/languages/registry-pages.md).
Matching versions do not establish page acceptance or consumer installation.
The historical Go audit's release docs used 2026-11-26 and its proxy timestamp
was 2026-11-25 UTC; those dates do not describe the current `v2.15.0` release.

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
| Go | Core (reference) | released | `go/v2.25.0` | reference | Reference implementation with safe-default policy/tool-scope guards; OpenAI-compatible, Anthropic, and Gemini adapters with SSE streaming; optional KELIVELA sandbox adapter source; portable configuration; execution contract 0.4.0; source tag `go/v2.25.0`; Go module proxy publishes `v2.24.0` |
| Python | Core | released | `python/v0.27.0` | complete | 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, OpenAI adapter, Harmovela sink, stdio MCP client, OpenTelemetry transport-seam sink, subagent delegation, retriever seam, and external policy decision service integration; OpenAI-compatible, Anthropic, and Gemini SSE streaming; execution contract 0.4.0; source tag `python/v0.27.0`; PyPI publishes `praxo-core==0.26.0` |
| TypeScript | Core | released | `typescript/v0.27.0` | complete | 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, OpenAI adapter, Harmovela sink, stdio MCP client, OpenTelemetry transport-seam sink, subagent delegation, retriever seam, and authenticated HTTP service with OIDC/JWKS; OpenAI-compatible, Anthropic, and Gemini SSE streaming; execution contract 0.4.0; source tag `typescript/v0.27.0`; npm publishes `@axisvela/praxo-core@0.26.0`; 0.17.0 adds portable configuration |
| Java | Core | released | `java/v0.27.0` | complete | 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, OpenAI adapter, Harmovela sink, stdio and Streamable HTTP MCP clients, OpenTelemetry transport-seam sink, subagent delegation, retriever seam, API snapshot, authenticated service example with CI-verified OIDC/JWKS, and OpenAI-compatible, Anthropic, and Gemini SSE streaming; execution contract 0.4.0; source tag `java/v0.27.0`; Maven Central publishes `com.axisvela:praxo-core:0.20.0`; 0.17.1 added portable configuration |
| Rust | Core | released | `rust/v0.26.0` | complete | 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, native tests, `tool.Gateway`, `jsonschema.Schema`, streaming/cancellation/parallel tools, optional `http-ureq` OpenAI-compatible HTTP client, Anthropic and Gemini SSE streaming, OpenTelemetry transport-seam sink, subagent delegation, retriever seam, a service example with OIDC/JWKS, and a compiler-derived API/parity gate; execution contract 0.4.0; source tag `rust/v0.26.0`; crates.io `praxo-core==0.26.0`; 0.17.0 adds portable configuration |
| C | Core | released | `c/v0.29.1` | complete | 11 vectors, safe-default policy/tool-scope guards, native tests; public Core API plus wire JSON primitives; policy/middleware/lifecycle, HITL interrupt decisions, cancellation, streaming, SSE, OpenAI-compatible and Anthropic and Gemini SSE streaming, MCP/OTel transport seams, retriever, synchronous delegation, bounded parallel tools (pthread on Unix; sequential on Windows); process plugin host; execution contract 0.4.0; source tag `c/v0.29.1`; xmake package praxo-core 0.16.0; vcpkg and Conan submissions open |
| C# | Core (.NET) | released | `csharp/v0.24.0` | complete | 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, API snapshot, OpenAI adapter, Harmovela sink, stdio MCP client, OpenTelemetry transport-seam sink, subagent delegation, retriever seam, authenticated service example with OIDC/JWKS, OpenAI-compatible, Anthropic, and Gemini SSE streaming, cancellation/parallel tools; execution contract 0.4.0; source tag `csharp/v0.24.0`; NuGet `Praxo.Core==0.24.0`; 0.16.0 adds portable configuration; `Praxo.Core.Kelivela==0.1.0`; README updated |
| Visual Basic | Sample (.NET) | released | `visual-basic/v0.10.0` | sample | VB.NET sample with explicit governed AgentOptions, policy, named tool scope and allow/deny zero-effect check; sample source version `0.10.0`; host `csharp/v0.24.0`; staged 0.4.0 source tag `visual-basic/v0.10.0` (tag not created, registry version unchanged); no separate package |
| PowerShell | Core (.NET) | released | `powershell/v0.20.0` | complete | C# shared-runtime Core wrapper with governed 0.4.0 options, explicit tool scopes, safe-default policy/tool-scope guards inherited from the C# Core, MCP, OTel, retriever, and delegation helpers; source `0.20.0`, PowerShell Gallery `praxo-core-ps==0.20.0` published; 11 vectors via C# Core; named EXEC-01..06, ERR, and OBS acceptance via C# delegation; PowerShell API snapshot/parity; agent loop delegated to C# Core; pushed 0.4.0 source tag `powershell/v0.20.0` (registry published version stated separately) |
| Shell | Bridge | released | `shell/v0.2.0` | complete | Wraps the bridge CLI reporting SPEC_VERSION 0.4.0; source version `0.2.0`; staged 0.4.0 source tag `shell/v0.2.0` (tag not created, registry version unchanged) |
| PHP | Core | released | `php/v0.26.0` | complete | 11 vectors, safe-default policy/tool-scope guards, HITL interrupts, API snapshot, streaming/cancellation/SSE, OpenAI-compatible and Anthropic and Gemini SSE streaming, caller-provided cooperative parallel tools, OpenTelemetry sink, synchronous delegation, retriever seam, and a service example with OIDC/JWKS; execution contract 0.4.0; source tag `php/v0.26.0`; Packagist `axisvela/praxo-core==0.26.0` |
| Swift | Core | released | `swift/v0.23.0` | complete | execution contract 0.4.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, XCTest, API snapshot, OpenAI-compatible and Anthropic and Gemini SSE streaming, stdio and Streamable HTTP MCP clients, OTel transport seam, retriever, synchronous delegation in monorepo source scope; source tag `swift/v0.23.0`; split SPM tag `0.23.0`; Swift Package Index `0.23.0` recorded 2026-12-26; consumer smoke and macOS runtime verification remain separate pending claims; pushed 0.4.0 source tag `swift/v0.23.0` (registry published version stated separately) |
| Julia | Core | released | `julia/v0.23.0` | complete | execution contract 0.4.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, JSON.jl, API snapshot, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel transport seam, retriever, synchronous delegation; source tag `julia/v0.23.0`; split tag `0.23.0` on PraxoCore.jl; General Registry registration withdrawn after upstream policy review; not registered; pushed 0.4.0 source tag `julia/v0.23.0` (registry published version stated separately) |
| R | Core | released | `r/v0.26.2` | complete | execution contract 0.4.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, base-R JSON, policy/middleware, HITL interrupts, safe-default policy/tool-scope guards, lifecycle cleanup, cancellation, streaming, SSE parser, bounded parallel tools, API snapshot; OpenAI-compatible and Anthropic and Gemini SSE streaming, Harmovela, stdio MCP, OpenTelemetry, retriever, and synchronous delegation seams; working source `0.26.2`; r-universe `praxocore==0.26.2`; CRAN not published; pushed 0.4.0 source tag `r/v0.26.2` (registry published version stated separately) |
| Haskell | Core | released | `haskell/v0.22.1` | complete | execution contract 0.4.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, native tests, API snapshot/parity, MCP/OTel transport seams, OpenAI-compatible and Anthropic and Gemini SSE streaming, retriever, synchronous delegation; GHC 9.12.2; source tag `haskell/v0.22.1`; Hackage publishes `praxo-core==0.22.1`; 0.15.2 adds public portable-configuration loader and assembly with sdist fixtures; path-policy helpers now require `IO`, see the Haskell changelog for migration; pushed 0.4.0 source tag `haskell/v0.22.1` (registry published version stated separately) |
| Fortran | Core | released | `fortran/v0.23.0` | complete | execution contract 0.4.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, safe-default policy/tool-scope guards, HITL interrupts, native tests, API snapshot; upstream RE2/Unicode patterns, cancellation, streaming, SSE, OpenAI-compatible and Anthropic and Gemini SSE streaming, MCP/OTel transport seams, retriever, synchronous delegation, and caller-provided batch tools; JSON/schema limits remain documented; pushed 0.4.0 source tag `fortran/v0.23.0` (registry published version stated separately) |
| Lisp | Bridge | released | `lisp/v0.2.0` | complete | SBCL bridge over the bridge CLI reporting SPEC_VERSION 0.4.0; forwarding, UTF-8, errors, and exit codes verified locally and in CI; source version `0.2.0`; staged 0.4.0 source tag `lisp/v0.2.0` (tag not created, registry version unchanged); consumer details pending |
| JavaScript | Sample (TypeScript) | released | `javascript/v0.9.0` | sample | Uses the TypeScript Core with explicit governed options, policy, named scope and allow/deny zero-effect sample check; sample source version `0.9.0`; host `typescript/v0.27.0`; staged 0.4.0 source tag `javascript/v0.9.0` (tag not created, registry version unchanged); no separate package |
| C++ | Core | released | `cpp/v0.24.1` | complete | execution contract 0.4.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, safe-default policy/tool-scope guards, HITL interrupts, core tests, API snapshot, middleware/lifecycle authorization, cancellation, streaming, SSE, OpenAI-compatible and Anthropic and Gemini SSE streaming, MCP/OTel transport seams, retriever, synchronous delegation, parallel tools, and run-scoped call limits; source tag `cpp/v0.24.1`; xmake package praxo-core-cpp 0.12.0; vcpkg and Conan submissions open; pushed 0.4.0 source tag `cpp/v0.24.1` (registry published version stated separately) |
| Dart | Core | released | `dart/v0.21.0` | complete | execution contract 0.4.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, core tests, API snapshot, OpenAI-compatible and Anthropic and Gemini SSE streaming, MCP, OTel, retriever, synchronous delegation; working source `0.21.0`, pub.dev `praxo_core==0.21.0`; 0.10.0 adds dartdoc coverage across the public API; pushed 0.4.0 source tag `dart/v0.21.0` (registry published version stated separately) |
| Ruby | Core | released | `ruby/v0.25.0` | complete | 11 vectors, safe-default policy/tool-scope guards, HITL interrupts, core tests, API snapshot, middleware/lifecycle authorization, cancellation, streaming, SSE, OpenAI-compatible and Anthropic and Gemini SSE streaming, parallel tools, run-scoped call limits, OpenTelemetry sink, subagent delegation, retriever seam, and a service example with OIDC/JWKS; execution contract 0.4.0; source tag `ruby/v0.25.0`; Ruby source repo `axisvela/praxo-core-ruby`; RubyGems `praxo-core==0.25.0` |
| Kotlin | Sample (JVM) | released | `kotlin/v0.11.0` | sample | Uses the Java Core with explicit governed options, policy, named scope and allow/deny zero-effect sample check; sample source version `0.11.0`; host `java/v0.27.0`; staged 0.4.0 source tag `kotlin/v0.11.0` (tag not created, registry version unchanged); no separate package |
| Scala | Sample (JVM) | released | `scala/v0.11.0` | sample | Uses the Java Core with explicit governed options, policy, named scope and allow/deny zero-effect sample check; sample source version `0.11.0`; host `java/v0.27.0`; staged 0.4.0 source tag `scala/v0.11.0` (tag not created, registry version unchanged); no separate package |
| MATLAB | Core | released | `matlab/v0.22.0` | complete | execution contract 0.4.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, native tests, API snapshot/parity, MCP transport-seam client, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel, retriever, synchronous delegation; source tag `matlab/v0.22.0`; MATLAB File Exchange `185166` publishes `0.10.0`, citation `0.10.0`; shared policy hardening verified only under Octave; broad compatibility labels and MATLAB runtime unverified; pushed 0.4.0 source tag `matlab/v0.22.0` (registry published version stated separately) |
| Octave | Core | released | `octave/v0.22.0` | complete | execution contract 0.4.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, native tests, API snapshot/parity, MCP transport-seam client, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel, retriever, synchronous delegation under GNU Octave 11.3.0; source tag `octave/v0.22.0`; Octave Packages publishes `0.15.0`; 0.21.0 package PR #913 open; shared path-policy hardening; pushed 0.4.0 source tag `octave/v0.22.0` (registry published version stated separately) |
| Perl | Core | released | `perl/v0.21.0` | complete | execution contract 0.4.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, API snapshot, OpenAI/Anthropic/Gemini/MCP/Harmovela, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel, retriever, synchronous delegation; working source `0.21.0`, CPAN `Praxo-Core==0.21.0`; 0.12.3 adds portable configuration; distribution root package `Praxo::Core`; 0.9.0 adds examples, tutorials, reference-application status, and community to README.pod; pushed 0.4.0 source tag `perl/v0.21.0` (registry published version stated separately) |
| Delphi | Core | released | `delphi/v0.22.0` | complete | execution contract 0.4.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, native tests, API snapshot/parity, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel, retriever, synchronous delegation; src layout; published 0.12.2 GitHub OPM assets; source tag `delphi/v0.22.0`; portable configuration; OPM 0.15.0.0 listed; 0.22.0 OPM zip/json on GitHub release; FPC 3.2.2 Windows i386 only; Lazarus IDE/widgetsets and commercial Delphi unverified; pushed 0.4.0 source tag `delphi/v0.22.0` (registry published version stated separately) |
| OCaml / Caml | Core | released | `ocaml/v0.23.0` | complete | execution contract 0.4.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, native tests, API snapshot/parity, MCP transport-seam client, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel transport seam, retriever, synchronous delegation, process plugin host; OCaml 4.14.2 bytecode; module `Praxo_core`; opt-in middleware integrated; not published to opam; resubmission pending; pushed 0.4.0 source tag `ocaml/v0.23.0` (registry published version stated separately) |
| Objective-C | Core | released | `objc/v0.21.0` | complete | execution contract 0.4.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, native tests, API snapshot/parity, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel, retriever, synchronous delegation; working source `0.21.0`, published `0.1.1`; opt-in middleware integrated; Windows GNUstep and macOS CI; pushed 0.4.0 source tag `objc/v0.21.0` (registry published version stated separately) |
| Elixir | Core | released | `elixir/v0.25.0` | complete | execution contract 0.4.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, safe-default policy/tool-scope guards, HITL interrupts, native tests, API snapshot/parity, policy/middleware/lifecycle, cancellation, streaming, SSE, OpenAI-compatible and Anthropic and Gemini SSE streaming, parallel tools, run-scoped call limits, OpenAI-compatible, Harmovela, stdio MCP, OpenTelemetry, subagent delegation, and retriever adapters; working source `0.25.0`, Hex `praxo_core==0.25.0`; 0.13.0 adds a KELIVELA sandbox adapter and example without changing `SPEC_VERSION`; pushed 0.4.0 source tag `elixir/v0.25.0` (registry published version stated separately) |
| Nim | Core | released | `nim/v0.21.0` | complete | execution contract 0.4.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, native tests, API snapshot/parity, MCP transport-seam client, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel, retriever, synchronous delegation; source tag `nim/v0.21.0`; opt-in middleware integrated; pushed 0.4.0 source tag `nim/v0.21.0` (registry published version stated separately) |
| V | Core | released | `v/v0.21.0` | complete | execution contract 0.4.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, native tests, API snapshot/parity, MCP transport-seam client, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel, retriever, synchronous delegation; opt-in middleware integrated; split repo `axisvela/praxo-core-v`; VPM 0.11.0 published; source tag `v/v0.21.0`; 0.21.0 index pending; pushed 0.4.0 source tag `v/v0.21.0` (registry published version stated separately) |
| D | Core | released | `d/v0.21.0` | complete | execution contract 0.4.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, API snapshot, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel, retriever, synchronous delegation; working source `0.21.0`; DUB/code.dlang.org `praxo-core==0.21.0`; pushed 0.4.0 source tag `d/v0.21.0` (registry published version stated separately) |
| Erlang | Core | released | `erlang/v0.24.0` | complete | execution contract 0.4.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, safe-default policy/tool-scope guards, HITL interrupts, native tests, API snapshot/parity, policy/middleware/lifecycle, cancellation, streaming, SSE, parallel tools, run-scoped call limits, OTel, retriever, synchronous delegation; OpenAI-compatible and Anthropic and Gemini SSE streaming; OTP 29; working source `0.24.0`, Hex `praxo_core_erlang==0.24.0`; 0.12.0 adds a KELIVELA sandbox adapter without changing `SPEC_VERSION`; pushed 0.4.0 source tag `erlang/v0.24.0` (registry published version stated separately) |
| Ada | Core | planned | none | planned | Native loop target; GNAT toolchain; consumer and maintainer required |
| Mojo | Core | planned | none | planned | Native loop target; toolchain and CI maturity gate |
| Kotlin/Native | Core | planned | none | planned | High-value mobile/desktop/native ecosystem; current JVM sample reuses Java Core and a native loop requires a named consumer and maintainer |
| Gleam | Core | planned | none | planned | Type-safe BEAM ecosystem; shared-runtime decision with Erlang/Elixir and a named consumer and maintainer required |
| Odin | Core | planned | none | planned | Native systems and edge target; requires a named consumer and maintainer |
| F# | Sample (.NET) | released | `fsharp/v0.10.0` | sample | F# consumer sample with explicit governed options, policy, named scope and allow/deny zero-effect check; sample source version `0.10.0`; host `csharp/v0.24.0`; staged 0.4.0 source tag `fsharp/v0.10.0` (tag not created, registry version unchanged); no separate package |
| Clojure | Sample (JVM) | released | `clojure/v0.11.0` | sample | Clojure consumer sample with explicit governed options, policy, named scope and allow/deny zero-effect check; sample source version `0.11.0`; host `java/v0.27.0`; staged 0.4.0 source tag `clojure/v0.11.0` (tag not created, registry version unchanged); no separate package |
| Solidity | Wire | planned | none | planned | Candidate contract integration; scope and technical limitations require investigation |
| OpenCL | Sample | released | `opencl/v0.11.0` | sample | Compute integration sample using the C Core JSON API and checking SPEC_VERSION 0.4.0; sample source version `0.11.0`; host `c/v0.29.1`; staged 0.4.0 source tag `opencl/v0.11.0` (tag not created, registry version unchanged); no separate package |
| Groovy | Sample (JVM) | released | `groovy/v0.11.0` | sample | Groovy consumer sample with explicit governed options, policy, named scope and allow/deny zero-effect check; sample source version `0.11.0`; host `java/v0.27.0`; staged 0.4.0 source tag `groovy/v0.11.0` (tag not created, registry version unchanged); no separate package |
| TCL | Bridge | released | `tcl/v0.2.0` | complete | Tcl 8.6 wrapper over the bridge CLI reporting SPEC_VERSION 0.4.0; forwarding, UTF-8, errors, and exit codes tested locally and in CI; source version `0.2.0`; staged 0.4.0 source tag `tcl/v0.2.0` (tag not created, registry version unchanged); package-registry publication pending |
| Zig | Core | released | `zig/v0.22.0` | complete | execution contract 0.4.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, HITL interrupts, safe-default policy/tool-scope guards, API snapshot, OpenAI-compatible and Anthropic and Gemini SSE streaming, OTel, retriever, synchronous delegation; working source `0.22.0`; `zig/v0.1.0` remains wire; pushed 0.4.0 source tag `zig/v0.22.0` (registry published version stated separately) |
| Lua | Core | released | `lua/v0.22.0` | complete | 11 vectors, safe-default policy/tool-scope guards, HITL interrupts, core tests, API snapshot, middleware/lifecycle authorization, cancellation, streaming, SSE, OpenAI-compatible and Anthropic and Gemini SSE streaming, batch tool dispatch, OpenTelemetry sink, retriever seam, and synchronous delegation; working source `0.22.0-1` (rock revision for `lua/v0.22.0`), rockspec `0.22.0-1`; LuaRocks `praxo-core==0.22.0-1`; release workflow; execution contract 0.4.0 |
| COBOL | Core | released | `cobol/v0.20.0` | complete | execution contract 0.4.0 (EXEC-01..06, ERR-03, OBS-01); 11 vectors, safe-default policy/tool-scope guards, HITL interrupts, native/contract tests, API snapshot; MCP, Harmovela, OpenAI-compatible (including SSE streaming via a caller-supplied delta program), Anthropic (including SSE streaming), Gemini, OTel, retriever, and synchronous delegation transport seams; caller-owned scoped registries and native behavior coverage; pushed 0.4.0 source tag `cobol/v0.20.0` (registry published version stated separately) |
| Prolog | Bridge | released | `prolog/v0.2.0` | complete | SWI-Prolog wrapper over the bridge CLI reporting SPEC_VERSION 0.4.0; forwarding, UTF-8, errors, and exit codes tested; source version `0.2.0`; staged 0.4.0 source tag `prolog/v0.2.0` (tag not created, registry version unchanged) |

## CI Coverage

| Language | CI job | Scope |
| --- | --- | --- |
| Go | `test` | matrix OS, test/vet/build |
| Python | `python-conformance` | vectors, parity, API snapshot, unittest |
| TypeScript | `typescript-conformance` | build, vectors, parity, API snapshot, node:test |
| Java | `java-conformance` | Maven build, vectors, API snapshot, self-tests |
| Rust | `rust-conformance` | cargo test, vectors, compiler-derived API snapshot/parity, gate regressions |
| C | `c-conformance` | CMake build, 11 vectors, API snapshot, public Core API tests, MCP tests, inventory negative controls, installed-library consumer |
| C# / VB.NET | `csharp-conformance` | build, vectors, API snapshot, core tests, VB sample |
| PHP | `php-conformance` | vectors, API snapshot, native tests |
| Ruby | `ruby-conformance` | 11 vectors, API snapshot, native tests |
| Lua | `lua-conformance` | 11 vectors, API snapshot, native tests |
| Dart | `dart-conformance` | 11 vectors, API snapshot, tests |
| Zig | `zig-conformance` | 11 vectors, API snapshot, tests |
| D | `d-conformance` | 11 vectors, API snapshot, tests |
| JavaScript | `javascript-sample` | TypeScript build + Node sample |
| C++ | `cpp-conformance` | CMake build, 11 vectors, API snapshot, native tests, MCP tests |
| Perl | `perl-conformance` | 11 vectors, API snapshot, tests |
| Swift | `swift-conformance` | swift test, 11 vectors, API snapshot |
| Julia | `julia-conformance` | Julia tests, 11 vectors, API snapshot |
| R | `r-conformance` | R tests, 11 vectors, API snapshot |
| PowerShell Core | `powershell-core` | C# Core build, 11 vectors, C# behavior tests, PowerShell API snapshot, wrapper smoke tests |
| PowerShell Bridge | `release-powershell-bridge` | bridge tests, bundled Linux/Windows/macOS binaries, PowerShell Gallery publication |
| Shell / PowerShell Bridge | `bridge` | bridge tests, both wrappers |
| Fortran | `fortran-conformance` | native tests, 11 vector groups, API snapshot, installed RE2 bridge and Unicode tests; MCP transport-seam tests |
| COBOL | `cobol-conformance` | 11 vectors, API snapshot, native/behavior/SSE/tooling/MCP tests |
| Haskell | `haskell-conformance` | 11 vectors, native tests, source API/parity, Cabal build |
| Delphi / Free Pascal | `delphi-conformance` | 11 vectors, native tests, source API/parity, OPM packaging regressions and raw/declared compiled-unit allow/deny; FPC 3.2.2 Windows i386 evidence; Lazarus IDE/widgetsets and commercial Delphi unverified |
| OCaml | `ocaml-conformance` | 11 vectors, native tests, source API/parity; local OCaml 4.14.2 bytecode and Linux CI verified; `ocamlopt` unverified |
| Objective-C | `objc-conformance` | 11 vectors, native tests, source API/parity; local clang + GNUstep verified; macOS CI verified |
| Elixir | `elixir-conformance` | 11 vectors, API snapshot, native tests; OTP 29 + Elixir 1.20.4 |
| Erlang | `erlang-conformance` | 11 vectors, native tests, API snapshot/parity, OTP 29 |
| Nim | `nim-conformance` | 11 vectors, API snapshot, tests; Nim 2.2.12 |
| V | `v-conformance` | 11 vectors, API snapshot, tests; V 0.5.2 |
| Lisp | `lisp-bridge` | forwarding, UTF-8 JSON, errors, exit codes; local SBCL 2.6.9 and Linux CI verified; staged source tag `lisp/v0.2.0` |
| Tcl | `tcl-bridge` | forwarding, UTF-8 JSON, errors, exit codes; local Tcl 8.6; staged source tag `tcl/v0.2.0` |
| Prolog | `prolog-bridge` | forwarding, UTF-8 JSON, errors, exit codes; SWI-Prolog; staged source tag `prolog/v0.2.0` |
| MATLAB | `matlab-conformance` | 11 vectors, native tests, source API/parity; MATLAB runtime unverified |
| Octave | `octave-conformance`, `octave-package` | 11 vectors, native tests, source API/parity; Octave package archive install smoke |
| Further languages | none yet | planned; gate depends on declared tier |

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
