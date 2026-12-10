# SDK Deep Dive 2026-12

Per-language engineering review of the main Core SDKs against the Go reference.
This page complements [Framework Audit 2026-12](framework-audit-2026-12.md).

- Audit date: 2026-12-10
- Contract baseline: `SPEC_VERSION` `0.3.0`
- Languages covered: Java, Python, TypeScript, Rust, Ruby, PHP, C#, C, C++, Swift,
  Dart, Julia
- Data source: source inspection, `spec/parity/*.md`, `spec/languages.md`, and the
  local API snapshots. LOC figures are approximate non-blank line counts and
  exclude build output, vendored dependencies, examples, tutorials, and
  applications unless stated otherwise.

## How to read this page

For current source API forms and migration boundaries, see the
[Governance API guide](../../guides/governance-api.md). This audit is a historical
inventory, not a claim that every later source edit passed runtime checks.

`complete` maturity in `spec/languages.md` means the SDK passes its declared-scope
gate (11 vector groups, API snapshot, parity inventory, CI). It does **not** mean
every `spec/parity` row is `parity`, and it does not mean full Go feature parity.
Each section separates:

- **Delivered**: implemented and tested for the declared scope.
- **Parity gaps**: rows marked `partial` or `planned` in the parity inventory.
- **Risks**: divergences an adopter should verify before relying on them.

## Review Corrections

- Context offload is implemented in Python, TypeScript, Java, and Rust. The
  original Rust-only claim was incorrect; interface existence does not establish
  identical behavior or fresh runtime verification.
- Julia `julia/v0.13.0` is correctly bound to `0.3.0` in
  `spec/implementation-bindings.json`. Earlier prose confused stale inventory
  notes with the authoritative binding; no binding repair is implied.
- A historical `planned` parity row is an inventory/coverage status, not proof
  that no implementation exists. Keep those historical statuses distinct from
  source capabilities rather than rewriting the inventory as if revalidated.
- The Java MCP documentation has already been corrected to describe stdio and
  Streamable HTTP; the earlier README finding is not an open documentation gap.
- Java's final governance tests, including response-schema isolation,
  conformance/parity and API checks passed on JDK 25 using the existing launcher
  workaround after initial timeouts.
  Swift follow-up evidence is module compilation only, not XCTest execution or
  runtime conformance. The `Verify` commands below are check instructions, not a
  record of fresh successful execution for every SDK.
- Historical `internal/spec` counts can include cached results. They are not a
  fresh guarantee for current source edits or packaged artifacts.

## Shared findings across the SDKs

1. **Governed defaults differ by language.** Rust defaults to governed
   (`AgentOptions::new` with a separate `legacy()`). Python and TypeScript default
   to governed through an explicit `governed`/`legacy` flag. Ruby, PHP, C, C++,
   Swift, Dart, and Julia expose a governed "candidate/runner" path but keep the
   plain agent constructor permissive.
2. **"Streaming" is mostly provider-level SSE plus stream-kind constants.** No
   SDK exposes the full agent-level typed stream projection set that Go does; the
   `stream` vector only checks the kind list.
3. **Memory and retriever are seams.** They are exported but generally not wired
   into the agent options; consumers wire them through middleware or external code.
4. **Checkpoint is partially portable.** Python has the richest model
   (`Checkpoint`, `RunSnapshot`, `EffectCursor`, `Store`); TypeScript and Java
   expose only `Allowlist`/`Envelope`; most others expose `CheckpointAllowlist`.
   None ships a concrete durable store.
5. **Plugin WASM host is absent everywhere.** Manifest validation accepts `wasm`
   and `container` entrypoints, but only the process host exists.
6. **Context offload coverage varies.** Python, TypeScript, Java, and Rust expose
   offload support; other reviewed SDKs do not expose the same Go-style seam.
