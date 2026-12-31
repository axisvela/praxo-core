# Nim Core Release Notes

## Unreleased

- Add lifecycle-v1 observer hooks and OTLP lifecycle adapter with bounded queue, strict propagation and privacy; add lifecycle tests to the normal suite and refresh API snapshots.

## 0.23.0 - 2026-12-31

Source tag `nim/v0.23.0`.

- Add the native SPEC `0.5.0` ExecutionCorrelation profile surface under
  `praxo/correlation/` (`api.nim`): snapshot/ref/causal validation and untrusted
  handling, run/action/attempt/retry/resume/link/domain-ref transitions,
  context resolution and projection, strict W3C observation codecs,
  envelope/worker/MCP propagation and adoption, product mappings, and
  `AGENT_CORRELATION_INVALID` / `AGENT_CORRELATION_CONFLICT` errors.
- Add the native vector and COR runner (`tests/spec05_run.nim`,
  `tests/spec05_cor.nim`) covering all 56 hand vectors and 24 COR scenarios,
  wired into `tests/run_tests.nim`.
- Keep published `api/0.22.0.txt` unchanged; record the new exported symbols in
  `api/0.5.0-correlation.symbols.txt` for a later version bump.
- Fix governed delegation worker lifecycle in `praxo.contract04.delegation_agent`: workers wait on `workCond` instead of 1-2 ms busy polling, task completion clears the retained `TaskParams04` model/session/closure references to break `DelegationManager04` reference cycles, and `closeDelegation04` cancels queued tasks with zero runner entry, rejects new launches after close, broadcasts waiters, joins every spawned worker, and is idempotent.
- Add `language/nim/config.nims` to select `--mm:atomicArc` for Nim 2 package builds because default ORC/ARC non-atomic reference counting is unsafe for references shared with delegation worker threads; external projects compiling with `--mm:orc` or `--mm:arc` remain unsupported for concurrent delegation and should pass `--mm:atomicArc`.
- Add `language/nim/tests/spec04_worker_lifecycle.nim` covering 50 launch/close cycles, 20 paused-queue close cycles with zero runner entry and post-close launch rejection, and close joining an in-flight worker while preserving its terminal result.

## 0.22.0 - 2026-12-28

Source tag `nim/v0.22.0`.

- Add read-only execution correlation, including candidate runner visibility.
- Suppress late governed results after cancellation rather than publishing
  completion; cancellation is not proof of remote-effect rollback.
- Cover legacy and final candidate policy backend failures before tool effects.
  Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

## 0.21.0 - 2026-12-25

Source tag `nim/v0.21.0` (pushed); registry publication remains separate and unrecorded.

- Bind `SPEC_VERSION` `0.4.0` with public native entry points for approval integrity/governance, portable configuration/MCP and governed delegation.
- Add `praxo.contract04` modules: `meta` (version constants), `sha256`, `json_strict`, `config_schema`, `config_validate`, `config_types`, `lifecycle`, `config_assembly`, `delegation_types`, `delegation` and `delegation_agent`.
- Harden `praxo.agent` approval snapshot integrity and final reauthorization (`AGENT_APPROVAL_DENIED` on callback mutation; original approved snapshot executes once or explicit HITL edit reauthorizes) and policy backend error classification (`POLICY_ERROR`).
- Keep the legacy 0.3.0 loader (`praxo.experimental.portable_shared_config`) bound to 0.3.0 and rejecting 0.4.0 documents.
- Verification: governance common=11, config manifest=40, scenarios=8, delegation traces=17 (46 steps), lifecycle/strictness=8, real Agent delegation=12 incl. concurrent admission (4 admitted / 20 denied), isolated packaged artifact consumer with omission negative control, native tests on GitHub CI and local no-executable DLL evidence.

## 0.20.0 - 2026-12-23

Source tag `nim/v0.20.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.
- Add local HTTP fixtures for default provider generation and Harmovela/OTel event transports.
- Reject HITL approval handlers that mutate the proposed tool call or its arguments after approval; the call fails with `AGENT_APPROVAL_DENIED` and zero tool effects.

## 0.19.0 - 2026-12-21

Source tag `nim/v0.19.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.18.0 - 2026-12-21

Source tag `nim/v0.18.0`.

- Add run-scoped execution deadlines, bounded outcome ledger recording, and
  secondary-error retention to the candidate runner.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.
- Deliver OpenAI-compatible, Anthropic, and Gemini SSE delta callbacks
  incrementally on the default HTTP transport instead of waiting for the full
  response body.

## 0.17.0 - 2026-12-20

Source tag `nim/v0.17.0`.

## 0.16.0 - 2026-12-19

