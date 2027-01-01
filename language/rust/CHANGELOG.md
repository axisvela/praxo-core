# Rust Core Release Notes

## Unreleased

- Add the native SPEC `0.5.0` execution-correlation profile module
  `praxo_core::correlation` with snapshot/ref/causal validation, untrusted
  handling, run/action/attempt/retry/resume/context/projection transitions,
  strict W3C observation propagation, envelope/worker/MCP codecs, context
  adoption, product mappings, and frozen correlation errors, plus native
  runners covering all 56 hand vectors and 24 COR scenarios.
- Add optional `agent::LifecycleObserver` hooks and `otel::Lifecycle`
  `lifecycle-v1` observation with real run, policy, model/tool action and
  attempt spans and durations, W3C `traceparent`/`tracestate` propagation,
  span links, bounded lifecycle metrics, non-blocking transport export, and
  privacy defaults excluding correlation IDs and sensitive payloads. Legacy
  event projection remains separate and does not duplicate the legacy failure
  metric.

## 0.28.0 - 2026-12-30

Source tag `rust/v0.28.0`.

- Remove the legacy ungoverned `delegation::SubagentManager` public API under
  the dated compatibility exception; migrate callers to governed
  `contract04::delegation` (`Node`, `DelegationManager`). Shared `delegation`
  request/result/task/runner DTOs remain.

## 0.27.0 - 2026-12-28

Source tag `rust/v0.27.0`.

- Add read-only execution correlation and consistently classify policy backend
  failures without authorizing tool effects.
- Align legacy and governed delegation cancellation with runner settlement;
  suppress late canceled results and use bounded waits and close.
- Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

## 0.26.0 - 2026-12-25

Source tag `rust/v0.26.0`.

- Raise `SPEC_VERSION` and `SDK_VERSION` to `0.4.0` / `0.26.0`; conformance vectors select active `spec/vectors` while the legacy portable-config loader stays bound to `0.3.0`.
- Add public native `0.4.0` governance with all 11 common `v1.json` vectors on real Agent runs (`contract04::governance`).
- Add public native `0.4.0` portable configuration and host-bound MCP validation, preflight and lifecycle support (`contract04::config`, `portableconfig`).
- Add public native `0.4.0` governed delegation with root-owned budgets, inherited policies, frozen scopes and thread-based concurrency/cancellation (`contract04::delegation`).
- Add packed-crate consumer acceptance covering the `0.4.0` contract.

## 0.25.0 - 2026-12-23

Source tag `rust/v0.25.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.

## 0.24.0 - 2026-12-22

Source tag `rust/v0.24.0`.

- Reject empty non-2xx MCP Streamable HTTP responses before returning success; add transport-seam regression.
- Add loopback fixtures for the Harmovela default HTTP transport covering successful posting and redirect refusal.
- Bound the Harmovela default transport connect phase with a 10-second timeout.

## 0.23.0 - 2026-12-21

Source tag `rust/v0.23.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.22.0 - 2026-12-21

Source tag `rust/v0.22.0`.

## 0.21.0 - 2026-12-20

Source tag `rust/v0.21.0`.

## 0.20.0 - 2026-12-19

Source tag `rust/v0.20.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.

- Resolve an absolute Python interpreter for plugin regression fixtures before
  clearing the child environment; retain inherited-pipe and backpressure checks.
- Plugin child environments default to token-only and Unix cleanup targets the
  process group. Supply required runtime variables explicitly in `ProcessConfig.env`.

## 0.19.0 - 2026-12-18

Source tag `rust/v0.19.0`.

- Harden MCP streams/redirects/JSON schema, path descendants, process cleanup, and bounded provider/sink reads.
- Align provider usage/Gemini completion, enforce portable schema patterns, and add optional PII block policy/redacted event sink.

## 0.18.0 - 2026-12-13

Source tag `rust/v0.18.0`.

- Preflight every experimental portable-config extension before installing it,
  and add optional `ExtensionInstaller::cleanup` calls in reverse order after a
  later failure. Cleanup errors do not replace the primary diagnostic; final
  teardown remains host-owned.

## 0.17.0 - 2026-12-12

Source tag `rust/v0.17.0`; crates.io publication follows.

- Add the internal portable-configuration loader with strict JSON parsing,
  schema/semantics validation, declarative extensions, and tool scope.
- No public API or wire contract change; the contract remains `0.3.0`.

## 0.16.0 - 2026-12-08

Source tag `rust/v0.16.0`; crates.io publication follows.

- Prepare the next minor source release after `0.15.0`.
- No public API or wire contract change; the contract remains
  `SPEC_VERSION` `0.3.0`.
- This is not a 1.0 or maturity promotion.


## 0.15.0 - 2026-12-05

Source tag `rust/v0.15.0`; crates.io publication follows.

- Adopt `SPEC_VERSION` 0.3.0 with governed defaults, stable execution
  classification, and explicit independent opt-outs. Retain the 0.2.0 vectors
  for unmigrated implementations.

## Unreleased


- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.
- Apply configured model middleware to streaming requests, including request and
  response edits, short-circuiting and explicit fallback. Provider and delta
  callbacks remain on the caller thread; middleware runs on a scoped worker when
  configured. Retained downstream handlers reject after the stream invocation
  ends, before entering the provider.
- Preserve streaming callback errors across wrapper recovery/retry. No public
  API or shared wire change; target the next 0.x minor with this behavioral change
  documented. This does not activate the proposed next execution contract or
  promote the Rust package to 1.0.

## 0.14.1 - 2026-12-04

Source tag `rust/v0.14.1`; crates.io publication follows.

- Regenerate the validated crate with `cargo package` before publication so the
  release checksum gate compares bytes instead of a dry-run artifact. No shared
  wire change; `SPEC_VERSION` remains `0.2.0`.

## 0.14.0 - 2026-12-04

Source tag `rust/v0.14.0`; crates.io publication follows.

- Make the KELIVELA adapter available with the tagged Core source. No shared
  wire change; `SPEC_VERSION` remains `0.2.0`.

## 0.13.0 - 2026-11-30

Source tag `rust/v0.13.0`; crates.io publication pending.

- Accumulate streamed OpenAI-compatible tool calls, usage, and finish reason
  instead of returning only text deltas.

## 0.12.0 - 2026-11-29

Source tag `rust/v0.12.0`; crates.io publishes `0.12.0`.

### Compatibility

- Next minor for runtime hardening. Review checkpoint validation, cancellation,
  and bounded process-plugin I/O when upgrading from `0.11.1`; unsafe inputs
  may now be rejected. The shared wire contract remains `SPEC_VERSION` `0.2.0`.

### Security

- Bound the plugin response channel so unsolicited frames fail fast.

- Bound plugin response lines before allocating a complete frame.

## 0.11.1 - 2026-11-27

Source tag `rust/v0.11.1`.

### Changed

- Publish the README's scenario tutorials, reference-application status, and
  full community links on the crates.io page. No public API or wire change.

## 0.11.0 - 2026-11-26

Source tag `rust/v0.11.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.10.0 - 2026-11-20

