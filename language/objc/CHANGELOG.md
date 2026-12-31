# Objective-C Core Release Notes

## Unreleased

- Add native lifecycle-v1 observer hooks and bounded OTLP lifecycle adapter with topology, denial, retry, privacy, W3C/links and queue tests.

## 0.23.0 - 2026-12-31

Source tag `objc/v0.23.0`.

- Add the native SPEC `0.5.0` ExecutionCorrelation profile surface in
  `PraxoCorrelation.h`: snapshot/ref/causal validation and untrusted handling,
  run/action/attempt/retry/resume/link/domain-ref transitions, context
  resolution and projection, strict W3C observation codecs, envelope/worker/MCP
  propagation and adoption, product mappings, and
  `AGENT_CORRELATION_INVALID` / `AGENT_CORRELATION_CONFLICT` errors.
- Add the native fixture runner (`tests/correlation05.m`,
  `tests/correlation05_cor.m`) covering all 56 hand vectors and 24 COR
  scenarios.
- Keep published `api/0.22.1.txt` unchanged; record the new exported symbols in
  `api/0.5.0-correlation.symbols.txt` for a later version bump.

## 0.22.1 - 2026-12-30

Source tag `objc/v0.22.1`.

- Fix CocoaPods packaging to include the C Core bridge sources, public headers,
  private headers and `.inc` fragments required by `PraxoContract04*`; keep
  Objective-C `PraxoPluginProcess` excluded. `objc/v0.22.0` remains immutable.

## 0.22.0 - 2026-12-28

Source tag `objc/v0.22.0`.

- Add read-only execution correlation, including candidate runner visibility,
  reject malformed policy decisions and classify backend failures.
- Synchronize governed delegation cancellation state and suppress late canceled
  results; cancellation is not proof that external effects stopped.
- Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

## 0.21.0 - 2026-12-25

Source tag `objc/v0.21.0` (pushed).

- Bind `SPEC_VERSION` `0.4.0` with public native governance, portable configuration/MCP and governed delegation entry points.
- Add `PraxoContract04.h` and supporting bridge modules for strict config validation/assembly, owned/borrowed lifecycle cleanup, extension and MCP preflight, revision pinning, and strict delegation limits.
- Add governed delegation manager with node/reservation/task handles, inherited policies, frozen scope, shared budget ledger, cancellation and native worker threads through the repo C runtime.
- Harden `PXRAgentRun` approval snapshot integrity, edit reauthorization and policy backend error classification.
- Keep the legacy 0.3.0 shared loader bound to 0.3.0 and rejecting 0.4.0 documents.
- Verification: governance common=11, config manifest=40, scenarios=8, delegation traces=17 (46 steps), lifecycle/strictness=5, real Agent delegation tests=5 incl. concurrent admission admitted=4 denied=20, isolated staged-package artifact consumer with omission negative control, native CI executable suite and local DLL+ctypes no-executable evidence.

## 0.20.0 - 2026-12-23

Source tag `objc/v0.20.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.
- Reject HITL approval handlers that mutate the proposed tool call or its arguments after approval; the call fails with `AGENT_APPROVAL_DENIED` and zero tool effects.

## 0.19.0 - 2026-12-22

Source tag `objc/v0.19.0`.

- Classify default `NSURLConnection` transport failures with adapter error codes, enforce the request timeout deadline, and map MCP HTTP timeouts to `MCP_TIMEOUT`.
- Add default transport loopback fixtures for providers, MCP, Harmovela and OTel covering success, redirect refusal, response/error body limits and timeout classification.

## 0.18.0 - 2026-12-21

Source tag `objc/v0.18.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.17.0 - 2026-12-21

Source tag `objc/v0.17.0`.

- Add run-scoped execution deadlines, memory outcome ledger recording, and
  local secondary-error retention for governed candidate runs.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.
- Enforce the `praxo-re2-portable-v1` JSON Schema pattern profile with
  structural backtracking guards, rejecting unsupported syntax and pathological
  quantifier or nesting structures, and reject malformed schema shapes.
- Deliver OpenAI-compatible, Anthropic, and Gemini SSE delta callbacks
  incrementally on the default NSURLConnection transports instead of waiting for
  the full response body.

## 0.16.0 - 2026-12-20

Source tag `objc/v0.16.0`.

## 0.15.0 - 2026-12-19