7. **Parallelism varies.** Rust, Ruby, Java, C#, C (Unix), and C++ use real
   threads/tasks; Swift, Dart, and Julia treat `maxParallelTools` as a sequential
   bounded batch; PHP delegates parallelism to a caller-supplied batch invoker;
   C uses pthread only on Unix and is sequential on Windows.
8. **MCP transport coverage varies.** Python, TypeScript, Java, C#, Swift, and Dart
   ship stdio and Streamable HTTP; Rust and Ruby ship stdio plus an HTTP client;
   C, C++, and Julia expose only a transport seam.
9. **Registry publication lags source** for most languages (see the registry
   status page). This is an adoption risk, not a code-quality defect.

## Java

- Package: `com.axisvela:praxo-core`; source/tag `java/v0.16.1`; Maven Central
  publishes `0.16.0` bound to an older contract.
- Source ~7.3k LOC, tests ~4.2k LOC; 11 vector groups covered.
- Entry: `com.axisvela.praxo.agent.Agent` with `AgentOptions`. Governed by default
  (policy + tool scope required); escape with `legacy=true` or
  `AgentOptions.legacy(model)`.
- Delivered: HITL (approve/edit/reject/respond), cancellation
  (`CancellationToken`), parallel tools via virtual threads, context
   compaction/summarizer/offload, structured output, middleware, process plugin host,
  async delegation (`Future.cancel(true)`), retriever, in-memory memory, event
  sinks/OTel, stdio + Streamable HTTP MCP, OpenAI-compatible/Anthropic/Gemini SSE.
- Parity gaps (`spec/parity/parity` is `partial` for): model, tool, jsonschema,
  agent, agent/types, agent/context, agent/middleware, event, memory, checkpoint.
  `pkg/agent/delegation`, `pkg/retriever`, `pkg/plugin`, `pkg/vfs`, `pkg/scheduler`,
  `pkg/flow`, etc. are marked `planned` even where a seam exists.
- Risks:
   - The earlier MCP README mismatch is corrected; source and documentation now
     describe stdio and Streamable HTTP.
  - `tool.SpecProvider` is discovered by reflection (`spec()` method), not an
    interface; fragile under JPMS strong encapsulation.
  - Parity maps `agent.New` to `Agent.create`, which is not exposed; only the
    constructor exists.
  - Checkpoint is only `Allowlist`; no `Checkpoint`/`Store`.
- Verify: `mvn -q -DskipTests test-compile`, `java -cp target/classes
  com.axisvela.praxo.conformance.Run`, `ApiSnapshot --check`.

## Python

- Package: `praxo-core`; source `python/v0.16.0`; PyPI publishes `0.14.0`.
- Source ~6.5k LOC, tests ~4.0k LOC; 11 vector groups covered.
- Entry: `praxo.Agent` with `AgentOptions`. Governed by default
  (`governed=True`); escape with `legacy=True`/`governed=False`.
- Delivered: HITL, parallel tools (`asyncio.gather` + semaphore), context
  compaction/offload, structured output, middleware, process plugin host,
  delegation, retriever, in-memory memory, event sinks/OTel, stdio + Streamable
  HTTP MCP, OpenAI-compatible/Anthropic/Gemini SSE.
- Parity gaps: same package set as TypeScript (see below); delegation, retriever,
  plugin host, vfs, scheduler etc. are `planned` despite seams existing.
- Risks:
  - **No first-class cancellation API**; relies on external `asyncio` task
    cancellation, so provider HTTP calls may not stop promptly.
  - Memory/store and `StreamPart` are not re-exported at top level.
  - Checkpoint is the richest of the SDKs but still has no concrete store.
  - Shipped `examples/live-model/.venv` pollutes recursive tooling.
- Verify: `python conformance/run.py`, `python -m unittest discover -s tests`,
  `python api-snapshot.py --check`, `python api-signatures.py --check`.

## TypeScript

- Package: `@axisvela/praxo-core`; source/tag `typescript/v0.16.0`; npm matches
  source (best-aligned registry state).
