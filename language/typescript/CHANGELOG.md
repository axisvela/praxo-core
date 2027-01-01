# TypeScript Core Release Notes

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

Source tag `typescript/v0.29.0`.

- Remove the ungoverned legacy `SubagentManager`. Use
  `contract04.DelegationManager` for governed child delegation; shared DTO
  types and `SubagentUpdateUnsupported` remain in `src/delegation.ts`.

## 0.28.0 - 2026-12-28

Source tag `typescript/v0.28.0`.

- Add read-only execution correlation and harden policy decisions, run isolation
  and adapter lifecycle. Failed authorization cannot authorize tool effects.
- Align legacy and governed delegation cancellation with runner settlement;
  suppress late canceled results and use bounded waits and close.
- Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

- Decouple `adapters/kelivela` build and module load from the optional
  `@axisvela/kelivela-open` package: clean clones compile `dist/adapters/kelivela`
  without it, injected clients and `clientFactory` run without it, and the default
  `Client` is loaded lazily only on construction.
- Expose `contract04` as a namespace export from the package root
  (`import { contract04 } from "@axisvela/praxo-core"`) in addition to the
  `dist/contract04` submodule, leaving existing root exports and legacy `0.3.0`
  loaders unchanged.
- Fix legacy `SubagentManager` queue race: `launch()` now returns a `queued`
  snapshot and defers runner dispatch to a later macrotask, so canceling right
  after `launch()` leaves the task `canceled` without ever calling `runner.run`.
  Running-task cancellation remains non-blocking.

## 0.27.0 - 2026-12-27

Source tag `typescript/v0.27.0`.

- Expose the native `dist/contract04` public configuration/MCP and
  governed-delegation entry points with public-entry and isolated npm artifact
  checks. Legacy `0.3.0` loader behavior and published `0.26.0` claims remain
  unchanged; see `docs/contract04.md` for migration and cleanup boundaries.

## 0.26.0 - 2026-12-24

Source tag `typescript/v0.26.0`.

## 0.25.0 - 2026-12-23

Source tag `typescript/v0.25.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.
- Reject HITL approval handlers that mutate the proposed tool call or its arguments after approval; the call fails with `AGENT_APPROVAL_DENIED` and zero tool effects.

## 0.24.0 - 2026-12-22

Source tag `typescript/v0.24.0`.

- Refuse redirects in default OpenTelemetry sink and metrics HTTP transports.

## 0.23.0 - 2026-12-21

Source tag `typescript/v0.23.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.22.0 - 2026-12-21

Source tag `typescript/v0.22.0`.

## 0.21.1 - 2026-12-20

Source tag `typescript/v0.21.1`.

Maps deadline aborts deterministically to the dedicated deadline error even when
the timer fires before the local clock reaches the deadline; no public API or
wire contract change.

## 0.21.0 - 2026-12-20

Source tag `typescript/v0.21.0`.

## 0.20.0 - 2026-12-19