Source tag `objc/v0.15.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.
- Add an optional PII-redacted event sink.

## 0.14.0 - 2026-12-18

Source tag `objc/v0.14.0`.

- Harden path link resolution, MCP stdio deadlines/process groups, HTTP response bounds/redirects, plugin timeouts, Gemini streaming, and POSIX test setup.

## 0.13.0 - 2026-12-13

Source tag `objc/v0.13.0`.

- Preflight experimental portable-config extensions before installing them, and
  add optional failure cleanup for already activated values. Cleanup errors do
  not replace the primary diagnostic; final teardown remains host-owned.
- No stable API or active wire contract change.

## 0.12.0 - 2026-12-12

Source tag `objc/v0.12.0`; CocoaPods publication is a separate step.

- Add an internal experimental portable-configuration loader in the test tree
  with duplicate-key detection, schema and semantics validation, declarative
  extensions, and tool scope.
- No stable public API or wire contract change.

## 0.11.0 - 2026-12-06

Source tag `objc/v0.11.0`; CocoaPods publication is a separate step. This release
promotes the governed entry to the `0.3.0` execution contract with
`SPEC_VERSION` `0.3.0`.

### Added

- Release `PraxoCandidate.h` with `PXRCandidateOptions` and
  `PXRCandidateRunner` as the stable governed entry.
- Require Policy and a declared tool scope at candidate run entry unless
  independently opted out, with explicit empty scope permitting zero tools.
- Snapshot all-registered tool names at assembly and freeze effective run
  configuration at each entry.
- Reconcile recorded `toolCalls` with final authorized ids, names and arguments
  after HITL and middleware edits and pair results by final id (EXEC-01).
- Apply one declared `modelMiddleware` ordering to streaming and non-streaming
  calls (EXEC-02).
- Observe every started batch outcome through `onToolResult` with a bounded
  `maxParallelTools` observer and keep the first error primary (EXEC-03).
- Check `cancellation` before model access and before terminal commit; pre-commit
  cancellation prevents completion and exactly one terminal event is delivered
  (EXEC-04).
- Keep the first primary error through `afterRun` cleanup and sink reporting
  failures (EXEC-05).
- Report `SINK_DELIVERY_FAILED` for `run.completed` delivery without emitting
  `run.failed` (EXEC-06).
- Add `PXRCandidateAssessEffects`, `PXRCandidateOutcomeCreate`,
  `PXRCandidateEffectCertaintyValues` and `PXRCandidateExecutionStateValues` for
  independent execution state, reason code and effect certainty (ERR-03).
- Add `PXRCandidateMetricLabels` for bounded metric labels (OBS-01).
- Add an isolated packaged allow/deny consumer under
  `language/objc/examples/consumer`.

### Compatibility

- `PXRAgentRun` remains the permissive legacy path. Adopting
  `PXRCandidateRunner` is explicit and can introduce earlier rejections. The
  conformance runner now targets `0.3.0`. No shared wire or Go API change.

## 0.10.0 - 2026-12-04

Source tag `objc/v0.10.0`.

- Add the optional KELIVELA sandbox adapter with `fs.read`, `fs.write`,
  `fs.list`, `fs.delete`, and `fs.execute`, a caller-supplied transport, and
  open/attach/close lifecycle handling. No shared wire change; `SPEC_VERSION`
  remains `0.2.0`.

## 0.9.0 - 2026-11-30

Source tag `objc/v0.9.0`.

- Merge surrogate pairs in JSON decoding and reject lone surrogates.

## 0.8.0 - 2026-11-26

Source tag `objc/v0.8.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.7.0 - 2026-11-20

Source tag `objc/v0.7.0`.

### Added

- `PXRPluginProcess` binds the C process host over JSON Lines with token
  authentication.
- Deterministic representative-chain example covering MCP, final-argument
  authorization, governed child delegation, OTel/Harmovela events, and an edited
  denial with zero effects.
- Advanced-delegation example plus six application-level governance checks.

## 0.6.0 - 2026-11-15

Source tag `objc/v0.6.0`.

### Added

- Human-in-the-loop interrupts: `PXRInterruptCreate`,
  `PXRInterruptDecisionCreate`, the `PXRInterrupt*` action constants,
  `PXRInterruptHandler`, `PXRInterruptApproval`, `PXRToolMiddleware`, and the
  `interruptOn`, `onInterruptDecision`, `onInterrupt`, and `middleware` agent
  options.
- Tool calls now emit `tool.interrupt` and support approve, edit, reject, and
  respond decisions. Edit reauthorizes replaced arguments before the effect.
- `options[@"policy"]` is now invoked with an action dictionary for
  `model.generate`, the original `tool.invoke`, and edited or middleware-modified
  tool calls. Policy blocks return `PXRDecisionCreate(...)`.
- `language/go/examples/hitl/` with approve and edited-argument denial scenarios.

### Changed

- Core `Praxo*.h` and `Praxo*.m` files moved from `language/objc/` to
  `language/objc/src/`. Update direct source builds to add `-Ilanguage/objc/src`
  and prefix core source paths with `src/`. CocoaPods consumers are unaffected.

## 0.5.0 - 2026-11-15

Source tag `objc/v0.5.0`.

### Added

- `PXRAgentOptionsCreate` now defaults the `requirePolicy` and
  `requireToolScope` options to `NO`.
- `requirePolicy` rejects a run without a `policy` hook.
- `requireToolScope` rejects a run without a non-empty `toolSelection` set.
- Both guards are opt-in and default to disabled.

## 0.4.0 - 2026-11-13

Source tag `objc/v0.4.0`.

### Added

- OpenTelemetry OTLP/HTTP sink over an injected `PXROtelTransport`.
- Retriever document/query/limit seam with `PXDocument` and `PXRetriever`.
- Synchronous subagent delegation seam with `PXRSubagentRun`.

## 0.3.1 - 2026-11-12

Source tag `objc/v0.3.1`.

### Fixed

- Guard the stdio MCP transport with `TARGET_OS_IPHONE` so the pod builds for
  iOS; stdio remains available on macOS and other Foundation platforms, while
  iOS uses the HTTP transport.

## 0.3.0 - 2026-11-12

Source tag `objc/v0.3.0`.

### Added

- MCP Streamable HTTP (2025-03-26) transport and client support.
