# COBOL Core Release Notes

## Unreleased

- Enforce the KELIVELA HTTPS-or-loopback origin allowlist with host-boundary
  parsing so localhost and 127.x lookalike domains are rejected.

## 0.21.0 - 2026-12-28

Source tag `cobol/v0.21.0`.

- Add read-only execution correlation, including candidate execution.
- Harden contract04 policy status classification before tool effects.
- Align governed cancellation settlement and preserve native serial execution;
  cancel is not remote-stop confirmation. Keep SPEC `0.4.0`; the proposed
  `0.5.0` correlation profile is not activated.

## 0.20.0 - 2026-12-26

Source tag `cobol/v0.20.0` (pushed; source-only, no package-registry publication).
Primary `SPEC_VERSION` is now `0.4.0`.

- Bind SPEC `0.4.0` governance on the native `praxo-run` loop: policy denial and
  backend `POLICY_ERROR` fail closed with zero tool effects, HITL reject and
  edit-mutation reauthorization are enforced, and all 11 `scope: "common"`
  vectors in `spec/contract-0.4.0/governance.json` pass while the Go-only
  `on-tool-call` seam vector is skipped with an explicit recorded reason.
- Add portable configuration and host-bound MCP assembly via
  `praxo-contract04-config` (`VALIDATE`/`ASSEMBLE`/`RUN`/`CLOSE`): strict JSON
  schema and semantics on `contractVersion` `0.4.0`, strict integer `maxSteps`
  and JSON size bounds, real SHA-256 revision and digest pinning, preflight
  binding/extension resolution before opening MCP transports, owned/borrowed
  resource tracking, rollback that closes only opened owned resources while
  preserving the primary failure code and recording cleanup failures separately
  (`CONFIG_CLEANUP_FAILED`/`CONFIG_CLEANUP_INCOMPLETE`), idempotent `CLOSE`, and
  rejection of `RUN` on closed handles. All 40 `config-manifest.json` cases and
  8 `configuration.json` scenarios pass; declared MCP servers grant no implicit
  tool authority.
- Isolate legacy `0.3.0` configuration loading in `praxo-contract04-legacy`
  (`0.3.0` accepted, `0.4.0` rejected); the `0.4.0` loader rejects `0.3.0`
  documents with `CONFIG_CONTRACT_UNSUPPORTED`.
- Add governed delegation boundaries (`praxo-contract04-delegation`) and real
  Agent task execution (`praxo-contract04-dlg-agent` over `praxo-run`) with root
  depth/budget ledgers, reservation boundaries, frozen child scope, mandatory
  parent policy intersection, HITL reauthorization, cancellation, and documented
  native serial admission and serial task execution. All 17 `delegation.json`
  traces and 11 real-Agent delegation groups pass.
- Move the normative conformance vectors to `0.4.0` (65 vectors in 11 groups) and
  publish API snapshot `api/0.20.0.txt` while keeping the candidate snapshot
  unchanged. Add `tests/run_spec04_artifact_consumer.py` for staged package
  native verification with omission negative controls and restoration.

## 0.19.0 - 2026-12-23

Source tag `cobol/v0.19.0`.

- Reject HITL approval handlers that mutate the proposed tool call or its arguments after approval; the call fails with `AGENT_APPROVAL_DENIED` and zero tool effects.

## 0.18.0 - 2026-12-21

Source tag `cobol/v0.18.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.17.0 - 2026-12-21

Source tag `cobol/v0.17.0`.

- Add run-scoped execution deadlines, bounded outcome ledger recording, and
  secondary-error retention to the native agent and candidate runner.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed` from the native agent and
  candidate runner, preserving cancellation classification when stream delivery
  fails.
- Enforce the `praxo-re2-portable-v1` JSON Schema pattern profile in the native
  COBOL matcher with a parser, structural backtracking guards, Unicode
  classes/ranges, grouping, alternation, lazy/counted quantifiers, and ASCII
  shorthands/boundaries/escapes. Unsupported syntax and pathological structures
  return `SCHEMA_PATTERN_UNSUPPORTED`.
