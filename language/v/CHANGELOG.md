# V Core Release Notes

## Unreleased

- Add the SPEC `0.5.0` execution correlation profile as a native V module:
  strict snapshot/reference/causal-link validation with untrusted handling,
  run/action/attempt transitions, retry authorization, resume and context
  resolution/projection, W3C traceparent/tracestate observation encoding,
  bounded canonical worker/MCP envelopes with untrusted adoption, and the
  NOMIVELA/EIDOVELA/SYMBIVELA/RHEOVELA/AEGIVELA/HARMOVELA/ONTOVELA/KELIVELA
  reference mappings. Includes 56 hand vectors and 24 COR model scenarios.
- Add optional Core lifecycle observation hooks (`AgentOptions.lifecycle`) for
  run, policy, model action/attempt, and tool action/attempt start/end events
  with bounded error classification and no telemetry dependency in Core.
- Add the transport-seam `lifecycle-v1` OpenTelemetry lifecycle adapter with
  OTLP/HTTP JSON spans, nested parent-child topology, W3C traceparent/tracestate
  propagation helpers, bounded lifecycle metrics, non-blocking export errors,
  and default correlation-ID privacy.
- Extend the native SPEC 0.5.0 suite with lifecycle observer, OTel topology,
  privacy, propagation, cancellation/timeout, metrics, and mode-error tests.

## 0.23.0 - 2026-12-30

Source tag `v/v0.23.0`.

- Remove the legacy ungoverned `SubagentManager`, `subagent_manager`, and
  `subagent_run` symbols under the named 2026-12-30 compatibility exception and
  migrate to `contract04` governed delegation. Shared `SubagentRequest`,
  `SubagentResult`, and `SubagentTask` DTOs and helper constructors remain.

## 0.22.0 - 2026-12-28

Source tag `v/v0.22.0`.

- Add read-only execution correlation and accept candidate `policy_result`,
  distinguishing policy backend failures from explicit deny decisions.
- Align governed delegation cancellation lifecycle and suppress late canceled
  results; cancellation is not confirmation that remote effects stopped.
- Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

## 0.21.0 - 2026-12-25

Source tag `v/v0.21.0` (pushed).

- Bind `SPEC_VERSION` `0.4.0` with public native governance, portable configuration/MCP and governed delegation entry points.
- Add `praxo.contract04_meta`, `contract04_json`, `contract04_config_schema`, `contract04_lifecycle`, `contract04_config` and `contract04_delegation` modules covering strict JSON/SHA256, schema/semantic validation, config assembly/lifecycle, preflight, approval integrity, and governed delegation with shared budgets, inherited policy, frozen scope, immutable depth, cancellation and concurrency.
- Fix option-of-function policy resolution and accept json2 f64 integer values in portable-int validation.
- Keep the legacy 0.3.0 portable-config loader bound to 0.3.0 and rejecting 0.4.0 documents.
- Verification: governance common=11, config manifest=40, scenarios=8, delegation traces=17 (46 steps), lifecycle/strictness=5, real Agent delegation tests=11 incl. concurrent admission admitted=4 denied=20, isolated staged-package artifact consumer with omission negative control, shared-library+ctypes no-exe harness.

## 0.20.0 - 2026-12-23

Source tag `v/v0.20.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.
- Reject HITL approval handlers that mutate the proposed tool call or its arguments after approval; the call fails with `AGENT_APPROVAL_DENIED` and zero tool effects.

## 0.19.0 - 2026-12-22

Source tag `v/v0.19.0`.

- Honor configured provider and event sink timeouts in default HTTP transports, and disable automatic retries.

## 0.18.0 - 2026-12-21

Source tag `v/v0.18.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.17.0 - 2026-12-21

Source tag `v/v0.17.0`.

- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.
- Add execution deadlines, bounded outcome ledgers, and secondary-error retention to the agent runtime.

## 0.16.0 - 2026-12-20

Source tag `v/v0.16.0`.

## 0.15.0 - 2026-12-19

