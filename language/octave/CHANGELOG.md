# Changelog

## Unreleased - Execution 0.3.0 candidate

- Add an opt-in Octave candidate under `language/octave/+praxo` targeting
  execution contract 0.3.0. It is unreleased and does not change `VERSION`,
  `SPEC_VERSION` 0.2.0, released API snapshots, or the permissive default
  `praxo.agent_run` path.
- Add `execute_controls`-style `praxo.execution_controls`,
  `praxo.candidate_agent`, `praxo.candidate_run`, and
  `praxo.candidate_failure` for independent Policy/tool-scope opt-outs,
  assembly-time all-registered name snapshots, run-entry revalidation and
  configuration copies, and finite boundary error classification with local
  native-cause retention and `code`/`category`/`operation`-only projection.
- Add `language/octave/tests/test_candidate.m`, candidate API snapshot
  `api/candidate-0.12.0.txt`, and `CANDIDATE.md`. See the candidate document for
  opt-in usage, limits, and remaining evidence gaps.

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