- Validate malformed JSON Schema shapes with local `SCHEMA_INVALID` and align
  `maximum: 0`, bare `enum`, numeric equality, and Unicode code-point length
  behavior with the other Framework Implementations.
- Add native pattern, schema-shape, and real-world pattern regression cases.

## 0.16.0 - 2026-12-20

Source tag `cobol/v0.16.0`.

- Extend `history.cpy` with per-message assistant tool-call storage
  (`px-message-tool-count` and `px-message-tools`) and populate it from both
  the native agent and candidate runner.
- Emit assistant `tool_calls` history in the OpenAI-compatible request payload.
- Refresh the COBOL API declaration snapshot as `api/0.16.0.txt`.

## 0.15.0 - 2026-12-20

Source tag `cobol/v0.15.0`.

## 0.14.0 - 2026-12-19

Source tag `cobol/v0.14.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.
- Add an optional PII-redacted event sink.

## 0.13.0 - 2026-12-18

Source tag `cobol/v0.13.0`.

- Harden path-policy grants, MCP/plugin manifest bounds, JSON/SSE handling, and HTTP response limits.

## 0.12.0 - 2026-12-12

Source release prepared as `cobol/v0.12.0`. The released contract binding is
`SPEC_VERSION` 0.3.0.

- Add an internal experimental portable-configuration subroutine and copybook in
  the test tree with duplicate-key detection, schema and semantics validation,
  declarative extensions, and tool scope.
- No stable public API or wire contract change.

## 0.11.0 - 2026-12-06

Source release prepared as `cobol/v0.11.0`. The released contract binding is
`SPEC_VERSION` 0.3.0. Tag creation and registry publication are separate steps.

- Release the governed `praxo-run-candidate` entry and include its validation,
  model-middleware and error surface in the default `api/0.11.0.txt` snapshot.
  `praxo-run` remains the permissive compatibility path.
- Add independent `px-cand-allow-no-policy` and `px-cand-allow-all-tools`
  opt-outs, explicit scope including a valid empty scope, and all-registered
  scope snapshotting with per-entry revalidation and configuration freeze.
- Implement EXEC-01 effective tool-call history: recorded effective calls and
  tool-result ids follow the final authorized id, name and arguments without
  mutating the original proposal.
- Implement EXEC-02 ordered model middleware shared by streamed and non-streamed
  delivery, and EXEC-03 tool-result observation for every started outcome after
  an earlier failure.
- Implement EXEC-04 cancellation/terminal ordering with a single terminal event,
  EXEC-05 first-primary-error precedence over cleanup and reporting failures, and
  EXEC-06 `SINK_DELIVERY_FAILED` completion delivery failure without an opposite
  `run.failed`.
- Add ERR-03 `praxo-execution-outcome` effect certainty and OBS-01
  `praxo-execution-metric-label` bounded metric labels.
- Add the named native execution protocol in `tests/execution.cob`, the
  `api/0.11.0.txt` released snapshot, and the isolated `packaged-consumer.py`.
- The conformance runner selects the active 0.3.0 vector directory.

## 0.10.0 - 2026-12-03

Source tag `cobol/v0.10.0`.

- Add the optional KELIVELA sandbox adapter with `fs.read`, `fs.write`,
  `fs.list`, `fs.delete`, and `fs.execute`, a caller-supplied transport
  program, base64 helpers, and open/attach/close lifecycle handling.

## 0.9.0 - 2026-11-26

Source tag `cobol/v0.9.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.8.0 - 2026-11-20

Source tag `cobol/v0.8.0`.

### Fixed

- Use an explicit NUL byte for the empty C payload in the process-host ABI
  test; GnuCOBOL 3.2 rejects the empty `z""` literal accepted by the local 2.0
  compiler.

## 0.7.0 - 2026-11-15

Source tag `cobol/v0.7.0`.

### Added

- Opt-in `px-require-policy` and `px-require-tool-scope` agent option flags
  with `AGENT_INVALID_OPTIONS` guards for a missing policy program or an empty
  allowed tool list. Both default to zero and preserve existing behavior.