- Source ~6.1k LOC (excluding conformance), tests ~3.9k LOC; 11 vector groups.
- Entry: `new Agent(options)`. Governed by default (`governed ?? true`); escape
  with `legacy: true`.
- Delivered: HITL, cancellation (`AbortSignal`), parallel tools, compaction/offload,
  structured output, middleware, process plugin host, delegation, retriever,
  memory, event sinks/OTel, stdio + Streamable HTTP MCP, SSE adapters.
- Parity gaps: same as Python; checkpoint is only `Allowlist`/`Envelope` (weaker
  than Python).
- Risks:
  - `SubagentManager.cancel()` only sets status; it does not abort the runner
    promise, so work can continue after cancellation.
  - CommonJS only; no ESM build.
  - Streaming is callback-only; the stream vector only checks kind constants.
- Verify: `npm run build`, `npm run conformance`, `npm run api:check`,
  `node --test tests/all.test.js`.

## Rust

- Crate: `praxo-core`; source/tag `rust/v0.16.0`; crates.io matches.
- Source ~8.8k LOC (includes conformance), tests ~3.8k LOC; 11 vector groups.
- Entry: `AgentOptions::new(model)`; **governed by default**, legacy via
  `AgentOptions::legacy(model)`.
- Delivered: HITL, cancellation, thread-based parallel tools, compaction **and
   offload**, structured output, middleware, process
  plugin host, delegation, retriever, memory, checkpoint, event sinks/OTel, MCP
  stdio + HTTP client, OpenAI-compatible (`http-ureq` optional), Anthropic, Gemini
  SSE, and `tool.Gateway`.
- Parity gaps: only `tool.SpecProvider` is `planned`; no `partial` rows — the
  cleanest parity inventory in this set.
- Risks:
  - `Registry::specs()` hardcodes `parameters: None, risk: None`, so tools cannot
    publish JSON-schema parameters or risk metadata to the model.
  - `GatewayTool::invoke` passes an empty token, dropping per-tool authorization.
  - WASM is manifest-only.
- Verify: `cargo test`, `cargo run --quiet --bin conformance`,
  `python api-snapshot.py --check`.

## Ruby

- Gem: `praxo-core`; source/tag `ruby/v0.15.0`; RubyGems `0.14.0`.
- Source ~3.5k LOC, tests ~2.0k LOC; 11 vector groups.
- Entry: permissive `Praxo::Agent::Runner` by default; governed path is
  `Praxo::Candidate::Runner` (policy + scope required).
- Delivered: HITL, cancellation, thread-based parallel tools, compaction,
  structured output, middleware, process plugin host, async delegation,
  retriever, memory, checkpoint allowlist, event sinks/OTel, MCP stdio + HTTP,
  OpenAI-compatible/Anthropic/Gemini SSE.
- Parity gaps (all `partial`, no `planned`): `event.Sink` (MultiSink),
  `StatusCancelled`, `OnStream`, `MaxParallelTools`, jsonschema.
- Risks:
  - **`Runtime::MultiSink` lets the first raised exception abort later sinks** —
    same short-circuit concern as Go's `MultiSink`.
  - No context offloader or model summarizer (budget/marker compaction only).
  - Legacy is the default path; governed safety only on `Candidate::Runner`.
  - Parallel tools rely on caller-managed thread safety.
- Verify: `ruby conformance/run.rb`, `ruby api-snapshot.rb --check`,
  `ruby tests/run.rb`.

## PHP

- Package: `axisvela/praxo-core`; source/tag `php/v0.16.0`; Packagist `0.15.0`.
- Source ~4.8k LOC, tests ~2.5k LOC, conformance ~0.8k LOC; 11 vector groups.
- Entry: permissive one-argument `new Agent($options)`; governed path is
  `new Agent($options, new ExecutionControls(...))`, validated at run time.
