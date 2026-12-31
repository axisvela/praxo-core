# C Core Release Notes

## Unreleased

## 0.31.0 - 2026-12-31

Source version `0.31.0`.

- Add Core lifecycle observation hooks (`include/praxo_lifecycle.h`) with
  run/policy/modelAction/modelAttempt/toolAction/toolAttempt start/end events,
  correlation/action/attempt IDs, bounded outcomes and bounded error
  classification. `PxAgentOptions` appends `on_lifecycle` and `lifecycle_ctx`;
  existing positional initializers remain valid. Core imports no telemetry
  adapter.
- Add the transport-seam OTel `lifecycle-v1` adapter
  (`include/praxo_otel_lifecycle.h`) producing OTLP/HTTP JSON spans and
  lifecycle metrics (`praxo.execution.runs`, `praxo.execution.run.duration`,
  `praxo.execution.attempts`), strict W3C `traceparent`/`tracestate`
  inject/extract helpers with baggage excluded, default correlation-ID privacy
  and bounded metric labels. Lifecycle mode does not emit legacy event spans
  or the legacy `praxo.execution.failures` metric; transport failures are
  recorded internally and never fail agent execution. Existing `PxOtelSink`
  behavior is unchanged.
- Add `tests/test_lifecycle_otel.c` covering Core observers, policy denial,
  tool failure, cancellation, span topology/links/status/privacy, metrics,
  non-blocking transport errors, validation, and W3C propagation.
- Add the SPEC `0.5.0` execution correlation profile native C surface in
  `include/praxo_correlation.h`: snapshot/ref/link validation, execution
  transitions and context resolution, W3C observation and bounded envelope/
  worker/MCP propagation, adoption, and product reference mappings, with
  `AGENT_CORRELATION_INVALID`/`AGENT_CORRELATION_CONFLICT` fail-closed errors.
- Add `tests/test_correlation05.c` covering all 56 `spec/contract-0.5.0`
  correlation/propagation/mapping vectors and all 24 `cor.json` model
  scenarios.
- Keep published `api/*.txt` snapshots untouched; record the new header and
  exported symbols in `API-0.5.0-SYMBOLS.md` for the next version bump. The C
  API snapshot check is expected to stay stale until that bump.

## 0.30.1 - 2026-12-30

Source version `0.30.1`.

- Replace the correlation concurrency test's POSIX barrier with a mutex/condition
  barrier supported by macOS. Keep concurrent correlation assertions instead of
  skipping the test. Runtime declarations and SPEC `0.4.0` are unchanged.
- Keep `c/v0.30.0` immutable; this patch corrects its source-test portability.

## 0.30.0 - 2026-12-28

Source version `0.30.0`.

- Add read-only execution correlation, including candidate runner visibility.
- Align governed delegation cancellation, late-result suppression and bounded
  close reporting; cancellation is not runner-exit or remote-effect confirmation.
- Cover policy backend failures with zero unauthorized tool effects.
  Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

## 0.29.1 - 2026-12-27

Source version `0.29.1`.

- Enable MSVC UTF-8 source/execution encoding and C11 atomics for MSVC C targets by adding `/utf-8` and `/experimental:c11atomics` alongside `/std:c11` for `cl.exe`, so `config04`/`delegation04` atomics and UTF-8 string-literal tests compile under Visual Studio MSVC (fixes xmake Windows MSVC build of `0.29.0`; `c/v0.29.0` tag remains immutable).
- Add an MSVC Windows C build and test job to `ci-native.yml` so Visual Studio `cl.exe` builds are covered in CI.
- Fix a stack use-after-scope in `tests/test_config04.c` where `only_list` was declared inside an `if` block but stored into `state.caps` for use after the block ended; hoist it to loop-body scope alongside `default_caps` so MSVC Release optimization and stack reuse cannot overwrite the dangling pointer.

## 0.29.0 - 2026-12-25

Source version `0.29.0`; `SPEC_VERSION` `0.4.0`.

