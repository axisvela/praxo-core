# Erlang Core Release Notes

## Unreleased

## 0.23.0 - 2026-12-23

Source tag `erlang/v0.23.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.

## 0.22.0 - 2026-12-22

Source tag `erlang/v0.22.0`.

- Add loopback redirect-refusal fixtures for Harmovela and OpenTelemetry default `httpc` transports.
- Bound `httpc` connect timeouts for default model, MCP, Harmovela and OpenTelemetry transports.

## 0.21.0 - 2026-12-21

Source tag `erlang/v0.21.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.20.0 - 2026-12-21

Source tag `erlang/v0.20.0`.

- Add execution deadlines, outcome ledger recording, and local secondary-error retention to agent and candidate runs.
- Enforce the `praxo-re2-portable-v1` JSON Schema pattern profile with
  structural backtracking guards, rejecting unsupported syntax and pathological
  quantifier or nesting structures, and reject malformed schema shapes.
- Deliver OpenAI-compatible, Anthropic, and Gemini SSE delta callbacks
  incrementally from the default `httpc` stream path instead of waiting for the
  full response body.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.

## 0.19.0 - 2026-12-20

Source tag `erlang/v0.19.0`.

## 0.18.0 - 2026-12-19

Source tag `erlang/v0.18.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.
- Add an optional PII-redacted event sink.

## 0.17.0 - 2026-12-18

Source tag `erlang/v0.17.0`.

- Resolve path links, bound MCP/plugin deadlines and httpc chunked responses, reject automatic redirects, and terminate plugin process groups.

## 0.16.0 - 2026-12-13

Source tag `erlang/v0.16.0`.

- Resolve experimental portable-config extensions only after model, tool, and
  policy binding, so a missing binding has no extension side effect.
- File entry points bound reads before parsing.
- No stable API or active wire contract change.

## 0.15.1 - 2026-12-12

Source tag `erlang/v0.15.1`; Hex publication follows.

- Fix the candidate SDK version metadata so the release and candidate API
  snapshots agree; the 0.15.0 portable-config loader pilot is unchanged.

## 0.15.0 - 2026-12-12

Source tag `erlang/v0.15.0`; Hex publication follows.

- Add an internal experimental portable-configuration loader under
  `src/experimental/` with strict duplicate-key/UTF-8 scanning, schema and
  semantics validation, declarative extensions, and tool scope.
- No stable public API or wire contract change.

## 0.14.0 - 2026-12-08

Source tag `erlang/v0.14.0`; Hex publication follows.

- Prepare the next minor source release after `0.13.0`.
- No public API or wire contract change; the contract remains
  `SPEC_VERSION` `0.3.0`.
- This is not a 1.0 or maturity promotion.


## 0.13.0 - 2026-12-06

Source release prepared as `erlang/v0.13.0`. The released contract binding is
`SPEC_VERSION` 0.3.0. Hex publication is a separate release step.

- Release the governed `praxo_candidate` entry and include its modules in the
  default `api/0.13.0.txt` snapshot. `praxo_agent` remains the permissive
  compatibility path.
- Add independent `allow_no_policy` and `allow_all_tools` opt-outs, explicit
  empty scope, assembly-time `all_registered_tools/1` name snapshots, and
  per-entry revalidation with effective configuration copying.
- Implement EXEC-01 effective tool-call history: recorded assistant calls and
  tool-result ids are rewritten to the final authorized name, id and arguments
  after middleware replacement or HITL edit/respond, without mutating the
  original proposal.
- Implement EXEC-02 shared stream/non-stream model middleware ordering through
  `model_middleware/2`, and EXEC-03 batch outcome observation through
  `on_tool_result/2` after an earlier failure.
- Implement EXEC-04 cancellation/terminal ordering with a single terminal event,
  EXEC-05 first-primary-error precedence over cleanup and reporting failures,
  and EXEC-06 `SINK_DELIVERY_FAILED` completion delivery failure without an
  opposite `run.failed`.
- Add ERR-03 `effects/1`, `outcome/1`, `effect_certainties/0` and
  `execution_states/0`; effect certainty defaults to `unknown` and is never
  inferred from a code. Add OBS-01 bounded `metric_labels/1`.
- Candidate error maps retain native causes locally and expose the finite
  boundary classifier plus the allowlisted `code`/`category`/`operation`
  projection used for `run.failed` events.
- Add the native execution test protocol in `tests/praxo_execution_tests.erl`
  and the isolated packaged consumer `packaged-consumer.py`. See `CANDIDATE.md`
  for scope and remaining boundaries.

## 0.12.0 - 2026-12-04

Source tag `erlang/v0.12.0`; Hex publication follows.

- Include the KELIVELA sandbox adapter in the Hex package. No shared wire
  change; `SPEC_VERSION` remains `0.2.0`.

## 0.11.0 - 2026-11-30

Source tag `erlang/v0.11.0`; Hex publication pending.

- Authorize `model.generate` before each step.

## 0.10.1 - 2026-11-27

Source tag `erlang/v0.10.1`.

### Changed

- Publish the README's scenario tutorials, reference-application status, and
  community links on the Hex page. No public API or wire change.

## 0.10.0 - 2026-11-26

Source tag `erlang/v0.10.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.9.0 - 2026-11-20

