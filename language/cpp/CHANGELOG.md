# C++ Core Release Notes

## Unreleased

## 0.26.0 - 2026-12-31

Source tag `cpp/v0.26.0`.

- Add the SPEC `0.5.0` execution correlation profile in
  `include/praxo/correlation.hpp` under `praxo::correlation`: validated
  snapshot refs/links and transitions, W3C traceparent/tracestate observation
  propagation, bounded envelope/worker/MCP adoption, and product record
  mappings with `AGENT_CORRELATION_INVALID` /
  `AGENT_CORRELATION_CONFLICT` errors via `CorrelationError`.
- Add native `praxo-cpp-correlation05-tests` covering all 56 hand vectors and
  all 24 COR model scenarios. New exported symbols for the next API snapshot
  bump are recorded in `API-0.5.0-SYMBOLS.md`; `api/*.txt` snapshots remain
  unchanged and `api-snapshot.py --check` is expected to stay stale until the
  next version bump.
- Add Task 4 O3 `lifecycle-v1` observation hooks in `include/praxo/lifecycle.hpp`
  and `AgentOptions::lifecycle`: bounded run/policy/model/tool action and
  attempt start/end events with correlation IDs, timestamps, outcomes and
  bounded error classes, without prompts, arguments, results or raw messages.
- Add transport-seam `praxo::OtelLifecycle` and strict `praxo::W3cPropagator`
  in `include/praxo/otel_lifecycle.hpp`: OTLP/HTTP JSON spans on end with
  parent-child topology, opt-in correlation attributes, links, status mapping,
  non-blocking bounded errors, lifecycle metrics (`praxo.execution.runs`,
  `praxo.execution.run.duration`, `praxo.execution.attempts`), no legacy
  `praxo.execution.failures` metric, and legacy event projection dedup while
  keeping `OtelSink`/`OtelMetrics` behavior unchanged.
- Add native `praxo-cpp-lifecycle-otel-tests` covering core observer events,
  policy denial/failure outcomes, all six spans, topology, durations, links,
  W3C validation, privacy opt-in, metrics, non-blocking export, mode errors and
  legacy dedup. New exported symbols are recorded in `API-0.5.0-SYMBOLS.md`;
  `api/*.txt` snapshots remain unchanged.

## 0.25.0 - 2026-12-28

Source tag `cpp/v0.25.0`.

- Add read-only execution correlation, including candidate runner visibility.
- Suppress late governed results after cancellation and retain bounded close
  reporting. Cancellation is not runner-exit or remote-effect confirmation.
- Cover policy backend failures with zero unauthorized tool effects.
  Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

## 0.24.1 - 2026-12-27

Source tag `cpp/v0.24.1`.

- Rewrite `detail::only_keys` in `src/contract04_validation.cpp` without capturing a structured binding in a nested lambda so Android NDK Clang builds cleanly under `-std=gnu++20` (fixes xmake Android NDK build of `0.24.0`; `cpp/v0.24.0` tag remains immutable).
- Add an Android NDK C++ library build job to `ci-native.yml` to cover C++ cross-compilation with Clang.

## 0.24.0 - 2026-12-25

Source tag `cpp/v0.24.0`.

- Source-only release; source tag `cpp/v0.24.0` is pushed, and xmake registry
  publication remains `0.12.0`.
- Declare `SPEC_VERSION` `0.4.0` through `contract04::spec_version` and the
  conformance binding. Add public `contract04::governed_options`,
  `contract04::assemble`/`load`, `ConfigAssembly` and `DelegationManager`.
- Preserve approved target/arguments by private value snapshots, reauthorize
  explicit HITL edits, retain effective history IDs and fail policy exceptions
  closed with `AGENT_POLICY_FAILED`.
- Add strict configuration parsing, host-bound MCP preflight, frozen declared
  tool identities, extension verification, revision pins and reverse owned-lease
  cleanup. Optional present MCP identity/capability mismatches now reject;
  only optional absent bindings record a skip. MCP `catalog.v1` IDs are valid.