- Delivered: HITL, cancellation, caller-cooperative parallel tools, compaction,
  structured output, middleware, process plugin host, synchronous delegation,
  retriever, memory, checkpoint allowlist, event sinks/OTel, MCP stdio + HTTP,
  OpenAI-compatible/Anthropic/Gemini SSE, plus execution-contract types
  (`ExecutionFailure`, `EffectEvidence`, `ExecutionOutcome`).
- Parity gaps (all `partial`): toolcall parse/strip/input, jsonschema,
  manifest, `agent.New`, `Result`, `StructuredOutput`, `Options`, `ToolRegistry`,
  and `Agent.Run`.
- Risks:
  - Governed guarantees only apply when the caller supplies `ExecutionControls`;
    the one-arg constructor is permissive, and policy/scope errors surface at
    `run`, not construction.
  - Two-pass construction (early return, then `runInternal` rebuilds a configured
    agent) is subtle; candidate instance has uninitialized typed properties that
    are only safe because they are never used directly.
  - Parallel tools and thread safety are the caller's responsibility.
  - No offloader; synchronous delegation.
- Verify: `php conformance/run.php`, `conformance/run.php --check-api`,
  `php tests/run.php`, `php tests/candidate.php`.

## C#

- Package: `Praxo.Core`; source `csharp/v0.15.1`; NuGet `0.14.0`.
- Source ~5.9k LOC, tests ~3.8k LOC, conformance ~1.0k LOC; 11 vector groups.
- Entry: `new Agent(AgentOptions)`. Governed by default (policy + scope required);
  escape with `AgentOptions.Legacy(model)`.
- Delivered: HITL, `CancellationToken`, parallel tools (`SemaphoreSlim` +
  `Task.Run`), compaction/summarizer, structured output, middleware, process
  plugin host, async delegation, retriever, memory, checkpoint allowlist,
  event sinks/OTel, stdio + Streamable HTTP MCP, all three providers with SSE.
- Parity gaps (all `partial`, no `planned`): toolcall parse/strip/input,
  jsonschema, manifest, `agent.New`, `Result`, `StructuredOutput`.
- Risks:
  - No Go-style offloader (summarizer only).
  - Adapters are synchronous `IModel` over `HttpClient`; no native async model API.
  - Version drift csproj `0.15.1` vs documented NuGet `0.14.0`.
  - WASM is manifest-only.
- Verify: `dotnet run --project Praxo.Conformance`,
  `dotnet run --project Praxo.Tests`, `-- --check-api`.

## C

- Package: static library; source/tag `c/v0.18.0`; xmake `praxo-core 0.16.0`.
- Source ~8.3k LOC + 0.3k public headers, tests ~4.4k LOC; 11 vector groups.
- Entry: function-based `px_` API over an arena. Legacy `px_agent_run`;
  governed `px_candidate_agent_run` with `PxCandidateControls` (policy + scope
  required by default).
- Delivered: HITL, cancellation callback, compaction, structured output,
  middleware, process plugin host (Windows + POSIX), retriever, memory,
  checkpoint allowlist, event sinks/OTel, provider adapters with SSE,
  synchronous delegation, bounded parallel tools.
- Parity gaps (all `partial`): model message/request/response/usage, tool/registry,
  path checker (lexical only), context budget/estimate, agent/options/new, stream
  kinds, toolcall input, jsonschema, call-limit middleware.
- Risks:
  - **No framework tool registry**; `allowed_tools` is a caller-supplied name
    snapshot and `invoke` is the sole dispatcher.
  - Text-only context messages; rich content blocks rejected.
  - **Parallel tools are pthread-only on Unix; sequential on Windows.**
  - Path policy is lexical, no symlink/real-path containment.
  - Parity prose says "no cancellation" but the code implements `cancelled` —
    stale documentation.
  - Version inconsistencies across `VERSION`, parity header, and matrix note.
- Verify: `cmake -S . -B build && cmake --build build`, `ctest`,
  `python api-snapshot.py --check`.

## C++