Source tag `erlang/v0.9.0`.

### Added

- Process plugin host and provider streaming updates.

## 0.8.2 - 2026-11-18

Source tag `erlang/v0.8.2`; Hex publication follows the release workflow.

### Added

- Representative-chain, advanced-delegation, and the expanded task-oriented
  example index, including MCP, OTel/Harmovela, and governance checks.
- Registry README links for the current example set.

### Compatibility

- No public API or wire change; `SPEC_VERSION` remains `0.2.0`.


## 0.8.1 - 2026-11-15

### Changed

- Expanded the registry README with a Get started section and a task-oriented example index.

## 0.8.0 - 2026-11-15

Source tag `erlang/v0.8.0`.

### Added

- Opt-in `require_policy` guard: `run_agent/3` returns
  `AGENT_INVALID_OPTIONS` when a policy is required but no policy hook is
  configured.
- Opt-in `require_tool_scope` guard: `run_agent/3` returns
  `AGENT_INVALID_OPTIONS` when tool scope is required but `allowed_tools` is
  empty.

## 0.7.1 - 2026-11-12

Source tag `erlang/v0.7.1`.

### Added

- MCP Streamable HTTP (2025-03-26) transport and client support.
- Native Anthropic Messages and Gemini generateContent model adapters.
- Minimal stdio MCP client with pagination, tool calls, timeouts, and cancellation notifications.

### Changed

- Adapter sources live under `src/adapters/`; public module names are
  unchanged.

## 0.4.0 - 2026-11-02

Source release tag `erlang/v0.4.0`. The Hex package
`praxo_core_erlang==0.4.0` is published from that tag via interactive 2FA OTP.

### Added

- Human-in-the-loop interrupt decisions through `interrupt_on`,
  `on_interrupt_decision`, and `on_interrupt`.
- Approve/edit/reject/respond decisions with `tool.interrupt` events and
  reauthorization of edited arguments.
- API snapshot `api/0.4.0.txt`.

## 0.3.1 - 2026-11-01

Source version `0.3.1`; tag creation is a release step.

### Fixed

- Align `src/praxo_core.app.src` `vsn`, `VERSION`, and `sdk_version()` with the
  published source version.

### Compatibility

- No runtime behavior change from `0.3.0`.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.3.0 - 2026-11-01

Source version `0.3.0`; tag creation is a release step.

### Added

- Cancellation option with model/tool cancellation cleanup.
- Stream parts and `on_stream` callbacks; stream errors fail closed.
- Native `praxo_sse:parse/1` parser rejecting truncated and half-packet streams.
- Bounded parallel tool execution through spawned processes and
  `max_parallel_tools`.
- API snapshot `api/0.3.0.txt`.

### Compatibility

- New agent option keys are additive.
- The Hex package remains `praxo_core_erlang@0.1.1` until publication.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.2.0 - 2026-11-01

Source release tag `erlang/v0.2.0`. The Hex package remains
`praxo_core_erlang@0.1.1` until publication.

### Added

- Policy hooks and middleware hooks for before-run, after-run, and before-tool.
- Final tool-name allowlist checks and reauthorization of middleware changes.
- Lifecycle cleanup for startup failures, after-run continuation, and fail-closed
  cleanup errors.
- API snapshot `api/0.2.0.txt`.

### Compatibility

- New agent option keys are additive.
- Cancellation, streaming, SSE, parallel tools, and run-state isolation remain
  unsupported.
- The Core contract remains `SPEC_VERSION` `0.2.0`.