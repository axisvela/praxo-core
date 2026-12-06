# Elixir Core Release Notes

## Unreleased candidate (target contract 0.3.0)

Opt-in, unreleased Elixir execution candidate at API version 0.14.0. The
published package version, shipped 0.2.0 conformance binding and `SPEC_VERSION`
are unchanged.

### Added

- `Praxo.Candidate.Options`, `Praxo.Candidate.Runner.run/3`,
  `Praxo.Candidate.Error` and the finite `Praxo.Candidate.Boundary` classifier
  for a separate opt-in execution path.
- Require Policy and a declared tool scope at candidate run entry unless
  independently opted out, with explicit empty scope permitting zero tools.
- `Options.all_registered_tools/1` assembly name snapshot and per-entry
  effective-configuration snapshots.
- Projection to the allowlisted `code`, `category` and `operation` fields for
  candidate `run.failed` events with native causes retained locally; distinguish
  unsupported streaming from stream delivery failure.
- `language/elixir/CANDIDATE.md`, parity rows, deterministic candidate
  regressions, `CANDIDATE_VERSION`, and the additive `api/0.14.0.txt` snapshot.

### Compatibility

- `Praxo.Agent.run_agent/3` remains the permissive shipped path. Candidate
  options are separate and revalidated at every run. No shared wire, release
  binding or Go API change.

## 0.13.0 - 2026-12-04

Source tag `elixir/v0.13.0`; Hex publication follows.

- Include the KELIVELA sandbox adapter in the published package. No shared wire
  change; `SPEC_VERSION` remains `0.2.0`.

## 0.12.0 - 2026-11-30

Source tag `elixir/v0.12.0`; Hex publication pending.

- Authorize `model.generate` before each step and spawn MCP processes without a
  shell.

## 0.11.1 - 2026-11-27

Source tag `elixir/v0.11.1`.

### Changed

- Reorder the README so install, quickstart, examples, tutorials, and reference
  applications appear before internals, and publish the scenario tutorials,
  reference-application status, and community links on the Hex page. No public
  API or wire change.

## 0.11.0 - 2026-11-26

Source tag `elixir/v0.11.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.10.0 - 2026-11-20

Source tag `elixir/v0.10.0`.

### Added

- Process plugin host and provider streaming updates.

## 0.9.2 - 2026-11-18

Source tag `elixir/v0.9.2`; Hex publication follows the release workflow.

### Added

- Representative-chain, advanced-delegation, and the expanded task-oriented
  example index, including MCP, OTel/Harmovela, and governance checks.
- Registry README links for the current example set.

### Compatibility

- No public API or wire change; `SPEC_VERSION` remains `0.2.0`.


## 0.9.1 - 2026-11-15

### Changed

- Expanded the registry README with a Get started section and a task-oriented example index.

## 0.9.0 - 2026-11-15

Source tag `elixir/v0.9.0`.

### Added

- Opt-in `require_policy` guard: `Praxo.Agent.run_agent/3` returns
  `AGENT_INVALID_OPTIONS` when a policy is required but no policy hook is
  configured.
- Opt-in `require_tool_scope` guard: `Praxo.Agent.run_agent/3` returns
  `AGENT_INVALID_OPTIONS` when tool scope is required but `allowed_tools` is
  empty.

## 0.8.0 - 2026-11-13

Source tag `elixir/v0.8.0`.

### Added

- OpenTelemetry event sink (`Praxo.OtelSink`) over a caller-supplied OTLP/HTTP
  transport.
- Local subagent delegation (`Praxo.SubagentManager`) with
  launch/check/wait/update/cancel.
- Retriever seam (`Praxo.Document`, `Praxo.FuncRetriever`).

## 0.7.0 - 2026-11-12

Source tag `elixir/v0.7.0`.

### Added

- MCP Streamable HTTP (2025-03-26) transport and client support.
- Native Anthropic Messages and Gemini generateContent model adapters.

## 0.5.1 - 2026-11-10

Source release tag `elixir/v0.5.1`. Hex publishes `praxo_core==0.5.1` and
HexDocs `0.5.1` through `.github/workflows/elixir-release.yml`.

### Fixed

- Release workflow compiles `lib/praxo/adapters/` before running tests.
- API snapshot `api/0.5.1.txt`.

## 0.5.0 - 2026-11-10

Source release tag `elixir/v0.5.0` failed before publication because the
release workflow did not compile adapter modules. Superseded by `0.5.1`.

### Added

- Harmovela HTTP event sink with an injectable transport.
- Native stdio MCP client, tool adapters, and registry helper.
- API snapshot `api/0.5.0.txt`.

### Changed

- Adapter implementations live under `lib/praxo/adapters/`; Core remains free
  of provider-specific runtime dependencies.
- MCP default client version is `0.5.0`.

## 0.4.1 - 2026-11-09

Source release tag `elixir/v0.4.1`. Hex publishes `praxo_core==0.4.1` and
HexDocs `0.4.1` through `.github/workflows/elixir-release.yml`.

### Added

- Optional `Praxo.OpenAICompatible` adapter. It is additive and not required by
  the Core.
- API snapshot `api/0.4.1.txt`.

## 0.4.0 - 2026-11-02

Source release tag `elixir/v0.4.0`. The Hex package `praxo_core==0.4.0` is
published from that tag via interactive 2FA OTP.

### Added

- Human-in-the-loop interrupt decisions through `AgentOptions.interrupt_on`,
  `on_interrupt_decision`, and `on_interrupt`.
- `Praxo.Interrupt` and `Praxo.InterruptDecision` with approve/edit/reject/
  respond actions. Interrupted calls emit `tool.interrupt` and edited arguments
  are reauthorized.
- API snapshot `api/0.4.0.txt`.

## 0.3.0 - 2026-11-01

Source version `0.3.0`; tag creation is a release step.

### Added

- Cancellation option with model/tool cancellation cleanup.
- Stream parts and `on_stream` callbacks; stream errors fail closed.
- Native `Praxo.SSE.parse/1` parser rejecting truncated and half-packet streams.
- Bounded parallel tool execution through `max_parallel_tools`.
- API snapshot `api/0.3.0.txt`.

### Compatibility

- New `AgentOptions` fields are additive.
- The Hex package remains `praxo_core@0.1.1` until publication.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.2.0 - 2026-11-01

Source release tag `elixir/v0.2.0`. The Hex package remains `praxo_core@0.1.1`
until publication.

### Added

- Policy hooks and middleware hooks for before-run, after-run, and before-tool.
- Final tool-name allowlist checks and reauthorization of middleware changes.
- Lifecycle cleanup for startup failures, after-run continuation, and fail-closed
  cleanup errors.
- API snapshot `api/0.2.0.txt`.

### Compatibility

- New `AgentOptions` fields are additive.
- Cancellation, streaming, SSE, parallel tools, and run-state isolation remain
  unsupported.
- The Core contract remains `SPEC_VERSION` `0.2.0`.