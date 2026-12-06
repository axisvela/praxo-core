# C Core Release Notes

## Unreleased - Execution 0.3.0 Candidate

Opt-in, unreleased candidate path toward execution contract 0.3.0. No shipped
behavior, `SPEC_VERSION` (0.2.0), release binding, or released API snapshot
changes.

- Add `src/praxo_candidate.h` with `px_candidate_agent_run`, the
  `PxCandidateControls` option record, and `PxCandidateFailure` classification
  helpers (`px_candidate_boundary`, `px_candidate_classify`,
  `px_candidate_failure_project`).
- Candidate run enforces required Policy and explicit scope, reads explicit
  empty scope as zero tools, snapshots registered names, revalidates and freezes
  effective configuration at every run entry, and keeps Policy and scope
  opt-outs independent.
- Add finite boundary classification with trusted legacy identity preservation,
  local cause retention, an allowlisted `{code, category, operation}` projection,
  and opt-in `run.failed` projection delivery. Unsupported streaming stays
  distinct from provider stream failure and stream delivery failure.
- Add `tests/test_candidate.c` and `tests/test_candidate_classification.c` as
  `praxo-c-candidate-tests` and `praxo-c-candidate-classification-tests` in
  CTest; the legacy `px_agent_run` permissive default and `api/0.17.0.txt`
  remain unchanged.
- Candidate source is not part of the stable `include/` API, so the released C
  API snapshot check stays green without a new snapshot. See
  [CANDIDATE.md](CANDIDATE.md) for opt-in, migration, limits and gaps.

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