Source tag `rust/v0.10.0`.

### Added

- Process plugin host and provider streaming updates.

## 0.9.2 - 2026-11-18

Source tag `rust/v0.9.2`; crates.io publication follows the release workflow.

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

Source tag `rust/v0.9.0`; crates.io publication is pending.

### Added

- `AgentOptions::require_policy` rejects construction without a policy hook.
- `AgentOptions::require_tool_scope` rejects construction with an empty
  `allowed_tools` list.
- Both guards are opt-in and default to `false`.
- Optional `http-ureq` feature with an OpenAI-compatible HTTP client
  (`OpenAICompatible::with_ureq`), including tool-call mapping, usage mapping,
  and streaming content.
- `language/go/examples/live-model` source-mode Ollama/OpenAI-compatible example.

## 0.8.0 - 2026-11-14

Source tag `rust/v0.8.0`. crates.io publishes `praxo-core==0.8.0` from that tag.

### Added

- Local subagent delegation (`delegation::SubagentManager`) with
  launch/check/wait/update/cancel and terminal states.
- Retriever seam (`retriever::Document`, `Retriever`, `Func`).

## 0.7.0 - Unreleased

Planned source tag `rust/v0.7.0`.

### Added

- OpenTelemetry event sink (`adapters::otel::Sink`) over a caller-supplied
  OTLP/HTTP transport, with deterministic trace/span identifiers, default
  event-data exclusion, and an explicit data-key allowlist.

## 0.6.0 - 2026-11-12

Source tag `rust/v0.6.0`.

### Added

- MCP Streamable HTTP (2025-03-26) transport and client support.
- Anthropic Messages and Gemini generateContent adapters with caller-supplied
  transports.

## 0.4.0 - 2026-11-10

Source release tag `rust/v0.4.0`. The crates.io package `praxo-core==0.4.0` is
published from that tag through Trusted Publishing.

### Added

- `model` module for provider-neutral messages, tool specs, requests,
  responses, and usage.
- `adapters::openai_compat` OpenAI-compatible model client with an injectable
  HTTP transport.
- `adapters::harmovela` lifecycle event sink with an injectable transport.
- `adapters::mcp` native stdio MCP client, tool adapters, and registry helper.
- API snapshot `api/0.4.0.txt`.

### Changed

- Adapter implementations live under `src/adapters/`; Core remains free of
  provider-specific runtime dependencies.

## 0.3.0 - 2026-11-02

Source release tag `rust/v0.3.0`. The crates.io package `praxo-core==0.3.0` is
published from that tag through Trusted Publishing.

### Added

- `hitl` module with `Interrupt`, `InterruptAction`, `InterruptDecision`,
  `InterruptHandler`, and `InterruptApproval`.
- `AgentOptions::interrupt_on`, `on_interrupt_decision`, and `on_interrupt`.
  Interrupted calls emit `tool.interrupt`, edited arguments are reauthorized,
  and reject/respond follow the Core contract.
- API snapshot `api/0.3.0.txt`.

## 0.2.0 - 2026-11-01

Source release tag `rust/v0.2.0`. The crates.io package remains `0.1.4` until a
registry publication is completed.

### Added

- `Agent::run_stream` and `AgentOptions::streaming_model` for streaming agent
  runs.
- `CancellationToken` and `AgentOptions::cancellation`.
- `AgentOptions::max_parallel_tools` with bounded tool concurrency.
- `openai_compat::parse_stream`, an SSE parser that rejects truncated and
  half-packet streams.
- API snapshot `api/0.2.0.txt`.

### Changed

- `StreamingModel::generate_stream` now accepts
  `&mut dyn FnMut(&str) -> Result<()>` so callback failures abort the run.
  Implementations must return `Ok(())` from the callback on success.

### Fixed

- Final tool names are checked against the allowlist, middleware-mutated names
  and arguments are reauthorized, and the final registered tool is executed.
- Middleware entered before a startup failure is cleaned up without run events.
- Later after-run callbacks continue after one fails, and cleanup failures after
  success fail the run closed.
- Parallel tools preserve authorization, result, and after-tool order.

### Compatibility

- Additive options and methods are backward compatible for callers.
- The `StreamingModel` callback signature is a breaking change for streaming
  model implementors; update callbacks to return `Result<()>`.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## Earlier Releases

See the repository [changelog](../../CHANGELOG.md) for `0.1.x` history.