- Migrate active `PRAXO_SPEC_VERSION` to `0.4.0` and run conformance vectors through the `0.4.0` catalog directory (`spec/vectors`).
- Add public native `0.4.0` portable configuration and host-bound MCP support in `include/praxo_config04.h`: strict bounded UTF-8 JSON parsing with duplicate-key and non-finite/overflow rejection, native `v1.schema.json` and semantic validation, native preflight before owned transport opening, owned lease cleanup with bounded waits and preserved primary diagnostics, borrowed-resource ownership preservation, idempotent release, and frozen revision/tool-scope assembly running on `px_agent_run`. The legacy `0.3.0` shared portable loader keeps its `0.3.0` contract binding and rejects `0.4.0` documents.
- Add public native `0.4.0` governed delegation in `include/praxo_delegation04.h`: strict limits/depth parsing, a root-owned mutex-protected shared budget ledger with single-admission `childRuns` accounting, non-refunded started budgets and one-shot reservations, inherited frozen tool scope and policy narrowing, bounded worker queue with queued and in-flight cancellation, wrapping real governed `px_agent_run` child runs.
- Run all eleven common `spec/contract-0.4.0/governance.json` vectors through the real C agent loop covering final reauthorization, approval snapshot integrity, HITL edit reauthorization and policy failure fail-closed behavior; the Go-only `on-tool-call` seam vector remains explicitly skipped.
- Retain `PRAXO_EXECUTION_SPEC_VERSION` `0.3.0` for the existing governed execution-candidate surface (`GOV-01..05`, `EXEC-01..06`).

## 0.28.0 - 2026-12-23

Source version `0.28.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.
- Reject HITL approval handlers that mutate the proposed tool call or its arguments after approval; the call fails with `AGENT_APPROVAL_DENIED` and zero tool effects.

## 0.27.0 - 2026-12-21

Source version `0.27.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.26.0 - 2026-12-21

Source version `0.26.0`.

- Add execution deadlines, outcome ledger recording, and local secondary-error retention to agent and candidate runs.

- Enforce the `praxo-re2-portable-v1` JSON Schema pattern profile with
  structural backtracking guards, reject unsupported syntax and malformed
  schema shapes, and keep the pattern matcher in internal parser/matcher units.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.

## 0.25.0 - 2026-12-20

Source version `0.25.0`.

- Add `PxOpenAIStreamChunk`, `PxOpenAIChunkTransport`, and
  `px_openai_generate_stream_chunks` for interruptible chunked SSE transport
  delivery with incremental `on_delta` callbacks while retaining final response
  reassembly and the existing complete-response transport seam.

## 0.24.0 - 2026-12-20

Source version `0.24.0`.

## 0.23.0 - 2026-12-19

Source version `0.23.0`.

- Add `PxStreamPart`, `PxStreamObserver`, and `PxAgentOptions.on_stream` typed run-stream projections (values, messages, tasks, updates, checkpoint) with `STREAM_DELIVERY_FAILED` classification in the governed path.

## 0.22.0 - 2026-12-19

Source version `0.22.0`.

- Add `px_sink_pii_redacted` to wrap an event sink and redact copied event data before delivery.
- Add `px_tool_spec` and advertise filtered `PxAgentOptions.tools` specs to model callbacks and provider adapters.
- Align JSON Schema subset validation beyond shared vectors.

## 0.21.0 - 2026-12-18

Source version `0.21.0`.

- Harden JSON/schema bounds, PII/provider streams, lexical path authorization, plugin quoting/timeouts, and Android API 28 clock handling.

## 0.20.1 - 2026-12-15

Source version `0.20.1`; released contract `SPEC_VERSION` `0.3.0`.

- Fix the non-Windows portable clock fallback by preferring
  `clock_gettime(CLOCK_REALTIME)` and avoiding `timespec_get` on Android, where
  it requires API level 29.
- Compile-verify the C library with the Android NDK for API level 28.
- No stable public API or active wire contract change.

## 0.20.0 - 2026-12-13

Source version `0.20.0`.

- Preflight experimental portable-config extensions before installing them, and
  add optional failure cleanup for already activated values. Cleanup errors do
  not replace the primary diagnostic; final teardown remains host-owned.
- No stable API or active wire contract change.

## 0.19.0 - 2026-12-12

