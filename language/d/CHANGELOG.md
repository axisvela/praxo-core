# D Core Release Notes

## 0.10.0 - 2026-12-03

Source tag `d/v0.10.0`.

- Add the optional KELIVELA sandbox adapter with `fs.read`, `fs.write`,
  `fs.list`, `fs.delete`, and `fs.execute`, a caller-supplied transport, base64
  helpers from the standard library, and open/attach/close lifecycle handling.

## 0.9.2 - 2026-12-01

Source tag `d/v0.9.2`.

- Rename the plugin token buffer variable that used the D keyword `out`;
  `source/plugin_process_tests.d` now compiles with DMD 2.113.

## 0.9.1 - 2026-12-01

Source tag `d/v0.9.1`.

- Add DUB `tags` and `documentation` metadata; no runtime or API changes.

## 0.9.0 - 2026-11-30

Source tag `d/v0.9.0`.

- Use an OS CSPRNG for plugin tokens and reject mismatched response ids.

## 0.8.0 - 2026-11-26

Source tag `d/v0.8.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.7.0 - 2026-11-20

Source tag `d/v0.7.0`.

### Added

- `ProcessHost` supervises a JSON-Lines plugin child with token
  authentication.
- Deterministic representative-chain example covering MCP, final-argument
  authorization, governed child delegation, OTel/Harmovela events, and an edited
  denial with zero effects.
- Advanced-delegation example plus six application-level governance checks.

## 0.6.0 - 2026-11-15

Source tag `d/v0.6.0`.

### Added

- First-class HITL interrupt decisions (`praxo.hitl`) with `approve`, `edit`,
  `reject`, and `respond` actions, `tool.interrupt` events, and
  `AGENT_APPROVAL_DENIED`, `AGENT_INTERRUPT_UNHANDLED`, and
  `AGENT_INTERRUPT_DECISION_INVALID` errors.
- `AgentOptions.interruptOn`, `onInterruptDecision`, `onInterrupt`, and
  before-tool middleware ordering.
- Deterministic HITL core tests and `language/go/examples/hitl`.

## 0.5.0 - 2026-11-15

Source tag `d/v0.5.0`.

### Added

- `AgentOptions.requirePolicy` rejects construction without a policy hook.
- `AgentOptions.requireToolScope` rejects construction with an empty
  `allowedTools` list.
- Both guards are opt-in and default to `false`.

## 0.4.0 - 2026-11-13

Source tag `d/v0.4.0`.

### Added

- OpenTelemetry OTLP/HTTP event sink (`praxo.otel.OtelSink`).
- Document retriever seam (`praxo.retriever`).
- Synchronous subagent delegation seam (`praxo.delegation`).

## 0.3.0 - 2026-11-12

Source tag `d/v0.3.0`.

### Added

- MCP Streamable HTTP (2025-03-26) transport and client support.