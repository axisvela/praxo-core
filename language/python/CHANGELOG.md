# Python Core Release Notes

## Unreleased

- Add the native SPEC 0.5.0 execution correlation profile: snapshot/ref/causal
  validation with untrusted handling, run/action/attempt/retry/resume/context
  transitions, projection, strict W3C traceparent/tracestate helpers,
  observation/envelope/worker/MCP `_meta` codecs, worker/MCP context adoption,
  product mappings, bounded `AGENT_CORRELATION_INVALID`/`CONFLICT` errors, and
  a native fixture/COR-01..24 conformance runner.
- Add the `lifecycle-v1` OpenTelemetry lifecycle observer: Core lifecycle
  observation hooks, real run/policy/model/tool/attempt spans and durations,
  span links, lifecycle metrics with bounded labels, legacy event projection
  dedup, W3C `traceparent`/`tracestate` propagation, and privacy defaults that
  exclude prompts, arguments, results, grants, tokens, credentials and raw error
  messages.

## 0.29.0 - 2026-12-30

Source tag `python/v0.29.0`.

- Remove the ungoverned legacy `SubagentManager` from `praxo` and
  `praxo.delegation`. Use `praxo.contract04.DelegationManager` for governed
  child delegation; shared `Subagent*` DTO and runner contracts remain.

## 0.28.0 - 2026-12-28

Source tag `python/v0.28.0`.

- Add read-only execution correlation, including candidate runs, and harden
  policy decision validation, backend failure handling and run isolation.
- Correct legacy and governed delegation cancellation settlement and suppress
  late canceled results. Use bounded waits; cancel does not confirm runner exit.
- Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

- Document and regression-test legacy `SubagentManager` queued cancellation:
  canceling immediately after `launch()` leaves the task `CANCELED` with zero
  entries into `runner.run`; runtime logic is unchanged.

## 0.27.0 - 2026-12-27

Source tag `python/v0.27.0`.

- Expose `praxo.contract04` public configuration/MCP and governed-delegation
  entry points over the native implementations. Legacy `0.3.0` loader behavior
  is unchanged and published `0.26.0` packages retain their earlier claims. See
  `docs/contract04.md` for migration and cleanup requirements. Candidate API
  snapshots and public-entry tests are separate from published-package acceptance.

## 0.26.0 - 2026-12-24

Source tag `python/v0.26.0`.

## 0.25.0 - 2026-12-23

Source tag `python/v0.25.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.
- Reject HITL approval handlers that mutate the proposed tool call or its arguments after approval; the call fails with `AGENT_APPROVAL_DENIED` and zero tool effects.

## 0.24.0 - 2026-12-22

Source tag `python/v0.24.0`.

- Map MCP Streamable HTTP timeouts to `MCP_TIMEOUT` and classify Harmovela/OpenTelemetry default transport timeouts as `PraxoError`; add loopback timeout and redirect fixtures.
- Classify OpenAI-compatible, Anthropic and Gemini default HTTP timeouts as `PraxoError`; add loopback stalled-body fixtures.

## 0.23.0 - 2026-12-21

Source tag `python/v0.23.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.22.0 - 2026-12-21

Source tag `python/v0.22.0`.

## 0.21.0 - 2026-12-20

Source tag `python/v0.21.0`.

## 0.20.0 - 2026-12-19

