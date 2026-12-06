# Lua Core Release Notes

## 0.11.0 - 2026-12-04

Source tag `lua/v0.11.0`; LuaRocks publication follows.

- Package `praxo.adapters.kelivela` in the rock and add its example. No shared
  wire change; `SPEC_VERSION` remains `0.2.0`.

## 0.10.0 - 2026-11-30

Source tag `lua/v0.10.0`.

- Keep API keys out of process arguments and use redirect-safe transport.

## Unreleased

### Added

- Opt-in execution-contract 0.3.0 candidate under
  `require('praxo.candidate')`, with candidate API metadata `0.12.0` and
  additive snapshot `api/0.12.0.txt`. Missing Policy rejects with
  `AGENT_POLICY_REQUIRED`; omitted scope rejects with
  `AGENT_TOOL_SCOPE_REQUIRED`; explicit empty scope authorizes zero tools.
  `allow_no_policy` and `allow_all_tools` are independent explicit opt-outs, and
  `candidate.all_registered_tools` snapshots registry names at assembly.
- Candidate boundary classification in `praxo.candidate.errors` with stable
  category/operation, locally retained native causes, trusted identity
  preservation, and allowlisted `code`/`category`/`operation` projection for
  candidate `run.failed` events. Unsupported streaming is distinct from stream
  delivery failure.

### Compatibility

- The legacy `agent.run_agent` path and `praxo.spec.version` `0.2.0` remain
  unchanged, including permissive defaults. `VERSION` remains `0.11.0`; no
  release binding, shared wire, Go package or other SDK changed.
- Migration and remaining gaps: `language/lua/CANDIDATE.md`.

### Security

- Take a deep argument snapshot, compare arguments structurally, and re-check
  the final allowlist after approval rewrites.

## 0.9.1 - 2026-11-27

Source tag `lua/v0.9.1`.

### Changed

- Expand the LuaRocks rockspec description with the README's features,
  examples, scenario tutorials, reference-application status, install command,
  limits, and links. No public API or wire change.

## 0.9.0 - 2026-11-26

Source tag `lua/v0.9.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.8.1 - 2026-11-21

Source tag `lua/v0.8.1`.

### Changed

- Expanded the LuaRocks rockspec description and README with Features, examples,
  and Limits. No public API or wire change.

## 0.8.0 - 2026-11-20

Source tag `lua/v0.8.0`.

### Added

- Process plugin host and provider streaming updates.

## 0.7.2 - 2026-11-18

Source tag `lua/v0.7.2`; LuaRocks publication follows the release workflow.

### Added

- Representative-chain, advanced-delegation, and the expanded task-oriented
  example index, including MCP, OTel/Harmovela, and governance checks.
- Registry README links for the current example set.

### Compatibility

- No public API or wire change; `SPEC_VERSION` remains `0.2.0`.


## 0.7.1 - 2026-11-15

### Changed

- Expanded the registry README with a Get started section and a task-oriented example index.

## 0.7.0 - 2026-11-15

Source tag `lua/v0.7.0`. Rockspec `0.7.0-1`.

### Added

- Opt-in `require_policy` guard: `run_agent` raises `AGENT_INVALID_OPTIONS`
  when a policy is required but no policy hook is configured.
- Opt-in `require_tool_scope` guard: `run_agent` raises
  `AGENT_INVALID_OPTIONS` when tool scope is required but `allowed_tools` is
  empty.
- Native Anthropic Messages and Gemini generateContent model adapters.
- Transport-seam MCP client with pagination and tool calls.

### Changed

- Adapters live under `praxo/adapters/`. The old
  `praxo.openai_compatible` and `praxo.harmovela_sink` paths remain as
  compatibility wrappers.

## 0.6.0 - 2026-11-13

Source tag `lua/v0.6.0`. Rockspec `0.6.0-1`.

### Added

- OpenTelemetry event sink (`adapters.otel_sink`) over a caller-supplied
  OTLP/HTTP transport.
- Retriever seam (`document`, `func_retriever`, `retriever_retrieve`).
- Synchronous delegation seam (`subagent_request`, `subagent_result`,
  `subagent_run`); no asynchronous manager.

## 0.4.1 - 2026-11-09

Source release tag `lua/v0.4.1`. LuaRocks publishes rock revision `0.4.1-1`
through the `lua-release` workflow.

### Added

- Optional `praxo.openai_compatible` adapter, included by the new rockspec.
- API snapshot `api/0.4.1.txt` and rockspec `0.4.1-1`.

## 0.4.0 - 2026-11-02

Source release tag `lua/v0.4.0`. LuaRocks publishes rock revision `0.4.0-1`
through the `lua-release` workflow.

### Added

- Human-in-the-loop interrupt decisions through `interrupt_on`,
  `on_interrupt_decision`, and `on_interrupt`.
- `models.interrupt`, `models.interrupt_decision`, and `INTERRUPT_*` actions.
  Interrupted calls emit `tool.interrupt` and edited arguments are reauthorized.
- API snapshot `api/0.4.0.txt` and rockspec `0.4.0-1`.
- `lua-release` workflow with source-rock build, clean-tree install smoke, and
  LuaRocks publication.

## 0.3.0 - 2026-11-01

Source version `0.3.0`; tag creation is a release step.

### Added

- Cancellation option with model/tool cancellation cleanup.
- Stream parts and `on_stream` callbacks; stream errors fail closed.
- Native `praxo.sse.parse` parser rejecting truncated and half-packet streams.
- Caller-provided `batch_invoke` for bounded cooperative parallel tools.
- API snapshot `api/0.3.0.txt`.
- Source rockspec `0.3.0-1`.

### Compatibility

- New `agent_options` fields are additive.
- Parallel tool concurrency is provided by the caller's `batch_invoke`; the
  native test uses a cooperative coroutine scheduler.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.2.0 - 2026-11-01

Source release tag `lua/v0.2.0`.

### Added

- Middleware hooks for before-run, after-run, and before-tool.
- Final tool-name allowlist checks and reauthorization of middleware changes.
- Lifecycle cleanup for startup failures, after-run continuation, and fail-closed
  cleanup errors.
- API snapshot `api/0.2.0.txt`.
- Source rockspec `0.2.0-1`.

### Compatibility

- New `agent_options` fields are additive.
- Cancellation, streaming, SSE, parallel tools, and run-state isolation remain
  unsupported.
- The Core contract remains `SPEC_VERSION` `0.2.0`.