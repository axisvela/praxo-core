# C# Core Release Notes

## Unreleased

## 0.26.1 - 2027-01-01

Source tag `csharp/v0.26.1`.

- Republish the package as `0.26.1` after post-publish NuGet verification compared retrieved archive bytes with a rebuilt local archive; verify NuGet package identity and nuspec version instead of raw archive digests.

- Add public native SPEC `0.5.0` execution correlation profile
  (`Praxo.Core.Correlation`) covering snapshot/ref/causal-link validation,
  transitions, strict W3C trace context, observation, worker/MCP envelope
  propagation and adoption, product mappings, and JSON operation helpers.
- Native tests pass all 56 contract correlation vectors and all 24 COR
  scenarios, including `AGENT_CORRELATION_INVALID` and
  `AGENT_CORRELATION_CONFLICT` failure checks.

## 0.26.0 - 2026-12-30

Source tag `csharp/v0.26.0`.

- Remove the legacy ungoverned `Delegation.SubagentManager`; use
  `Praxo.Core.Delegation.GovernedDelegation04` with the shared
  `SubagentRequest`, `SubagentResult`, `SubagentTask`, and runner contracts.

## 0.25.0 - 2026-12-28

Source tag `csharp/v0.25.0`.

- Add read-only execution correlation and fail closed on invalid or throwing
  policy decisions, distinguishing backend failures from explicit denial.
- Correct legacy and governed delegation cancellation settlement and release
  canceled queue slots without refunding cumulative child-run budgets.
- Use bounded waits; cancel does not confirm runner exit. Keep SPEC `0.4.0`;
  the proposed `0.5.0` correlation profile is not activated.

## 0.24.0 - 2026-12-25

Source tag `csharp/v0.24.0`.

- Adopt `SPEC_VERSION` `0.4.0` (`PraxoSpec.SPEC_VERSION`) and select active `spec/vectors` (`0.4.0`) in the conformance runner while keeping the legacy `0.3.0` portable-config loader bound to `0.3.0` only.
- Pass all 11 common `governance` vectors (`spec/contract-0.4.0/governance.json`) on real `Agent` runs covering final tool/argument reauthorization, approval snapshot integrity, explicit HITL edit reauthorization, consistent history, and fail-closed policy backend errors; the Go-only `on-tool-call` seam is explicitly skipped and never counted as a pass.
- Add public native `0.4.0` portable configuration and host-bound MCP loader (`Praxo.Core.Config04.PortableConfig04`) with strict JSON/schema/semantic validation, host-bound MCP planning, full preflight before transport/extension effects, owned-lease bounded cleanup preserving primary errors, and frozen revision/tool/scope assembly.
- Add public native `0.4.0` governed delegation (`Praxo.Core.Delegation.GovernedDelegation04`) with root-owned atomic budget ledger, immutable depth and narrowed scope, inherited policy chain, reservation/dispatch boundaries, bounded admission queue, and cancellation propagation over real `Agent` runs.

## 0.23.0 - 2026-12-23

Source tag `csharp/v0.23.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.
- Reject HITL approval handlers that mutate the proposed tool call or its arguments after approval; the call fails with `AGENT_APPROVAL_DENIED` and zero tool effects.

## 0.22.0 - 2026-12-21

Source tag `csharp/v0.22.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.21.0 - 2026-12-21

Source tag `csharp/v0.21.0`.

- Enforce the `praxo-re2-portable-v1` JSON Schema pattern profile and reject
  unsupported syntax, pathological backtracking structures, and malformed
  schema shapes consistently with the shared subset.
- Preserve alternation output, character-class escape output, Unicode class
  range guards, and empty-active quantifier overlap resets in the portable
  pattern translator.

## 0.20.0 - 2026-12-20

Source tag `csharp/v0.20.0`.

## 0.19.0 - 2026-12-19

Source tag `csharp/v0.19.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.

## 0.18.0 - 2026-12-18

Source tag `csharp/v0.18.0`.

- Harden path link resolution, JSON numbers, redirects, provider/MCP/event-sink response bounds, plugin deadlines, and request headers.
- Add optional PII block policy and redacted event sink aligned with shared rules.

## 0.17.0 - 2026-12-13

Source tag `csharp/v0.17.0`.

- Preflight every experimental portable-config extension before installing it,
  and add optional `IPortableExtensionInstaller.Cleanup` calls in reverse order
  after a later failure. Cleanup errors do not replace the primary diagnostic;
  final teardown remains host-owned.

## 0.16.0 - 2026-12-12

Source tag `csharp/v0.16.0`; NuGet publication follows.

- Add the internal portable-configuration loader with strict JSON parsing,
  schema/semantics validation, declarative extensions, and tool scope.
- No public API or wire contract change; `SPEC_VERSION` remains `0.3.0`.

## 0.15.1 - 2026-12-05

Source tag `csharp/v0.15.1`; NuGet publication follows.

- Release the first C# 0.15.x artifact under 0.15.1 because the protected
  `csharp/v0.15.0` tag cannot be moved.
- The isolated `.nupkg` consumer now declares an explicit all-registered tool
  scope for governed defaults. No public API or contract change.

## 0.15.0 - 2026-12-05

Source tag `csharp/v0.15.0`; NuGet publication follows.

- Adopt `SPEC_VERSION` 0.3.0 with governed defaults, stable execution
  classification, and explicit independent opt-outs. Retain the 0.2.0 vectors
  for unmigrated implementations.
## 0.14.0 - 2026-12-04

Source tag `csharp/v0.14.0`; NuGet publication follows.

- Release `Praxo.Core` together with `Praxo.Core.Kelivela` 0.1.0, the optional
  KELIVELA sandbox adapter. No shared wire change; `SPEC_VERSION` remains
  `0.2.0`.

## 0.13.0 - 2026-11-30

Source tag `csharp/v0.13.0`.

- Accumulate streamed tool calls and spawn MCP commands without a shell.

## 0.12.0 - 2026-11-29

Source tag `csharp/v0.12.0`.

### Security

- Reject plugin response frames above the configured byte limit.

- Re-check the final allowlist after approval and execute the authorized
  argument snapshot rather than a callback-visible call.

## 0.11.1 - 2026-11-27

Source tag `csharp/v0.11.1`.

### Fixed

- Publish the README with scenario tutorials, reference applications, and
  community links in package-friendly order. No API or wire change.

## 0.11.0 - 2026-11-26

Source tag `csharp/v0.11.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.10.0 - 2026-11-20

