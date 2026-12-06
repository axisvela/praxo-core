# Nim Core Release Notes

## Unreleased Execution Candidate

- Add opt-in `praxo/candidate` integration toward spec 0.3.0 without changing the
  shipped `runAgent` path or `SPEC_VERSION`. A missing Policy rejects with
  `AGENT_POLICY_REQUIRED` and an omitted tool scope rejects with
  `AGENT_TOOL_SCOPE_REQUIRED` unless independently and explicitly opted out.
  Explicit empty scope is valid and permits zero tools.
- Snapshot all-registered tool names at assembly; later registration does not add
  permission. Revalidate required controls and copy effective configuration on
  every candidate run entry.
- Add finite boundary classification with stable code/category/operation, local
  native causes retained on `CandidateError`, and an allowlisted
  `{code, category, operation}` projection for `run.failed`. Unsupported
  streaming is `MODEL_OPERATION_UNSUPPORTED`, distinct from
  `STREAM_DELIVERY_FAILED`; a failure delivering `run.completed` does not emit an
  opposite `run.failed` event.
- Track the unreleased candidate API as `0.12.0` in `CANDIDATE_VERSION`,
  `api/0.12.0.txt`, and `api-snapshot.py --candidate`. Released snapshots are not
  overwritten. See [CANDIDATE.md](CANDIDATE.md).

## 0.11.0 - 2026-12-04

Source tag `nim/v0.11.0`.

- Include the KELIVELA sandbox adapter and example. No shared wire change;
  `SPEC_VERSION` remains `0.2.0`.

## 0.10.0 - 2026-11-30

Source tag `nim/v0.10.0`.

- Copy tool arguments into `tool.call` events so an event sink cannot change the
  arguments that execute.

## 0.9.0 - 2026-11-29

Source tag `nim/v0.9.0`.

### Security

- Guard startup event failures before entering the agent loop.

## 0.8.0 - 2026-11-26

Source tag `nim/v0.8.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.7.0 - 2026-11-20

Source tag `nim/v0.7.0`.

### Added

- `plugin_process.start` binds the C process host over JSON Lines with
  token authentication.
- Deterministic representative-chain example covering MCP, final-argument
  authorization, governed child delegation, OTel/Harmovela events, and an edited
  denial with zero effects.
- Advanced-delegation example plus six application-level governance checks.

## 0.6.0 - 2026-11-15

Source tag `nim/v0.6.0`.

### Added

- Human-in-the-loop interrupts: `Interrupt`, `InterruptDecision`,
  `InterruptHandler`, `InterruptApproval`, the `INTERRUPT_*` actions,
  `AgentOptions.interruptOn`, `onInterruptDecision`, and `onInterrupt`.
- `AgentOptions.middleware` with `ToolMiddleware` before-tool hooks.
- Tool calls now emit `tool.interrupt` and support approve, edit, reject, and
  respond decisions. Edit reauthorizes replaced arguments before the effect.
- `language/go/examples/hitl/` with approve and edited-argument denial scenarios.

### Changed

- `Policy` now receives the full `Action` (`kind`, `sessionId`, `toolName`,
  `arguments`) and returns a `Decision` instead of a boolean. This is a breaking
  change for policy hooks and is intended for the next minor release.

## 0.5.0 - 2026-11-15

Source tag `nim/v0.5.0`.

### Added

- `AgentOptions.requirePolicy` rejects `runAgent` when no policy hook is
  configured.
- `AgentOptions.requireToolScope` rejects `runAgent` when `allowedTools` is
  empty.
- Both guards are opt-in and default to `false`.

## 0.4.0 - 2026-11-13

Source tag `nim/v0.4.0`.

### Added

- Transport-seam OpenTelemetry OTLP/HTTP sink `newOtelSink` with allowlisted
  event data, deterministic trace and span IDs, and bounded `OTEL_HTTP` errors.
- Document retriever seam with `Document`, `Retriever`, `FuncRetriever`, and
  `retrieveDocuments`; negative limits raise `RETRIEVER_INVALID`.
- Synchronous subagent delegation seam with `SubagentRequest`, `SubagentResult`,
  `SubagentTask`, and `subagentRun`; invalid parent session or agent IDs raise
  `SUBAGENT_INVALID`.

## 0.3.0 - 2026-11-12

Source tag `nim/v0.3.0`.

### Added

- Transport-seam MCP client with initialize handshake, paginated tool listing,
  duplicate tool and repeated cursor rejection, typed tool calls, and close.