## 0.6.0 - 2026-11-13

Source release tag `cobol/v0.6.0`. This is not a package-registry release.

### Added

- Transport-seam Anthropic Messages adapter (`praxo-anthropic`) with system
  message mapping, tool declarations, tool choice, text and tool-use parsing,
  usage parsing, and provider HTTP/JSON errors.
- Transport-seam Gemini `generateContent` adapter (`praxo-gemini`) with system
  instructions, tool declarations, tool choice, text and function-call parsing,
  usage parsing, and provider HTTP/JSON errors.
- Transport-seam OpenTelemetry OTLP/HTTP sink (`praxo-otel`) with deterministic
  trace and span identifiers, default event-data exclusion, explicit key
  allowlists, and bounded non-2xx error bodies. No OpenTelemetry SDK dependency.
- Retriever seam (`praxo-retriever`) with a document record, callback program,
  query and limit forwarding, and `RETRIEVER_INVALID` validation.
- Synchronous delegation seam (`praxo-delegation`) with request, result, and
  task records, completed/failed terminal states, preserved runner error codes,
  and `SUBAGENT_INVALID` validation.
- Native test suites for the new adapters and seams.
- API snapshot `api/0.6.0.txt`.

## 0.5.0 - 2026-11-13

Source release tag `cobol/v0.5.0`. This is not a package-registry release.

### Added

- Transport-seam MCP client (`praxo-mcp`) with initialize, paginated tool
  listing, duplicate-tool and repeated-cursor rejection, tool calls, and close.
- Transport-seam Harmovela event sink (`praxo-harmovela`) with the shared
  envelope, 2xx success handling, and bounded non-2xx errors.
- Transport-seam OpenAI-compatible model adapter (`praxo-openai`) with
  configurable base URL and model, message mapping, usage parsing, and
  assistant tool-call parsing. The COBOL model callback still does not pass
  tool specs or assistant tool-call history to model adapters.

## 0.4.0 - 2026-11-02

Source release tag `cobol/v0.4.0`. This is not a package-registry release.

### Added

- Human-in-the-loop interrupt decisions through `px-interrupt-program`,
  `px-interrupt-count`, and `px-interrupt-tools`.
- A `px-interrupt` callback record supports approve/edit/reject/respond.
  Interrupted calls emit `tool.interrupt`; edited arguments are reauthorized.
- API snapshot `api/0.4.0.txt`.

## 0.3.0 - 2026-11-01

Source version `0.3.0`; tag creation is a release step.

### Added

- Cancellation callback program with model and tool cancellation cleanup.
- Stream callback parts (`values`, `messages`) and fail-closed stream errors.
- Native `praxo-sse` parser that rejects truncated and half-packet streams.
- Caller-provided batch tool dispatcher with `px-max-parallel-tools`, ordered
  results, and `tool-batch.cpy`.
- Native behavior and SSE suites; all nineteen behavior scenarios are covered.
- API snapshot `api/0.3.0.txt`.

### Compatibility

- New `px-options` components are additive; consumers must recompile against the
  new copybook.
- Parallel tool execution is delegated to the batch dispatcher. The native test
  verifies the batch limit and result order, not OS-level thread concurrency.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.2.0 - 2026-11-01

Source version `0.2.0`; tag creation is a release step.

### Added

- Optional before-run, after-run, and before-tool callback programs in
  `px-options`.
- Final tool-name allowlist checks and reauthorization of middleware-mutated
  names or arguments.
- Lifecycle cleanup for startup failures, after-run continuation, and
  fail-closed cleanup errors.
- Native behavior cases for the seven authorization and lifecycle scenarios.
- API snapshot `api/0.2.0.txt`.

### Compatibility

- New `px-options` components are additive; consumers must recompile against the
  new copybook.
- Cancellation, streaming, SSE, parallel tools, and run-state isolation remain
  unsupported.
- The Core contract remains `SPEC_VERSION` `0.2.0`.
