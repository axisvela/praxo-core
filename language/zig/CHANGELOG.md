# Zig Core Release Notes

## 0.12.0 Candidate Integration (Unreleased)

This is an opt-in execution-contract 0.3.0 candidate, not full acceptance or a
release. `VERSION` remains `0.11.0`, `SPEC_VERSION` remains `0.2.0`, and the
existing conformance groups still target the released 0.2.0 contract.
`CANDIDATE_VERSION` and `src/candidate.zig` identify only the candidate API
snapshot `api/0.12.0.txt`; they do not select a release or contract binding.

### Opt In

Import `src/candidate.zig` directly. `praxo.zig`, `agent.Agent`,
`agent.AgentOptions`, and `agent.runAgent` remain the explicit legacy
compatibility path and retain shipped permissive defaults, including empty
`allowed_tools` meaning all tools. Do not pass legacy options to the candidate
runner; use candidate options.

### Governance Changes

- Missing model, missing Policy, and omitted scope fail at every direct candidate
  `Candidate.run` entry, before middleware, model calls, tools, or event delivery.
- Candidate `.tool_scope` distinguishes `.omitted` from `.explicit`. Explicit
  empty scope authorizes and advertises zero tools; a nonempty explicit slice
  authorizes only its names.
- Set `allow_no_policy = true` to explicitly permit missing Policy. Separately,
  set `allow_all_registered_tools = true` with omitted scope to opt out of an
  explicit scope. Neither disables a configured Policy, cancellation, approval, or
  the other required control. Legacy `require_policy` and `require_tool_scope`
  still enforce their respective controls when enabled.
- `Candidate.init` snapshots all-registered names at assembly using the current
  registry; later registration adds no permission. Build a new Candidate to
  refresh the snapshot. A scope and the all-tools opt-out cannot be combined.
- Every run copies scope, system prompt, interrupt entries, and in-scope tool
  bindings and captures the model, Policy, callback, and sink references before
  callbacks. Callback mutation of the source options, scope storage, or registry
  cannot reconfigure that run. Subsequent runs revalidate and copy the
  then-current options. Referenced service objects, tools, closures, and callback
  internals remain application-owned and are not deep frozen. Concurrent mutation
  during entry requires caller synchronization.

### Errors And Privacy

`candidate.Failure` exposes `code`, `category`, `operation`, and a local native
`cause`. `candidate.Boundary` is a finite boundary table and `candidate.classify`
preserves recognized framework error identity; `candidate.preserve` retains a
candidate failure and its owning operation through wrapping. Unsupported streaming
uses `MODEL_OPERATION_UNSUPPORTED`, distinct from `STREAM_DELIVERY_FAILED` and
provider `MODEL_STREAM`. Provider timeout or cancellation-like errors are
classified at their boundary and are not proof of a deadline or cancellation.

The projection allowlists only `code`, `category`, and `operation`. Candidate
`run.failed` data uses that projection instead of the legacy raw message. This
does not redact normal tool-call argument events or arbitrary application
exporters. Do not export causes, stack traces, or local diagnostics without a
separate privacy policy. Errors do not establish effect certainty or permission
to retry.

### Verification And Remaining Gaps

Run `zig test src/candidate_test.zig`, the existing Zig test suites,
`python api-snapshot.py --check`, and `python api-snapshot.py --candidate --check`
from this directory. Generate only the candidate API with
`python api-snapshot.py --candidate`; the default snapshot excludes the candidate
module and is not overwritten.

GOV-01 through GOV-05 have deterministic candidate regression coverage, not an
acceptance claim. Final-artifact consumers and coordinated 0.3.0 conformance
evidence remain outstanding. EXEC-01 through EXEC-06 are not accepted: the loop
still needs final-call/history reconciliation, declared model-middleware streaming
ordering, full batch result observation, atomic cancellation versus commit,
secondary-error storage, and noncontradictory terminal delivery semantics.
Deadline handling, remote framework-code decoding, full adapter/exporter
integration, metrics, and independent execution/delivery/effect outcomes remain
unimplemented or unverified. No change here promotes the release binding to
0.3.0.

## 0.11.0 - 2026-12-04

Source tag `zig/v0.11.0`.

- Include the KELIVELA sandbox adapter and example. No shared wire change;
  `SPEC_VERSION` remains `0.2.0`.

## 0.10.0 - 2026-11-30

Source tag `zig/v0.10.0`.

- Snapshot tool arguments before approval, use checked provider numeric
  conversion, and preserve leading parent segments in relative path checks.

## 0.9.0 - 2026-11-26

Source tag `zig/v0.9.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.8.0 - 2026-11-20

Source tag `zig/v0.8.0`.

### Added

- `plugin_process.start`, `plugin_process.invoke`, and `Host.stop` bind the C
  process host over JSON Lines with token authentication and timeout.
- Deterministic representative-chain example covering MCP, final-argument
  authorization, governed child delegation, OTel/Harmovela events, and an edited
  denial with zero effects.
- Advanced-delegation example plus six application-level governance checks.
- `praxo.zig` exposes the existing `delegation`, `harmovela`, and `otel` modules.
- `SubagentTask.error` uses the escaped Zig identifier `@"error"` so the module
  compiles under Zig 0.17.

## 0.7.0 - 2026-11-15

Source tag `zig/v0.7.0`.

### Added

- HITL interrupt decisions and session-checkpoint support.


## 0.6.0 - 2026-11-15

Source tag `zig/v0.6.0`.

### Added

- `AgentOptions.require_policy` rejects a run without a policy hook.
- `AgentOptions.require_tool_scope` rejects a run with an empty
  `allowed_tools` list.
- Both guards are opt-in and default to `false`.

## 0.5.0 - 2026-11-13

Source tag `zig/v0.5.0`.

### Added

- Transport-seam OpenTelemetry OTLP/HTTP sink with allowlisted event data,
  deterministic trace and span IDs, and bounded `OTEL_HTTP` errors.
- Document retriever seam with `Document`, `Retriever`, and
  `retrieveDocuments`; negative limits return `RETRIEVER_INVALID`.
- Synchronous subagent delegation seam with `SubagentRequest`,
  `SubagentResult`, `SubagentTask`, and `subagentRun`; invalid parent session
  or agent IDs return `SUBAGENT_INVALID`.

## 0.4.0 - 2026-11-12

Source tag `zig/v0.4.0`.

### Added

- MCP Streamable HTTP (2025-03-26) transport and client support.