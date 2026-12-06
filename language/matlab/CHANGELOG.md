# MATLAB Core Release Notes

## Unreleased - execution candidate 0.12.0

Candidate-only, opt-in integration toward execution contract `0.3.0`. The
current `0.11.0` source, the `0.2.0` wire contract and the `0.11.0` API snapshot
are unchanged.

- Add `praxo.candidate_options`, `praxo.candidate_all_registered_tools`,
  `praxo.candidate_run` and `praxo.candidate_runner` under
  `language/matlab/+praxo`. Missing Policy rejects with `AGENT_POLICY_REQUIRED`
  and an omitted tool scope rejects with `AGENT_TOOL_SCOPE_REQUIRED` unless the
  matching independent explicit opt-out is set; explicit empty scope allows zero
  tools. All-registered scope snapshots names at assembly and run entry
  revalidates and copies the effective configuration.
- Add a finite candidate error classifier and allowlisted
  `code`/`category`/`operation` projection for `run.failed`. Native causes stay
  local, trusted framework identities are preserved, and unsupported streaming is
  distinct from stream delivery failure.
- Add the candidate snapshot `api/candidate-0.12.0.txt`, `CANDIDATE_VERSION`,
  parity rows and deterministic Octave regressions. Runtime verification uses GNU
  Octave 11.3.0; native MATLAB verification remains pending.

## 0.11.0 - 2026-12-04

Source tag `matlab/v0.11.0`; File Exchange remains `0.10.0`.

- Include the KELIVELA sandbox example. No shared wire change;
  `SPEC_VERSION` remains `0.2.0`.

## 0.10.0 - 2026-11-29

Source tag `matlab/v0.10.0`; MATLAB File Exchange publishes `0.10.0`. Native
MATLAB execution remains unverified; shared-runtime verification uses GNU
Octave only.

### Compatibility

- Next minor for shared path-policy hardening. When upgrading from source
  `0.9.0`, review grants involving junctions, symlinks, or missing descendants:
  paths escaping the allowed root are rejected after filesystem resolution.
  The shared wire contract remains `SPEC_VERSION` `0.2.0`.

### Security

- Resolve existing junctions and dangling links through their real locations
  before containment, including missing-target descendants.

- Resolve policy paths to their real filesystem location, including symlinks
  and dangling links, before containment checks.

## 0.9.0 - 2026-11-26

Source tag `matlab/v0.9.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.8.0 - 2026-11-20

Source tag `matlab/v0.8.0`.

### Added

- Shared representative-chain and advanced-delegation examples, validated under
  GNU Octave; native MATLAB runtime remains unverified.

## 0.7.0 - 2026-11-15

Source tag `matlab/v0.7.0`.

### Added

- HITL interrupt decisions and session-checkpoint support.


## 0.6.0 - 2026-11-15

Source tag `matlab/v0.6.0`.

### Added

- Opt-in `agent_options` fields `requirePolicy` and `requireToolScope` with
  `AGENT_INVALID_OPTIONS` guards for a missing `policy` hook or an empty
  `allowedTools` list. Both default to `false` and preserve existing behavior.

## 0.5.0 - 2026-11-13

Source tag `matlab/v0.5.0`.

### Added

- Transport-seam OpenTelemetry OTLP/HTTP sink `praxo.otel_sink` and
  `praxo.otel_emit` with allowlisted event data, deterministic trace and span
  IDs, and bounded `OTEL_HTTP` errors.
- Document retriever seam with `praxo.document` and
  `praxo.retrieve_documents`; negative limits raise `RETRIEVER_INVALID`.
- Synchronous subagent delegation seam with `praxo.subagent_request`,
  `praxo.subagent_result`, `praxo.subagent_task`, and `praxo.subagent_run`;
  invalid parent session or agent IDs raise `SUBAGENT_INVALID`.

## 0.4.0 - 2026-11-12

Source tag `matlab/v0.4.0`.

### Added

- Transport-seam MCP client with `praxo.mcp_client`, `praxo.mcp_list_tools`,
  `praxo.mcp_call_tool`, and `praxo.mcp_close`.