Source tag `csharp/v0.10.0`.

### Added

- Process plugin host and provider streaming updates.

## 0.9.2 - 2026-11-18

Source tag `csharp/v0.9.2`; NuGet publication follows the release workflow.

### Added

- Representative-chain, advanced-delegation, and the expanded task-oriented
  example index, including MCP, OTel/Harmovela, and governance checks.
- Registry README links for the current example set.

### Compatibility

- No public API or wire change; `SPEC_VERSION` remains `0.2.0`.


## 0.9.1 - 2026-11-15

### Changed

- Expanded the registry README with a Get started section and a task-oriented example index.

## 0.9.0 - 2026-11-14

Source tag `csharp/v0.9.0`; NuGet publication is pending.

### Added

- `AgentOptions.RequirePolicy` rejects construction without a policy hook.
- `AgentOptions.RequireToolScope` rejects construction with an empty
  `AllowedTools` list.
- Both guards are opt-in and default to `false`.

## 0.8.0 - 2026-11-14

Source tag `csharp/v0.8.0`. NuGet publishes `Praxo.Core==0.8.0` from that tag.

### Added

- Local subagent delegation (`Delegation.SubagentManager`) with
  launch/check/wait/update/cancel and terminal states.
- Retriever seam (`Retriever.Document`, `Retriever`, `FuncRetriever`).

## 0.7.0 - Unreleased

Planned source tag `csharp/v0.7.0`.

### Added

- OpenTelemetry event sink (`OtelSink`) over a caller-supplied OTLP/HTTP
  transport, with deterministic trace/span identifiers, default event-data
  exclusion, and an explicit data-key allowlist.

## 0.6.0 - 2026-11-12

Source tag `csharp/v0.6.0`.

### Added

- MCP Streamable HTTP (2025-03-26) transport and client support.
- Native Anthropic Messages and Gemini generateContent model adapters.

## 0.4.0 - 2026-11-10

Source release tag `csharp/v0.4.0`. The tag workflow publishes
`Praxo.Core@0.4.0` on NuGet.

### Added

- OpenAI-compatible model adapter with an injectable HTTP transport.
- Harmovela lifecycle event sink with an injectable transport.
- Native stdio MCP client, tool adapters, and registry helper.

### Changed

- Adapter implementations live under `Praxo.Core/Adapters/`; Core remains free
  of provider-specific dependencies.
- MCP default client version is `0.4.0`.

## 0.3.0 - 2026-11-02

Source release tag `csharp/v0.3.0`. The tag workflow published
`Praxo.Core@0.3.0` on NuGet.

### Added

- `Interrupt`, `InterruptAction`, `InterruptDecision`, `IInterruptHandler`, and
  `IInterruptApproval`.
- `AgentOptions.InterruptOn`, `OnInterruptDecision`, and `OnInterrupt`.
  Interrupted calls emit `tool.interrupt`, edited arguments are reauthorized,
  and reject/respond follow the Core contract.

## 0.2.0 - 2026-11-01

Source release tag `csharp/v0.2.0`. The NuGet package remains `Praxo.Core@0.1.2`
until publication.

### Added

- `Agent.RunStream` for streaming agent runs.
- `AgentOptions.CancellationToken` for cooperative cancellation.
- `AgentOptions.MaxParallelTools` for bounded parallel tool execution.
- Completion and half-packet validation for OpenAI-compatible SSE streams.
- API coverage for the C# Behavior Lab scenarios.

### Fixed

- Final tool names are checked against the allowlist, middleware changes are
  reauthorized, and the final registered tool is executed.
- Middleware entered before a startup failure is cleaned up without run events.
- Later after-run callbacks continue after one fails, and cleanup failures after
  success fail the run closed.
- Parallel tools preserve result and after-tool order.

### Compatibility

- Additive options and methods are backward compatible for callers.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## Earlier Releases

See the repository [changelog](../../CHANGELOG.md) for `0.1.x` history.