- Package: static library; source/tag `cpp/v0.14.0`; xmake `0.12.0`.
- Source ~2.4k headers + ~2.4k impl, tests ~3.5k LOC; 11 vector groups.
- Entry: `praxo::Agent` (permissive) and governed `praxo::candidate::Runner` with
  `ExecutionControls`.
- Delivered: HITL, cancellation, `std::async` parallel tools, compaction,
  structured output, middleware, process host (bridges C), retriever, memory,
  checkpoint allowlist, event sinks/OTel, OpenAI-compatible/Anthropic/Gemini SSE.
- Parity gaps (all `partial`): `StatusCancelled`, `OnStream`, `MaxParallelTools`,
  jsonschema, and a `SPEC-01` capability claim.
- Risks:
  - **`ProcessPluginHost` is header-only and bridges the C library, but the C++
    CMake target does not link the C core and `tests/plugin_process.cpp` is not
    registered** — this path can be untested/unresolved unless the consumer links
    C explicitly.
  - Header-heavy adapters raise compile time and expose behavior as header ABI.
  - Delegation is synchronous; MCP is a transport seam only; no WASM/offloader.
  - Governed defaults are opt-in on the direct `Agent` path.
- Verify: `cmake -S . -B build && cmake --build build`, `ctest`,
  `python api-snapshot.py --check`.

## Swift

- Package: SwiftPM; source/tag `swift/v0.13.0`; split SPM tag `0.11.0`;
  Swift Package Index `0.9.0`.
- Source ~4.6k LOC, tests ~2.3k LOC, conformance ~0.4k LOC; 11 vector groups.
- Entry: governed `CandidateRunner(CandidateOptions)` (policy + scope required);
  legacy `Agent(AgentOptions)` is permissive.
- Delivered: HITL, cancellation (candidate callback), compaction, structured
  output helper, middleware, process plugin host, delegation, retriever, memory,
  checkpoint allowlist, event sinks/OTel, stdio + Streamable HTTP MCP, all three
  providers with SSE.
- Parity gaps (`partial`): `StreamPart`, jsonschema, `StatusCancelled`,
  `MaxParallelTools`.
- Risks:
  - **Three version surfaces** (source `0.13.0`, split `0.11.0`, SPI `0.9.0`) and
    SPI re-indexing pending.
  - `Package.swift` declares only `.macOS(.v13)`; macOS runtime unverified.
  - `StructuredOutput`/PII/call-limit/tool-selection are exported but not
    auto-wired into the loop.
  - **`maxParallelTools` is a sequential batch observer**, not a scheduler.
  - No offloader/WASM.
- Verify: `swift test`, `swift run praxo-conformance`,
  `python3 api-snapshot.py --check`.

## Dart

- Package: `praxo_core`; source/tag `dart/v0.11.0`; pub.dev `0.11.0` (aligned).
- Source ~5.6k LOC, tests ~2.6k LOC, conformance ~0.5k LOC; 11 vector groups.
- Entry: governed `CandidateRunner(CandidateOptions)`; legacy /`runAgent` is
  permissive.
- Delivered: HITL, cancellation (candidate), compaction, structured output
  helper, middleware, process plugin host, **async** delegation and retriever,
  memory, checkpoint allowlist, event sinks/OTel, stdio + Streamable HTTP MCP,
  all three providers with SSE.
- Parity gaps (`partial`): `StreamPart`, jsonschema.
- Risks:
  - **SSE is whole-body**: `parseSseResponse` splits an already-received body, so
    real token-by-token streaming depends on the transport contract.
  - `maxParallelTools` is a sequential batch.
  - `StructuredOutput`/PII/call-limit are helpers, not auto-merged.
  - pub.dev publication and tag-pattern/admin configuration are operational risks.
- Verify: `dart run conformance/run.dart`, `dart run test/run.dart`,
  `python api-snapshot.py --check`.

## Julia

- Package: `PraxoCore`; source/tag `julia/v0.13.0`; **not registered** (General
  Registry PR pending).
