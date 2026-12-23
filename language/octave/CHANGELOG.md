# Changelog

## Unreleased

## 0.21.0 - 2026-12-23

Source tag `octave/v0.21.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.

## 0.20.0 - 2026-12-22

Source tag `octave/v0.20.0`.

- Bound the shared default HTTP transport during byte reads with enforced normal/SSE budgets, a 1 MiB single-line cap, connect/read timeouts, redirect refusal, and incremental SSE line callbacks; without a JVM the default fails before sending and requires an injected transport.

## 0.19.0 - 2026-12-21

Source tag `octave/v0.19.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.18.0 - 2026-12-21

Source tag `octave/v0.18.0`.

- Add run-scoped execution deadlines, bounded outcome ledger recording, and
  secondary-error retention to the candidate runner.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.
- Enforce the `praxo-re2-portable-v1` JSON Schema `pattern` profile in the
  shared MATLAB/Octave Core, rejecting unsupported syntax and nested or
  ambiguous backtracking structures, and align schema shape validation edge
  cases.
- Deliver OpenAI-compatible, Anthropic, and Gemini SSE delta callbacks
  incrementally on the default Java `HttpURLConnection` transport instead of
  waiting for the full response body, reading the response line by line through
  a UTF-8 Java reader with redirect rejection and bounded reads.

## 0.17.0 - 2026-12-20

Source tag `octave/v0.17.0`.

## 0.16.0 - 2026-12-19

Source tag `octave/v0.16.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.
- Add an optional PII-redacted event sink.

## 0.15.0 - 2026-12-18

Source tag `octave/v0.15.0`.

- Add bounded default HTTP transport, bound MCP pagination and redact candidate history; runtime tested under GNU Octave only.

## 0.14.0 - 2026-12-13

Source tag `octave/v0.14.0`.

- Resolve experimental portable-config extensions only after native binding in
  the shared MATLAB/Octave module. Octave executes the shared tests; MATLAB
  runtime remains separately unverified.
- No stable API or active wire contract change.

## 0.13.0 - 2026-12-12

Source tag `octave/v0.13.0`. Releases `SPEC_VERSION` `0.3.0` execution contract.

- Add a shared internal portable-configuration validation test under
  `matlab-octave-core/tests/` and keep the full portable-config test
  (validation plus assembly) in the Octave suite.
- No stable public API or wire contract change.

## 0.12.0 - 2026-12-06

Source tag `octave/v0.12.0`. Releases `SPEC_VERSION` `0.3.0` execution contract
acceptance for the Octave layer. Octave Packages remains `0.9.0`.

- Promote the execution governance and candidate symbols from
  `language/octave/+praxo` into the released API. The local `sdk_version` and
  `spec_version` report `0.12.0` and `0.3.0` when the Octave layer is placed
  over the shared Core.
- Implement EXEC-01 through EXEC-06: effective tool-call history rewrite,
  shared stream/non-stream `modelMiddleware` ordering, complete batch outcome
  observation through `onToolResult`, atomic cancellation/terminal ordering,
  first-primary-error precedence, and completion-delivery failure without an
  opposite `run.failed`.
- Implement ERR-03 effect certainty (`committed`, `no-effect`, `unknown`) and
  OBS-01 bounded metric labels (`code`, `category`, `operation` only).
- Add named native tests in `language/octave/tests/test_candidate.m`, released
  API snapshot `api/0.12.0.txt`, and an isolated packaged consumer check in
  `language/octave/consumer-test.py`. See `CANDIDATE.md` for remaining gaps.

## 0.11.0 - 2026-12-04

Source tag `octave/v0.11.0`; Octave Packages remains `0.9.0`.

- Include the KELIVELA sandbox example. No shared wire change;
  `SPEC_VERSION` remains `0.2.0`.

## 0.10.0 - 2026-11-29

Source tag `octave/v0.10.0`; Octave Packages remains `0.9.0`. GNU Octave
verification does not establish native MATLAB compatibility.

### Compatibility

- Next minor for shared path-policy hardening. When upgrading from `0.9.0`,
  review grants involving junctions, symlinks, or missing descendants: paths
  escaping the allowed root are rejected after filesystem resolution.
  The shared wire contract remains `SPEC_VERSION` `0.2.0`.

### Security

- Resolve existing junctions and dangling links through their real locations
  before containment, including missing-target descendants.

- Resolve policy paths to their real filesystem location, including symlinks
  and dangling links, before containment checks.

## 0.9.0 - 2026-11-26

Source tag `octave/v0.9.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.8.0 - 2026-11-20

Source tag `octave/v0.8.0`.

### Fixed

- Sort shared API filenames case-insensitively so the `PluginProcess` class
  has the same snapshot position on Windows and Linux. A regression test covers
  both MATLAB and Octave snapshot generators.

### Added

- Representative-chain and advanced-delegation wrappers for the shared
  MATLAB/Octave implementation.

## 0.7.0 - 2026-11-15

Source tag `octave/v0.7.0`.

### Added

- HITL interrupt decisions and session-checkpoint support.


## 0.6.0 - 2026-11-15

Source tag `octave/v0.6.0`.

- Add opt-in `agent_options` fields `requirePolicy` and `requireToolScope` with
  `AGENT_INVALID_OPTIONS` guards for a missing `policy` hook or an empty
  `allowedTools` list. Both default to `false` and preserve existing behavior.

## 0.5.0 - 2026-11-13

- Add an OpenTelemetry OTLP/HTTP sink over a caller-supplied transport with an
  explicit data allowlist, deterministic trace and span IDs, and bounded
  `OTEL_HTTP` errors.
- Add a document and function-handle retriever seam with query and limit
  validation.
- Add a synchronous subagent request/result/task seam with terminal states and
  error-code preservation.
