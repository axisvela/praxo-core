# Zig Core Release Notes

## Unreleased

- Add native lifecycle-v1 observer hooks and bounded OTLP lifecycle adapter with allocator ownership, topology, strict W3C/links and privacy tests; refresh API snapshot.

## 0.24.0 - 2026-12-31

Source tag `zig/v0.24.0`.

- Add the native SPEC `0.5.0` ExecutionCorrelation profile surface under
  `src/correlation/` (`mod.zig`): snapshot/ref/causal validation and untrusted
  handling, run/action/attempt/retry/resume/link/domain-ref transitions,
  context resolution and projection, strict W3C observation codecs,
  envelope/worker/MCP propagation and adoption, product mappings, and
  `AGENT_CORRELATION_INVALID` / `AGENT_CORRELATION_CONFLICT` errors.
- Add the native vector and COR runner (`src/spec05_runner.zig`) covering all
  56 hand vectors and 24 COR scenarios.
- Keep published `api/0.23.0.txt` unchanged; record the new exported symbols in
  `api/0.5.0-correlation.symbols.txt` for a later version bump.

## 0.23.0 - 2026-12-28

Source tag `zig/v0.23.0`.

- Add read-only execution correlation shared with the candidate runner.
- Align governed delegation cancellation settlement and cover missing policy
  context and final policy failures before tool effects.
- Use bounded close; cancellation is not proof of runner exit or remote stop.
  Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

## 0.22.0 - 2026-12-26

Source tag `zig/v0.22.0` (pushed; source-only, no central package registry).

- Implement SPEC 0.4.0 governance, portable configuration/MCP lifecycle, and
  governed delegation through public `src/contract04.zig` modules:
  `src/contract04/spec.zig`, `strict_json.zig`, `schema.zig`, `portable.zig`,
  `delegation.zig`, and `sync.zig`.
- Execute all 11 common `governance.json` vectors on the real public candidate
  Agent path with tool middleware, policy backend failures, approval callback
  integrity, HITL edit reauthorization, and final history/effect consistency;
  explicitly skip the Go-only `on-tool-call` seam.
- Validate and assemble 40 version-isolated `config-manifest.json` cases and 8
  `configuration.json` scenarios, including strict JSON/numeric bounds, explicit
  governance, host-bound MCP resolution/skip records, required/optional
  extension preflight, partial rollback, borrowed-resource ownership, bounded
  open/cleanup cleanup diagnostics, and pinned run revisions.
- Implement governed delegation admission, reservations, shared root budget
  ledger, immutable depth and scope freezing, parent-policy inheritance,
  private reservation snapshots, descendant cancellation, real Agent child
  execution, and concurrent exact-capacity admission for all 17 `delegation.json`
  traces and 11 real-Agent suites.
- Keep the legacy `0.3.0` portable-configuration loader isolated: it still
  accepts `0.3.0` documents and rejects `0.4.0` documents before model
  resolution. Legacy `candidate.TARGET_SPEC_VERSION` remains `0.3.0`.
- Bump the SDK version to `0.22.0` and the declared `SPEC_VERSION` to `0.4.0`,
  refresh `api/0.22.0.txt` (and the coherent legacy candidate snapshot), and add
  isolated packaged-artifact consumer coverage with an omission negative control.

## 0.21.0 - 2026-12-23

Source tag `zig/v0.21.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.

## 0.20.0 - 2026-12-22

Source tag `zig/v0.20.0`.

- Reject empty non-2xx MCP Streamable HTTP responses before returning success.
- Ignore user curl startup configuration in the MCP Streamable HTTP curl transport.
- Fix MCP curl timeout construction and run curl through an allocator-backed I/O instance.
- Bound default `std.http` provider and event transports with a 30-second whole-request timeout, map timeout/oversize failures to provider and sink HTTP errors, fix buffered response collection, add `timeout_ms` options on provider/event adapters, and add default HTTP loopback fixtures for providers, Harmovela, and OpenTelemetry.

## 0.19.0 - 2026-12-21

Source tag `zig/v0.19.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.18.0 - 2026-12-21