Source tag `python/v0.20.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.

## 0.19.0 - 2026-12-18

Source tag `python/v0.19.0`.

- Bound SSE/provider/MCP reads, align usage/Gemini completion semantics, serialize process-host exchanges, and harden portable regex/schema validation.
- Add optional PII block policy/redacted event sink and split agent tool helpers below the source guardrail.

## 0.18.0 - 2026-12-13

Source tag `python/v0.18.0`.

- Preflight every experimental portable-config extension and resolve model,
  tool, and policy bindings before extension callbacks execute. Plans now all
  precede installation; hosts must not rely on interleaved plan/install ordering.
- Reject non-finite numeric overflow such as nested extension `1e999` during
  parsing with `CONFIG_JSON_INVALID`. Such values are outside the documented
  portable JSON domain; ordinary finite exponent values remain accepted.
- Add an optional `ExtensionInstaller.cleanup` hook: after a later failure,
  already activated values are cleaned up in reverse order, and cleanup errors do
  not replace the primary diagnostic. Final teardown remains host-owned; this is
  not transactional installation.
- No stable API, active wire contract, or version change.

## 0.17.0 - 2026-12-12

Source tag `python/v0.17.0`; PyPI publication follows.

- Add an internal experimental portable-configuration loader (`praxo.portable_config`)
  with strict duplicate-key/UTF-8 scanning, schema and semantics validation,
  declarative extensions, and tool scope. It is not part of the stable API snapshot.
- No stable public API or wire contract change; the contract remains
  `SPEC_VERSION` `0.3.0`.

## 0.16.0 - 2026-12-08

Source tag `python/v0.16.0`; PyPI publication follows.

- Prepare the next minor source release after `0.15.0`.
- No public API or wire contract change; the contract remains
  `SPEC_VERSION` `0.3.0`.
- This is not a 1.0 or maturity promotion.


## 0.15.0 - 2026-12-05

Source tag `python/v0.15.0`; PyPI publication follows.

- Adopt `SPEC_VERSION` 0.3.0 with governed defaults, stable execution
  classification, and explicit independent opt-outs. Retain the 0.2.0 vectors
  for unmigrated implementations.
## 0.14.0 - 2026-12-04

Source tag `python/v0.14.0`; PyPI publication follows.

- Include the KELIVELA sandbox adapter in the published package and API
  snapshots. No shared wire change; `SPEC_VERSION` remains `0.2.0`.

## 0.13.0 - 2026-11-30

Source tag `python/v0.13.0`; PyPI publication pending.

- Refuse cross-origin redirects in the Streamable HTTP MCP transport by reusing
  the provider origin-bound opener.

## 0.12.0 - 2026-11-29

Source tag `python/v0.12.0`; PyPI publishes `0.12.0`.

### Fixed

- Reject checkpoint allowlist envelopes that omit the required `data` field
  instead of accepting the factory default. An explicit `"data": null` remains
  valid.

### Compatibility

- Next minor for runtime hardening. Review final-argument authorization and
  bounded plugin I/O behavior when upgrading from `0.11.2`; previously accepted
  unsafe inputs may now be rejected. The shared wire contract remains
  `SPEC_VERSION` `0.2.0`.

### Security

- Compare final tool arguments with JSON type fidelity so boolean/number and
  integer/float representation changes made by middleware or HITL trigger final
  reauthorization.
- Throttle unknown-key JWKS refreshes in the service-auth example, fetch JWKS
  outside the cache lock, and cover the throttle with a regression test.
- Bound the plugin response queue so unsolicited frames cannot grow memory without limit.

- Bind execution to the final authorized argument snapshot.
- Bound incoming plugin frames before queueing a complete line.

## 0.11.2 - 2026-11-27

Source tag `python/v0.11.2`.

### Fixed

- Correct the package README's current-version status line. No API or wire change.

## 0.11.1 - 2026-11-27

Source tag `python/v0.11.1`.

### Changed

- Reorder the package README so examples, scenario tutorials, reference
  applications, and community links appear before internal implementation
  details. No API or wire change.

## 0.11.0 - 2026-11-26

Source tag `python/v0.11.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.10.0 - 2026-11-20

Source tag `python/v0.10.0`.

### Added

- Process plugin host and provider streaming updates.

## 0.9.1 - 2026-11-18

Source tag `python/v0.9.1`; PyPI publication follows the release workflow.

### Added

- Representative-chain, advanced-delegation, and the expanded task-oriented
  example index, including MCP, OTel/Harmovela, and governance checks.