Source tag `typescript/v0.20.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.

## 0.19.0 - 2026-12-18

Source tag `typescript/v0.19.0`.

- Bound streams/MCP/provider/event-sink reads, harden cancellation/JSON/PII preservation, and guard portable regex complexity.
- Align provider usage/Gemini completion, release readers in finally, and add optional PII block policy/redacted event sink.

## 0.18.0 - 2026-12-13

Source tag `typescript/v0.18.0`.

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

Source tag `typescript/v0.17.0`; npm publication follows.

- Add the internal portable-configuration loader with strict JSON parsing,
  schema/semantics validation, declarative extensions, and tool scope.
- No public API or wire contract change; `SPEC_VERSION` remains `0.3.0`.

## 0.16.0 - 2026-12-08

Source tag `typescript/v0.16.0`; npm publication follows.

- Prepare the next minor source release after the published `0.15.1`.
- No public API or wire contract change; the contract remains
  `SPEC_VERSION` `0.3.0`.
- This is not a 1.0 or maturity promotion.


## 0.15.1 - 2026-12-08

Source tag `typescript/v0.15.1`; npm publication follows.

- Documentation-only patch: reorder the npm package page around install, a
  five-minute quickstart, governance, compact adapter links, examples, and
  compatibility details; move community links to the footer.
- Add governance and embodied-AI discovery keywords. No exported API change
  against `0.15.0`; `SPEC_VERSION` remains `0.3.0`.

## 0.15.0 - 2026-12-08

Source tag `typescript/v0.15.0`; npm publication follows.

- Next-minor candidate before any 1.0 decision. No exported TypeScript API
  change against `0.14.0`; API signatures differ only in version metadata.
- Add candidate-source runtime coverage for Node 20/22 on Ubuntu, Windows and
  macOS, plus negative coverage that error classification projections omit
  messages and causes. `SPEC_VERSION` remains `0.3.0`.

## 0.14.0 - 2026-12-05

Source tag `typescript/v0.14.0`; npm publication follows.

- Adopt `SPEC_VERSION` 0.3.0 with governed defaults, stable execution
  classification, and explicit independent opt-outs. Retain the 0.2.0 vectors
  for unmigrated implementations.
## 0.13.2 - 2026-12-04

Source tag `typescript/v0.13.2`; npm publication follows.

- Install the optional KELIVELA Open SDK from its packed tarball before the
  release build. npm 11 skips installing a package that is only an optional
  peer, which broke 0.13.0 and 0.13.1 builds. No package-content change;
  `SPEC_VERSION` remains `0.2.0`.

## 0.13.1 - 2026-12-04

Source tag `typescript/v0.13.1`; npm publication follows.

- Rebuild the 0.13.0 KELIVELA adapter release with the optional SDK available in
  the release build. Package contents are unchanged; `SPEC_VERSION` remains
  `0.2.0`.

## 0.13.0 - 2026-12-04

Source tag `typescript/v0.13.0`; npm publication follows.

- Include the KELIVELA sandbox adapter in the published package and API
  snapshots. No shared wire change; `SPEC_VERSION` remains `0.2.0`.

## 0.12.0 - 2026-11-30

Source tag `typescript/v0.12.0`; npm publication pending.

- Refuse cross-origin redirects in the MCP streamable HTTP transport and the
  Harmovela sink, and validate loopback endpoints by IP.

## 0.11.0 - 2026-11-29

Source tag `typescript/v0.11.0`; npm publishes `0.11.0`.

### Compatibility

- Next minor for runtime hardening. Review checkpoint factories and plugin I/O
  behavior when upgrading from `0.10.1`; unsafe checkpoint properties and plugin
  frames may now be rejected. The shared wire contract remains `SPEC_VERSION`
  `0.2.0`.

### Security

- Ignore non-object plugin response frames so a valid JSON `null`, array, or
  scalar cannot escape the stdout handler and terminate the host.
- Throttle unknown-key JWKS refreshes in the service-auth example.
- Bind execution to the final authorized argument snapshot and refuse
  cross-origin provider redirects.
- Bound incoming plugin frames before buffering a complete line.

- Re-check the final tool name against `allowedTools` after middleware and
  approval rewrites, so an approval handler cannot rename around the allowlist.
- Decode checkpoint payloads as own data properties instead of `Object.assign`,
  preventing a `__proto__` payload from replacing the factory object prototype.

## 0.10.1 - 2026-11-27

Source tag `typescript/v0.10.1`.

### Changed

- Reorder the package README so examples, scenario tutorials, reference
  applications, and community links appear before internal implementation
  details. No API or wire change.

## 0.10.0 - 2026-11-26

Source tag `typescript/v0.10.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.9.0 - 2026-11-20

Source tag `typescript/v0.9.0`.

### Added

- Process plugin host and provider streaming updates.