Source tag `nim/v0.16.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.
- Add an optional PII-redacted event sink.

## 0.15.0 - 2026-12-18

Source tag `nim/v0.15.0`.

- Resolve path links, bound HTTP/MCP reads and TLS identity checks, reject redirects, and initialize connection handles before cleanup.

## 0.14.0 - 2026-12-13

Source tag `nim/v0.14.0`.

- Preflight experimental portable-config extensions before installing them, and
  add optional failure cleanup for already activated values. Cleanup errors do
  not replace the primary diagnostic; final teardown remains host-owned.
- No stable API or active wire contract change.

## 0.13.0 - 2026-12-12

Source tag `nim/v0.13.0`. The Nimble package version is `0.13.0`; the shipped
contract remains `SPEC_VERSION` 0.3.0.

- Add an internal experimental portable-configuration loader under
  `src/praxo/experimental/` with strict duplicate-key/UTF-8 scanning, schema and
  semantics validation, declarative extensions, and tool scope.
- No stable public API or wire contract change.

## 0.12.0 - 2026-12-06

Source tag `nim/v0.12.0`. The Nimble package version is `0.12.0`; the shipped
`SPEC_VERSION` binding is `0.3.0`.

- Release the previously opt-in `praxo/candidate` surface as the governed
  execution contract 0.3.0 entry. A missing Policy rejects with
  `AGENT_POLICY_REQUIRED` and an omitted tool scope rejects with
  `AGENT_TOOL_SCOPE_REQUIRED` unless independently and explicitly opted out.
  Explicit empty scope is valid and permits zero tools; `allRegisteredTools`
  snapshots registry names at assembly and every run revalidates and copies the
  effective configuration.
- Add finite boundary classification with stable code/category/operation, local
  native causes retained on `CandidateError`, and an allowlisted
  `{code, category, operation}` projection for `run.failed`.
- EXEC-01: rewrite recorded assistant tool calls to the final authorized
  name/id/arguments and pair results by effective id without mutating proposals.
- EXEC-02: compose the same declared model middleware ordering for streaming and
  non-streaming calls.
- EXEC-03: observe every started tool batch outcome after an earlier failure while
  keeping the first error primary.
- EXEC-04: check pre-commit cancellation and deliver exactly one terminal event;
  committed completion is not overwritten.
- EXEC-05: preserve the first primary error across secondary cleanup, observation
  and reporting failures.
- EXEC-06: a failed `run.completed` delivery reports `SINK_DELIVERY_FAILED`
  without emitting an opposite `run.failed`.
- ERR-03: add `ExecutionOutcome` and effect certainty in `committed`,
  `no-effect` or `unknown`; a code never authorizes retry.
- OBS-01: add bounded `metricLabels` limited to `code`, `category` and
  `operation`.
- Promote the released API snapshot to `api/0.12.0.txt`, which now includes the
  governed and execution symbols. The default and `--candidate` snapshot checks
  agree at the same version. See [CANDIDATE.md](CANDIDATE.md).

## 0.11.0 - 2026-12-04

Source tag `nim/v0.11.0`.

- Include the KELIVELA sandbox adapter and example. No shared wire change;
  `SPEC_VERSION` remains `0.2.0`.

## 0.10.0 - 2026-11-30

Source tag `nim/v0.10.0`.

- Copy tool arguments into `tool.call` events so an event sink cannot change the
  arguments that execute.

## 0.9.0 - 2026-11-29

Source tag `nim/v0.9.0`.

### Security

- Guard startup event failures before entering the agent loop.

## 0.8.0 - 2026-11-26

Source tag `nim/v0.8.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.7.0 - 2026-11-20

Source tag `nim/v0.7.0`.

### Added

- `plugin_process.start` binds the C process host over JSON Lines with
  token authentication.
- Deterministic representative-chain example covering MCP, final-argument
  authorization, governed child delegation, OTel/Harmovela events, and an edited
  denial with zero effects.
- Advanced-delegation example plus six application-level governance checks.

## 0.6.0 - 2026-11-15

Source tag `nim/v0.6.0`.

### Added

- Human-in-the-loop interrupts: `Interrupt`, `InterruptDecision`,
  `InterruptHandler`, `InterruptApproval`, the `INTERRUPT_*` actions,
  `AgentOptions.interruptOn`, `onInterruptDecision`, and `onInterrupt`.
- `AgentOptions.middleware` with `ToolMiddleware` before-tool hooks.
- Tool calls now emit `tool.interrupt` and support approve, edit, reject, and
  respond decisions. Edit reauthorizes replaced arguments before the effect.
- `language/go/examples/hitl/` with approve and edited-argument denial scenarios.

### Changed

- `Policy` now receives the full `Action` (`kind`, `sessionId`, `toolName`,
  `arguments`) and returns a `Decision` instead of a boolean. This is a breaking
  change for policy hooks and is intended for the next minor release.

## 0.5.0 - 2026-11-15

Source tag `nim/v0.5.0`.

### Added

- `AgentOptions.requirePolicy` rejects `runAgent` when no policy hook is
  configured.
- `AgentOptions.requireToolScope` rejects `runAgent` when `allowedTools` is
  empty.
- Both guards are opt-in and default to `false`.

## 0.4.0 - 2026-11-13

Source tag `nim/v0.4.0`.

### Added

- Transport-seam OpenTelemetry OTLP/HTTP sink `newOtelSink` with allowlisted
  event data, deterministic trace and span IDs, and bounded `OTEL_HTTP` errors.
- Document retriever seam with `Document`, `Retriever`, `FuncRetriever`, and
  `retrieveDocuments`; negative limits raise `RETRIEVER_INVALID`.
- Synchronous subagent delegation seam with `SubagentRequest`, `SubagentResult`,
  `SubagentTask`, and `subagentRun`; invalid parent session or agent IDs raise
  `SUBAGENT_INVALID`.

## 0.3.0 - 2026-11-12

Source tag `nim/v0.3.0`.

### Added

- Transport-seam MCP client with initialize handshake, paginated tool listing,
  duplicate tool and repeated cursor rejection, typed tool calls, and close.