- Governed delegation requires explicit non-negative integer budgets and depth,
  immutable parent handles, inherited policies, atomic shared reservations,
  admission-before-queue and cancellation propagation. Started failures do not
  replenish sibling budgets.
- Migrate by opting into `praxo/contract04.hpp`, supplying explicit policy/scope,
  trusted bindings and delegation limits. Nested non-finite configuration values
  reject; no contract downgrade occurs. The legacy experimental `0.3.0` loader
  and historical candidate constant remain unchanged; no legacy ungoverned
  `SubagentManager` public symbol is exposed. The synchronous `subagent_run`
  helper seam remains as documented, and governed delegation is available
  through `contract04::DelegationManager`.
- Add native component and isolated CMake install consumer/omission suites.
  Final runtime and artifact acceptance is `blocked_by_user_no_exe`: after
  earlier native passes, the user prohibited generating new executables.
  The artifact attempt failed an imported-library origin assertion before
  consumer compilation; its correction and later changes are statically checked
  only. No packaged-artifact pass is claimed.

## 0.23.0 - 2026-12-23

Source tag `cpp/v0.23.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.

## 0.22.0 - 2026-12-21

Source tag `cpp/v0.22.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.21.0 - 2026-12-21

Source tag `cpp/v0.21.0`.

- Add run-scoped execution deadlines with `AGENT_DEADLINE_EXCEEDED`
  classification, bounded outcome ledger recording, and local secondary-error
  retention for cleanup, ledger, and reporting failures.
- Enforce the `praxo-re2-portable-v1` JSON Schema pattern profile with
  structural backtracking guards, rejecting unsupported syntax and
  pathological quantifier or nesting structures.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.

## 0.20.0 - 2026-12-20

Source tag `cpp/v0.20.0`.

- Add `OpenAICompatibleChunkCallback` and `OpenAICompatibleChunkTransport` with
  constructor support for interruptible chunked stream delivery and incremental
  `on_delta` callbacks while retaining final SSE response reassembly.

## 0.19.0 - 2026-12-20

Source tag `cpp/v0.19.0`.

## 0.18.0 - 2026-12-19

Source tag `cpp/v0.18.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.

## 0.17.0 - 2026-12-18

Source tag `cpp/v0.17.0`.

- Validate SSE indices, schema bounds and plugin numbers; add optional PII redaction helpers and aligned defaults.
- Harden HTTP/MCP paths and update CMake package version.

## 0.16.0 - 2026-12-13

Source tag `cpp/v0.16.0`.

- Preflight experimental portable-config extensions before installing them, and
  add optional failure cleanup for already activated values. Cleanup errors do
  not replace the primary diagnostic; final teardown remains host-owned.
- No stable API or active wire contract change.

## 0.15.0 - 2026-12-12

Source tag `cpp/v0.15.0`. Contract `SPEC_VERSION` 0.3.0.

- Add an internal experimental portable-configuration loader under
  `src/portable_config.cpp` with strict duplicate-key/UTF-8 scanning, schema and
  semantics validation, declarative extensions, and tool scope.
- No stable public API or wire contract change.

## 0.14.0 - 2026-12-06

Source tag `cpp/v0.14.0`. Contract `SPEC_VERSION` 0.3.0.

### Added

- Released execution contract surface promoted from the opt-in candidate in
  `include/praxo/candidate.hpp`: `ExecutionControls`, `Runner`,
  `ExecutionFailure`, `Boundary`, `StreamingModel`, and `classify`.
- `ExecutionOutcome`, `ExecutionState`, and `EffectCertainty` keep execution
  state, reason, and effect certainty separate; retry is authorized only by
  explicit verified no-effect evidence.
- `metric_label_allowed`, `metric_labels`, and `bounded_metric_labels` restrict
  metric labels to `code`, `category`, and `operation`.
- `AgentOptions::on_tool_result` and `AgentOptions::model_middleware`.
- Named ctest acceptance tests for EXEC-01 through EXEC-06, ERR-03, and OBS-01.

### Changed

- Final authorized tool calls are reconciled into conversation history and
  result IDs, including middleware and approval edits.
- Model middleware applies the same declared ordering to generate and stream.
- Started tool batches observe every declared result despite an earlier
  failure, while the first primary error stays primary.
- Cancellation is rechecked before the terminal commit; a cancellation
  accepted before commit emits a single `run.failed` terminal event.
- API snapshot `api/0.14.0.txt` is the released snapshot and includes the
  execution surface. Released `api/0.13.0.txt` is unchanged.

### Compatibility

- New `AgentOptions` fields are additive and default to disabled.
- The shipped `Agent` permissive default and legacy error identities are
  unchanged. `Runner` remains explicit and can reject earlier at run entry.

## 0.13.0 - 2026-12-03

Source tag `cpp/v0.13.0`.

- Add the optional KELIVELA sandbox adapter with `fs.read`, `fs.write`,
  `fs.list`, `fs.delete`, and `fs.execute`, a caller-supplied transport, and
  open/attach/close lifecycle handling.

## 0.12.0 - 2026-11-30

Source tag `cpp/v0.12.0`.

- Reject out-of-range JSON numbers without crashing and merge UTF-16 surrogate pairs.

## 0.11.0 - 2026-11-29

Source tag `cpp/v0.11.0`.

### Security

- Fail instead of truncating oversized plugin responses.
- Clean entered middleware when startup events fail.

## 0.10.0 - 2026-11-26

Source tag `cpp/v0.10.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.9.0 - 2026-11-20