Source version `0.19.0`; released contract `SPEC_VERSION` `0.3.0`.

- Add an internal experimental portable-configuration loader under
  `src/portable_config.c` with strict duplicate-key scanning, schema and
  semantics validation, declarative extensions, and tool scope.
- No stable public API or wire contract change.

## 0.18.0 - 2026-12-06

Source version `0.18.0`; released contract `SPEC_VERSION` `0.3.0`. The repository
release binding in `spec/implementation-bindings.json` and the
`spec/languages.md` matrix are updated by the release operator and are not
changed here.

- Promote the governed execution entry to the stable public API in
  `include/praxo_execution.h`: `px_candidate_agent_run`,
  `PxCandidateControls`, `PxCandidateFailure`, `px_candidate_boundary`,
  `px_candidate_classify`, and `px_candidate_failure_project`. The legacy
  `px_agent_run` permissive compatibility default is unchanged.
- Record final authorized tool calls into conversation history so assistant
  proposals and tool result IDs match, without mutating the model proposal
  (EXEC-01).
- Add the declared model middleware seam (`PxModelMiddleware`,
  `PxModelMiddlewareEntry`, `PxAgentOptions.model_middleware`) and apply the same
  ordering in streaming and non-streaming calls (EXEC-02).
- Observe every started batch outcome through `PxAgentOptions.on_tool_result`
  and `PxToolError`; the first tool failure stays primary (EXEC-03, EXEC-05).
- Define cancellation and terminal commit ordering: pre-commit cancellation
  prevents completion, committed `run.completed` is not overwritten, and exactly
  one terminal event is delivered (EXEC-04).
- Report `run.completed` delivery failure separately through
  `PxAgentOptions.deliver_event` and `PxCandidateControls.on_delivery_failure`
  without emitting an opposite `run.failed` (EXEC-06).
- Add `PxExecutionOutcome` (`state`, `reason`, `effect_certainty` in `committed`,
  `no-effect`, `unknown`, and retry authorization) and the bounded metric label
  allowlist (`code`, `category`, `operation`) as ERR-03 and OBS-01 helpers.
- Add `tests/test_execution_contract.c` as
  `praxo-c-execution-contract-tests` in CTest, covering EXEC-01 through EXEC-06,
  ERR-03 and OBS-01. Promote `api/0.18.0.txt` with the new stable symbols; the
  default `api-snapshot.py --check` passes. See [CANDIDATE.md](CANDIDATE.md) for
  migration and remaining limits.

## 0.17.0 - 2026-12-04

Source tag `c/v0.17.0`; xmake remains `0.16.0`.

- Add the optional KELIVELA sandbox adapter in `src/kelivela.c` with
  `px_kelivela_open`, `px_kelivela_attach`, `px_kelivela_tools`, and
  `px_kelivela_invoke`, plus caller-supplied transport and base64 helpers. No
  shared wire change; `SPEC_VERSION` remains `0.2.0`.

## 0.16.0 - 2026-11-30

Source tag `c/v0.16.0`.

- Bound process-plugin frames and tool-call parsing, and reject non-finite usage before casting.

## 0.15.0 - 2026-11-29

Source tag `c/v0.15.0`.

### Security

- Bound JSON parser string allocation to the literal span, grow arrays and
  objects geometrically, reject truncated Unicode escapes without reading past
  the input, reject nesting deeper than 256 containers, and cap total nodes and
  duplicate-key work.
- Keep the public `px_arr_push` and `px_obj_set` builders safe for callers that
  supply their own `items`/`pairs` storage; only the parser uses the private
  geometric growth path.
- Cover a truncated JSON response through the C++ process wrapper so the shared
  C parser rejection is exercised from C++.

## 0.14.0 - 2026-11-26