- Registry README links for the current example set.

### Compatibility

- No public API or wire change; `SPEC_VERSION` remains `0.2.0`.


## 0.9.0 - 2026-11-15

Source tag `python/v0.9.0`.

### Added

- External policy decision service integration and an authenticated HTTP service
  example with HMAC bearer identity, tenant policy, and file-backed
  checkpoints.

## 0.8.1 - 2026-11-15

### Changed

- Expanded the registry README with a Get started section and a task-oriented example index.

## 0.8.0 - 2026-11-14

Source tag `python/v0.8.0`; PyPI publication is pending.

### Added

- `AgentOptions.require_policy` rejects construction when no policy hook is
  configured.
- `AgentOptions.require_tool_scope` rejects construction when `allowed_tools`
  is empty.
- Both guards are opt-in and default to `False`.

## 0.7.0 - 2026-11-14

Source tag `python/v0.7.0`. PyPI publishes `praxo-core==0.7.0` from that tag.

### Added

- OpenTelemetry event sink (`praxo.adapters.otel.OtelSink`) over a
  caller-supplied OTLP/HTTP transport, with default event-data exclusion and an
  explicit data-key allowlist.
- Local subagent delegation (`praxo.delegation.SubagentManager`) with
  launch/check/wait/update/cancel and terminal states.
- Retriever seam (`praxo.retriever.Document`, `Retriever`, `FuncRetriever`).

### Fixed

- The OpenAI-compatible adapter now emits `tool_calls` and `tool_call_id`
  instead of the core wire names, so tool-result follow-ups work with strict
  endpoints such as DeepSeek.

## 0.6.0 - 2026-11-12

Source tag `python/v0.6.0`.

### Added

- MCP Streamable HTTP (2025-03-26) transport and client support.
- Native Anthropic Messages and Gemini generateContent model adapters.
- OpenAI-compatible provider presets for OpenAI, DeepSeek, Kimi/Moonshot,
  OpenRouter, Groq, and Together.

## 0.4.1 - 2026-11-10

Source tag `python/v0.4.1`. PyPI publishes `praxo-core==0.4.1` from that tag.
This supersedes the `0.4.0` source tag, whose release build failed on an outdated
installed-smoke version assertion.

### Fixed

- `installed_smoke.py` now checks the `0.4.1` package version.

## 0.4.0 - 2026-11-10

Source tag `python/v0.4.0`; PyPI publication is pending. The published package
remains `0.3.2`.

### Added

- Harmovela HTTP event sink in `praxo.adapters.harmovela`.
- stdio MCP client in `praxo.adapters.mcp` with fake-server tests.
- Adapter sources now live under `praxo/adapters/`.

### Compatibility

- Additive; the existing `0.3.2` public API remains available.

## 0.3.2 - 2026-11-08

Source tag `python/v0.3.2`. The PyPI package is published by the tag workflow.

### Changed

- Registry README links now use absolute GitHub URLs so PyPI renders working
  `REGISTRY.md`, `llms.txt`, and `llms.md` links.

### Compatibility

- No runtime or public API changes.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.3.1 - 2026-11-08

Source tag `python/v0.3.1`. The PyPI package is published by the tag workflow.

### Changed

- Package metadata and README now describe the published consumer starter,
  governed negative checks, and coding-agent integration guidance.

### Compatibility

- No runtime or public API changes.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.3.0 - 2026-11-02

Source tag `python/v0.3.0`. The PyPI package is published by the tag workflow.

### Added

- Human-in-the-loop interrupt decisions through `AgentOptions.interrupt_on`,
  `on_interrupt_decision`, and `on_interrupt`.
- `Interrupt` and `InterruptDecision` with approve/edit/reject/respond actions.
  Interrupted calls emit `tool.interrupt` and edited arguments are reauthorized.

### Compatibility

- New options are optional and default to disabled.
- The Core contract remains `SPEC_VERSION` `0.2.0`.
