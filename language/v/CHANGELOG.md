# V Core Release Notes

## Unreleased

- Add an opt-in `candidate` V module toward execution contract 0.3.0 with
  required Policy and tool-scope controls, independent opt-outs, assembly-time
  tool-name snapshots, run-entry revalidation, and bounded error classification
  with allowlisted `run.failed` projection. The shipped `praxo` module, `VERSION`
  `0.10.0`, released API snapshot, and `SPEC_VERSION` `0.2.0` are unchanged.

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