Source tag `v/v0.15.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.
- Add an optional PII-redacted event sink.

- Bound POSIX and Windows plugin writes with nonblocking I/O and the exchange
  deadline; bound request frames and validate response versions. Windows uses
  `PIPE_NOWAIT`, handles partial writes, and fails closed if configuration fails.
- Keep the frame limit internal instead of expanding the public API. Plugin
  environments require explicit runtime variables and absolute executable paths.

## 0.14.0 - 2026-12-18

Source tag `v/v0.14.0`.

- Resolve path links, terminate plugin groups, bound HTTP/MCP reads, reject redirects, and compare HTTP budget counters as u64.

## 0.13.0 - 2026-12-13

Source tag `v/v0.13.0`.

- Preflight experimental portable-config extensions before installing them, and
  add optional failure cleanup for already activated values. Cleanup errors do
  not replace the primary diagnostic; final teardown remains host-owned.
- No stable API or active wire contract change.

## 0.12.0 - 2026-12-12

Source tag `v/v0.12.0`. Bound to released `SPEC_VERSION` `0.3.0`.

- Add an internal experimental portable-configuration loader under
  `praxo/experimental/` with strict duplicate-key/UTF-8 scanning, schema and
  semantics validation, declarative extensions, and tool scope.
- No stable public API or wire contract change.

## 0.11.0 - 2026-12-06

Source tag `v/v0.11.0`. Bound to released `SPEC_VERSION` `0.3.0`.

### Added

- Released execution contract 0.3.0 governed path: the `candidate` module is part
  of the `0.11.0` API snapshot with required Policy and tool-scope controls,
  independent opt-outs, assembly-time tool-name snapshots, run-entry
  revalidation, and allowlisted `run.failed` projection.
- Declared model middleware shared by streaming and non-streaming calls, so the
  same ordered wrappers run in both modes.
- Tool middleware and HITL edits rewrite the recorded assistant tool calls and
  result ids to the final authorized name/id/arguments without mutating the
  original proposal.
- Fallible tool invocation (`Tool.invoke_result`), `on_tool_result` observation
  of every started batch outcome, and first-primary-error precedence across
  secondary cleanup and reporting failures.
- Pre-commit cancellation with a single terminal event; a committed completion
  is not overwritten.
- `candidate.effects`/`candidate.outcome` expose effect certainty as
  `committed`, `no-effect` or `unknown` from explicit evidence only, and
  `candidate.metric_labels` accepts only the bounded `code`/`category`/
  `operation` labels.
- Completion delivery failure reports `SINK_DELIVERY_FAILED` without rollback or
  an opposite `run.failed` event.

### Changed

- `VERSION` is `0.11.0`; conformance runs the eleven `SPEC_VERSION` `0.3.0`
  vector groups and the default API snapshot is `api/0.11.0.txt`.

## 0.10.0 - 2026-12-04

Source tag `v/v0.10.0`.

- Include the KELIVELA sandbox adapter and example. No shared wire change;
  `SPEC_VERSION` remains `0.2.0`.

## 0.9.0 - 2026-11-30

Source tag `v/v0.9.0`.

- Use crypto.rand for plugin tokens and bound plugin reads.

## 0.8.0 - 2026-11-26

Source tag `v/v0.8.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.7.0 - 2026-11-20

Source tag `v/v0.7.0`.

### Added

- Deterministic representative-chain example covering MCP, final-argument
  authorization, governed child delegation, OTel/Harmovela events, and an edited
  denial with zero effects.
- Advanced-delegation example plus six application-level governance checks.

## 0.6.0 - 2026-11-15

Source tag `v/v0.6.0`.

### Added

- HITL interrupt decisions and session-checkpoint support.


## 0.5.0 - 2026-11-15

Source tag `v/v0.5.0`.

### Added

- `AgentOptions.require_policy` rejects `run_agent` when no policy hook is
  configured.
- `AgentOptions.require_tool_scope` rejects `run_agent` when `allowed_tools` is
  empty.
- Both guards are opt-in and default to `false`.

## 0.4.8 - 2026-11-13

Source tag `v/v0.4.8`.

### Fixed

- Read OpenTelemetry event data through the object helper.
- Stabilized the OTel sink test and repaired transport-seam verification.

### Commits

- `0308a7f` stabilize OTel sink test
- `15bff10` read OTel event data as a JSON object
- `93e2f48` always read OTel data through the object helper
- `41ec91a` relax OTel attribute assertion

## 0.4.0 - 2026-11-13

Source tag `v/v0.4.0`.

### Added

- OpenTelemetry event sink: OTLP/HTTP span JSON over a caller-supplied
  transport, required endpoint, explicit event-data allowlist, deterministic
  trace and span ids, and bounded `OTEL_HTTP` errors.
- Retriever seam with `Document`, `Retriever`, `FuncRetriever`, and
  `retrieve_documents`; negative limits return `RETRIEVER_INVALID`.
- Synchronous subagent delegation with request/result/task records, terminal
  `completed`/`failed` states, preserved runner error codes, and
  `SUBAGENT_INVALID` for empty parent session or agent ids.

## 0.3.0 - 2026-11-12

Source tag `v/v0.3.0`.

### Added

- Transport-seam MCP client with initialize handshake, paginated tool listing,
  duplicate tool and repeated cursor rejection, typed tool calls, and close.