Source tag `zig/v0.18.0`.

- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.
- Add execution deadlines, bounded outcome ledgers, and secondary-error retention to the candidate runtime.

## 0.17.0 - 2026-12-20

Source tag `zig/v0.17.0`.

## 0.16.0 - 2026-12-19

Source tag `zig/v0.16.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.

## 0.15.0 - 2026-12-18

Source tag `zig/v0.15.0`.

- Resolve path links/grants, validate numbers, bound default/MCP HTTP responses, reject redirects, and add PII redacted event sink.

## 0.14.0 - 2026-12-13

Source tag `zig/v0.14.0`.

- Preflight experimental portable-config extensions before installing them, and
  add optional failure cleanup for already activated values. Cleanup errors do
  not replace the primary diagnostic; final teardown remains host-owned.
- No stable API or active wire contract change.

## 0.13.0 - 2026-12-12

Source tag `zig/v0.13.0`. Releases execution contract `SPEC_VERSION` 0.3.0.

- Add an internal experimental portable-configuration loader under
  `src/portable_config.zig` (excluded from the API snapshot) with strict
  duplicate-key scanning, schema and semantics validation, declarative
  extensions, and tool scope.
- No stable public API or wire contract change.

## 0.12.0 - 2026-12-06

Source tag `zig/v0.12.0`. Releases execution contract `SPEC_VERSION` 0.3.0.

### Governance

- Missing Policy and omitted scope fail at every direct `Candidate.run` entry
  before middleware, model calls, tools, or event delivery. Explicit empty scope
  is valid and authorizes zero tools; `allow_no_policy` and
  `allow_all_registered_tools` are independent opt-outs.
- `Candidate.init` snapshots all-registered names at assembly; later registration
  adds no authority. Every run copies scope, system prompt, interrupt entries, and
  in-scope tool bindings and captures dependency references before callbacks.
  Referenced service internals remain caller-owned.

### Execution Contract

- EXEC-01: recorded assistant tool calls and tool-result ids are rewritten to the
  final authorized name/id/arguments after tool middleware replacement and HITL
  edit/respond. The proposed message is not mutated.
- EXEC-02: `candidate.Options.model_middleware` declares ordered model middleware
  shared by streaming and non-streaming calls.
- EXEC-03: `candidate.Options.on_tool_result` observes every started batch
  outcome, including outcomes after an earlier failure; the first error stays
  primary.
- EXEC-04: `candidate.CancelToken` orders cancellation against the terminal
  commit point and keeps exactly one terminal event.
- EXEC-05: `candidate.Options.on_cleanup` reports secondary cleanup failures
  without replacing the primary error.
- EXEC-06: `candidate.Options.completion_sink` reports `SINK_DELIVERY_FAILED`
  without rollback or an opposite `run.failed`.
- ERR-03: `candidate.EffectCertainty` and `candidate.ExecutionState` keep
  execution state, reason and effect certainty independent. Certainty defaults to
  `unknown`; retry needs explicit safety plus `no-effect`.
- OBS-01: `candidate.MetricLabels` and `candidate.metricLabelAllowed` bound metric
  labels to `code`, `category` and `operation`.

### Release Surface

- `VERSION` is `0.12.0`; `src/conformance.zig` targets `SPEC_VERSION` 0.3.0.
- The default `api/0.12.0.txt` snapshot includes the formerly candidate-only
  symbols; `python api-snapshot.py --check` and `--candidate --check` agree.
- New `src/execution.zig`, `src/contract.zig` and `src/options.zig` hold the
  released middleware, cancellation, classification, effect and metric
  primitives. `src/execution_test.zig` adds named EXEC-01 through EXEC-06,
  ERR-03 and OBS-01 regressions. Provider adapters, plugin hosts and durable
  effects remain application responsibilities.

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
