# C++ Core Release Notes

## Unreleased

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