## 0.8.1 - 2026-11-18

Source tag `typescript/v0.8.1`. npm `0.8.1` was staged for maintainer approval
and then published as `latest`.

### Added

- Representative-chain, advanced-delegation, and the expanded task-oriented
  example index, including MCP, OTel/Harmovela, and governance checks.
- Registry README links for the current example set.

### Compatibility

- No public API or wire change; `SPEC_VERSION` remains `0.2.0`.


## 0.8.0 - 2026-11-15

Source tag `typescript/v0.8.0`.

### Added

- Authenticated HTTP service example with local HMAC or OIDC/JWKS bearer
  identities, tenant policy, an external policy decision endpoint, and
  file-backed checkpoints.

## 0.7.1 - 2026-11-15

### Changed

- Expanded the registry README with a Get started section and a task-oriented example index.

## 0.7.0 - 2026-11-14

Source tag `typescript/v0.7.0`; npm publication is pending.

### Added

- `AgentOptions.requirePolicy` rejects construction without a policy hook.
- `AgentOptions.requireToolScope` rejects construction with an empty
  `allowedTools` list.
- Both guards are opt-in and default to `false`.

## 0.6.0 - 2026-11-14

Source tag `typescript/v0.6.0`. npm publishes `@axisvela/praxo-core@0.6.0` from
that tag.

### Added

- OpenTelemetry event sink (`src/adapters/otel.ts`) over a caller-supplied
  OTLP/HTTP transport, with default event-data exclusion and an explicit
  data-key allowlist.
- Local subagent delegation (`src/delegation.ts`) with
  launch/check/wait/update/cancel and terminal states.
- Retriever seam (`src/retriever.ts` `Document`, `Retriever`, `FuncRetriever`).

### Fixed

- The OpenAI-compatible adapter now emits `tool_calls` and `tool_call_id`
  instead of the core wire names, so tool-result follow-ups work with strict
  endpoints such as DeepSeek.

## 0.5.0 - 2026-11-12

Source tag `typescript/v0.5.0`.

### Added

- MCP Streamable HTTP (2025-03-26) transport and client support.
- Native Anthropic Messages and Gemini generateContent model adapters.
- OpenAI-compatible provider presets for OpenAI, DeepSeek, Kimi/Moonshot,
  OpenRouter, Groq, and Together.

## 0.3.0 - 2026-11-10

Source tag `typescript/v0.3.0`. npm publishes `@axisvela/praxo-core@0.3.0` as
`latest`.

### Added

- Harmovela HTTP event sink in `src/adapters/harmovela.ts`.
- stdio MCP client in `src/adapters/mcp.ts` with fake-server tests.
- Adapter sources remain under `src/adapters/`.

### Compatibility

- Additive; the `0.2.2` public API remains available.

## 0.2.2 - 2026-11-08

Source tag `typescript/v0.2.2`. The tag workflow stages the npm package.

### Changed

- Registry README links now use absolute GitHub URLs so npm renders working
  `REGISTRY.md`, `llms.txt`, and `llms.md` links.

### Compatibility

- No runtime or public API changes.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.2.1 - 2026-11-08

Source tag `typescript/v0.2.1`. The tag workflow stages the npm package.

### Changed

- Package metadata and README now describe the published consumer starter,
  governed negative checks, and coding-agent integration guidance.

### Compatibility

- No runtime or public API changes.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.2.0 - 2026-11-02

Source tag `typescript/v0.2.0`. The tag workflow stages the npm package.

### Added

- Human-in-the-loop interrupt decisions through `interruptOn`,
  `onInterruptDecision`, and `onInterrupt`.
- `Interrupt` and `InterruptDecision` with approve/edit/reject/respond actions.
  Interrupted calls emit `tool.interrupt` and edited arguments are reauthorized.

### Compatibility

- New options are optional and default to disabled.
- The Core contract remains `SPEC_VERSION` `0.2.0`.
