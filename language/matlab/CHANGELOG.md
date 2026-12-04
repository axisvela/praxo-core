# MATLAB Core Release Notes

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