- Source ~3.8k LOC, tests ~1.8k LOC, conformance ~0.5k LOC; 11 vector groups.
- Entry: governed `Candidate.Runner(Candidate.Options(base; scope=...))`;
  legacy `Agent(AgentOptions)` is permissive but auto-merges middleware.
- Delivered: HITL, cancellation signal (candidate), compaction, **auto-wired**
  structured output/PII/call-limit/fallback, process plugin host, synchronous
  delegation and retriever, memory, checkpoint allowlist, event sinks/OTel,
  all three providers with SSE, and the richest middleware lifecycle.
- Parity gaps (`partial`): `StreamPart`, jsonschema.
- Risks:
   - **Inventory prose drift, not binding drift**: the authoritative
     `spec/implementation-bindings.json` correctly maps `julia/v0.13.0` to
     `0.3.0`; older `languages.md`/parity prose is not that binding. Pending PR
     number is inconsistent (`#176393` vs `#178224`).
  - **MCP is a transport-function seam only**; no bundled stdio/HTTP client.
  - Generic `generate_stream` buffers then emits once; the candidate flags the
    generic fallback as unsupported streaming.
  - **No parallel tool scheduling** (sequential comprehension).
  - Split test layout (`test/` vs `tests/plugin_process.jl`).
- Verify: `julia --project=language/julia
  language/julia/conformance/run.jl`, `.../test/runtests.jl`,
  `.../api-snapshot.jl --check`.

## Cross-SDK capability matrix

| Capability | Java | Python | TS | Rust | Ruby | PHP | C# | C | C++ | Swift | Dart | Julia |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Governed by default on primary ctor | Yes | Yes | Yes | Yes | No | No | Yes | No | No | No | No | No |
| HITL 4 actions | Yes | Yes | Yes | Yes | Yes | Yes | Yes | Yes | Yes | Yes | Yes | Yes |
| First-class cancellation | Yes | No | Yes | Yes | Yes | Yes | Yes | Yes | Yes | Cand. | Cand. | Cand. |
| Real parallel tools | Yes | Yes | Yes | Yes | Yes | Caller | Yes | Unix | Yes | Seq. | Seq. | No |
| Context offload | Yes | Yes | Yes | Yes | No | No | No | No | No | No | No | No |
| Process plugin host | Yes | Yes | Yes | Yes | Yes | Yes | Yes | Yes | Bridge | Yes | Yes | Yes |
| WASM plugin host | No | No | No | No | No | No | No | No | No | No | No | No |
| Async delegation | Yes | Yes | Weak | Sync | Yes | Sync | Yes | Sync | Sync | Sync | Yes | Sync |
| MCP stdio + HTTP | Yes | Yes | Yes | HTTP cli | HTTP cli | Yes | Yes | Seam | Seam | Yes | Yes | Seam |
| Checkpoint model > Allowlist | No | Yes | No | No | No | No | No | No | No | No | No | No |
| 11 vector groups | Yes | Yes | Yes | Yes | Yes | Yes | Yes | Yes | Yes | Yes | Yes | Yes |

## Recommendations

1. Align the governed-default story: document clearly that Ruby, PHP, C, C++,
   Swift, Dart, and Julia require the candidate/runner path for safe defaults,
   and consider making the safe path the default in the next minor.
2. Decide whether agent-level typed stream projections are in scope; if yes, add
   a vector that exercises them so parity is real.
3. Fix the Rust `SpecProvider` gap so tools can advertise parameter schemas and
   risk, matching Go and the other SDKs.
4. Unify MCP transport coverage across C, C++, and Julia (ship stdio + HTTP or
   document the seam expectation in the language page).
5. Resolve Swift version drift, Julia inventory prose drift, and the C/C++
   source-tag inconsistencies before the next release audit.
6. Either register the C++ process-host test in CMake (linking the C core) or
   document that the bridge is consumer-linked.
7. Track registry lag per language against the support policy; prefer publishing
   the source tag before advertising capability.