Source tag `cpp/v0.9.0`.

### Added

- `ProcessPluginHost` binds the C process host over JSON-Lines with token
  authentication.

## 0.8.0 - 2026-11-15

Source tag `cpp/v0.8.0`.

### Added

- `AgentOptions.require_policy` rejects construction without a policy hook.
- `AgentOptions.require_tool_scope` rejects construction with an empty
  `allowed_tools` list.
- Both guards are opt-in and default to `false`.
- Transport-seam Anthropic Messages and Gemini generateContent model adapters.

## 0.7.0 - 2026-11-13

Source release tag `cpp/v0.7.0`.

### Added

- OpenTelemetry OTLP/HTTP event sink over a caller-supplied transport.
- Document retriever seam (`Document`, `Retriever`, `retrieve`).
- Synchronous subagent seam (`subagent_run`); no asynchronous manager.

## 0.6.0 - 2026-11-13

Source release tag `cpp/v0.6.0`.

### Added

- Transport-seam MCP client with initialize, paginated tool listing,
  duplicate-tool and repeated-cursor rejection, tool calls, and close.

## 0.4.0 - 2026-11-02

Source release tag `cpp/v0.4.0`.

### Added

- Human-in-the-loop interrupt decisions through
  `AgentOptions::interrupt_on`, `on_interrupt_decision`, and `on_interrupt`.
- `Interrupt`, `InterruptAction`, and `InterruptDecision` with approve/edit/
  reject/respond actions. Interrupted calls emit `tool.interrupt` and edited
  arguments are reauthorized.
- API snapshot `api/0.4.0.txt`.

## 0.3.0 - 2026-11-01

Source version `0.3.0`; tag creation is a release step.

### Added

- Cancellation callback with model/tool cancellation cleanup.
- Stream parts and an `on_stream` callback; stream errors abort the run.
- Native `parse_sse_stream` parser rejecting truncated and half-packet streams.
- Bounded parallel tool execution through `max_parallel_tools`.
- Run-scoped `CallLimit` counters.
- API snapshot `api/0.3.0.txt`.

### Compatibility

- New `AgentOptions` fields are additive and default to disabled or one tool.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.2.0 - 2026-11-01

Source release tag `cpp/v0.2.0`.

### Added

- Middleware hooks for before-run, after-run, and before-tool.
- Final tool-name allowlist checks and reauthorization of middleware changes.
- Lifecycle cleanup for startup failures, after-run continuation, and fail-closed
  cleanup errors.
- API snapshot `api/0.2.0.txt`.

### Compatibility

- New `AgentOptions` fields are additive.
- Cancellation, streaming, SSE, parallel tools, and run-state isolation remain
  unsupported.
- The Core contract remains `SPEC_VERSION` `0.2.0`.
