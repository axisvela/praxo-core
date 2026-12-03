# Swift Core Release Notes

## 0.12.0 - 2026-12-03

Source tag `swift/v0.12.0`.

- Add the optional `KelivelaConfig`, `KelivelaSession`, and sandbox-backed
  `fs.read`, `fs.write`, `fs.list`, `fs.delete`, and `fs.execute` tools over the
  caller-supplied `ProviderTransport` seam.
- Fix the `PluginProcessHost.maxFrameBytes` references that blocked Swift
  typechecking.

## 0.11.0 - 2026-11-30

Source tag `swift/v0.11.0`.

- Bound plugin-process writes by the invocation deadline and drain stderr
  continuously with a fixed retention cap.

## 0.10.0 - 2026-11-29

Source tag `swift/v0.10.0`.

### Security

- Fail closed when resolution budget is exhausted, keep parent segments until
  links are resolved, and reject empty grant roots.

- Resolve policy paths through symlinks and the nearest existing ancestor, and
  stop lowercasing paths on case-sensitive filesystems.
- Fail conformance when a required vector group is missing or empty, and when
  an unknown group is present without a runner.

## 0.9.0 - 2026-11-26

Source tag `swift/v0.9.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.8.0 - 2026-11-20

Source tag `swift/v0.8.0`.

### Added

- Process plugin host and provider streaming updates.

## 0.7.1 - 2026-11-18

Source tag `swift/v0.7.1`; the split repository publishes plain `0.7.1`.

### Added

- Representative-chain, advanced-delegation, and the expanded task-oriented
  example index, including MCP, OTel/Harmovela, and governance checks.
- Registry README links for the current example set.

### Compatibility

- No public API or wire change; `SPEC_VERSION` remains `0.2.0`.

## 0.7.0 - 2026-11-15

Source tag `swift/v0.7.0`.

### Added

- HITL interrupt decisions via `AgentOptions.interruptOn`,
  `onInterruptDecision`, and `onInterrupt`, with approve, edit, reject, and
  respond actions.
- `AgentOptions.middleware` provides tool middleware that runs before the
  interrupt check.

## 0.6.0 - 2026-11-15

Source tag `swift/v0.6.0`.

### Added

- `AgentOptions.requirePolicy` rejects `Agent` construction when no policy hook
  is configured.
- `AgentOptions.requireToolScope` rejects `Agent` construction when
  `allowedTools` is empty.
- Both guards are opt-in and default to `false`.

## 0.5.0 - 2026-11-13

Source tag `swift/v0.5.0`.

### Added

- OpenTelemetry OTLP/HTTP sink over an injected `OtelTransport`.
- Retriever document/query/limit seam with `FuncRetriever`.
- Synchronous subagent delegation seam with `SubagentManager`.

## 0.4.0 - 2026-11-12

Source tag `swift/v0.4.0`.

### Added

- MCP Streamable HTTP (2025-03-26) transport and client support.