Source tag `c/v0.14.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.13.0 - 2026-11-20

Source tag `c/v0.13.0`.

### Fixed

- Replace the POSIX process-host placeholder with `posix_spawnp` supervision,
  poll-based response deadlines, bounded socket writes without SIGPIPE, and
  child termination/reaping. This also enables C-host bindings on Linux.
- Keep remote error codes valid after freeing the response JSON arena and free
  the host allocation when the startup health check fails.
- Enable process-host assertions in release builds and give CTest an explicit
  Python interpreter, fixture working directory, and test timeout.

## 0.12.0 - 2026-11-19

Source tag `c/v0.12.0`.

### Added

- Process plugin host over JSON-Lines stdio on Windows and POSIX, with token
  authentication, health handshake, invocation timeout, and typed call errors.
- `praxo_plugin_process.h` public API.

## 0.10.0 - 2026-11-15

Source tag `c/v0.10.0`.

### Added

- `PxAgentOptions.require_policy` rejects a run without an `authorize` policy
  hook.
- `PxAgentOptions.require_tool_scope` rejects a run with an empty
  `allowed_tools` list.
- Both guards are opt-in and default to `false`.
- Transport-seam Anthropic Messages and Gemini generateContent model adapters.

## 0.9.0 - 2026-11-13

Source release tag `c/v0.9.0`.

### Added

- OpenTelemetry OTLP/HTTP event sink over a caller-supplied transport.
- Document retriever seam (`PxDocument`, `PxRetriever`, `px_retrieve`).
- Synchronous subagent seam (`px_subagent_run`); no portable thread manager.

## 0.8.0 - 2026-11-13

Source release tag `c/v0.8.0`.

### Added

- Transport-seam MCP client with initialize, paginated tool listing,
  duplicate-tool and repeated-cursor rejection, tool calls, and close.

## 0.6.0 - 2026-11-02

### Added

- Human-in-the-loop interrupt decisions through
  `PxAgentOptions.interrupt_on`, `interrupt_on_count`, and `on_interrupt`.
- `PxInterruptDecision` supports approve/edit/reject/respond decisions.
  Interrupted calls emit `tool.interrupt`; edited arguments are reauthorized.
- API snapshot `api/0.6.0.txt`.

### Compatibility

- Existing `PxAgentOptions` positional initializers remain valid; new fields are
  appended and default to zero or NULL.

## 0.5.0 - 2026-11-01

Source release tag `c/v0.5.0`.

### Added

- `PxAgentOptions.max_parallel_tools` with bounded parallel tool execution.
- Unix uses pthread workers with per-thread arenas and a JSON result boundary.
- Windows keeps the sequential path.
- API snapshot `api/0.5.0.txt`.
- Parallel design and limits documented in [PARALLEL.md](PARALLEL.md).

### Compatibility

- Existing `PxAgentOptions` positional initializers remain valid; the field is
  appended and defaults to zero.
- Parallel execution requires thread-safe tool callbacks. Cancellation does not
  preempt an already-running batch.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.4.0 - 2026-11-01

Source release tag `c/v0.4.0`.

### Added

- Cooperative cancellation through `PxAgentOptions.cancelled`.
- Streaming model hook through `generate_stream` and `on_delta`.
- `px_parse_sse_stream` for OpenAI-compatible SSE streams.
- Behavior coverage for model/tool cancellation, stream callback failures,
  truncated streams, and half packets.
- API snapshot `api/0.4.0.txt`.

### Compatibility

- Existing `PxAgentOptions` positional initializers remain valid; new fields are
  appended and default to zero.
- Parallel tools remain unsupported: PxArena is not thread-safe, and per-thread arenas plus result serialization are not implemented.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.3.0 - 2026-11-01

Source release tag `c/v0.3.0`.

### Added

- Policy authorization callback for tool invocation.
- Ordered middleware hooks for before-run, after-run, and before-tool.
- Final tool-name allowlist checks and reauthorization of middleware changes.
- Lifecycle cleanup for startup failures, after-run continuation, and fail-closed
  cleanup errors.
- Native-suite coverage for fractional integer schema validation, Unicode string
  length, nested PII tool history, and isolated call-limit state.
- API snapshot `api/0.3.0.txt`.

### Compatibility

- Existing `PxAgentOptions` positional initializers remain valid; new fields are
  appended and default to zero.
- Parallel tools, cancellation, streaming callbacks, and SSE validation remain
  unsupported.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.2.0

Previous source release tag `c/v0.2.0`. See the repository
[changelog](../../CHANGELOG.md) for earlier history.
