# C++ Core Release Notes

## Unreleased

### Added

- Opt-in execution candidate toward spec 0.3.0 in `include/praxo/candidate.hpp`:
  `ExecutionControls`, `Runner`, `ExecutionFailure`, `Boundary`, `StreamingModel`,
  and `classify`.
- Candidate `Runner` rejects a missing Policy and omitted tool scope, snapshots
  all-registered scope at assembly, revalidates and freezes configuration at run
  entry, and keeps the shipped `Agent` permissive default unchanged.
- Candidate classification adds stable code/category/operation projection for
  `run.failed`, retains native causes locally, and separates unsupported
  streaming from stream delivery failure.
- Candidate API snapshot `api/0.14.0.txt`; released `api/0.13.0.txt` is unchanged.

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