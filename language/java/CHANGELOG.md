# Java Core Release Notes

## Unreleased

- Add the native SPEC `0.5.0` execution-correlation profile package
  `com.axisvela.praxo.correlation` with snapshot/ref/causal validation,
  untrusted handling, run/action/attempt/retry/resume/context/projection
  transitions, strict W3C observation propagation, envelope/worker/MCP codecs,
  context adoption, product mappings, and frozen correlation errors, plus
  native runners covering all 56 hand vectors and 24 COR scenarios.
- Add optional `agent.LifecycleObserver` hooks and `adapters.OtelLifecycle`
  `lifecycle-v1` observation with real run, policy, model/tool action and
  attempt spans and durations, W3C `traceparent`/`tracestate` propagation,
  span links, bounded lifecycle metrics, non-blocking transport export, and
  privacy defaults excluding correlation IDs and sensitive payloads. Legacy
  event projection remains separate and does not duplicate the legacy failure
  metric.

## 0.29.0 - 2026-12-30

Source tag `java/v0.29.0`.

- Remove the legacy ungoverned `agent.delegation.SubagentManager` public API
  under the dated compatibility exception; migrate callers to governed
  `portableconfig.Contract04Node` and `Contract04Manager`. Shared
  `agent.delegation` request/result/task/runner DTOs and update-unsupported
  types remain.

## 0.28.0 - 2026-12-28

Source tag `java/v0.28.0`.

- Add read-only run correlation and fail closed on invalid or throwing policy
  decisions, retaining the distinction between backend failure and denial.
- Correct legacy and governed delegation cancellation settlement and release
  canceled queue slots without refunding cumulative child-run budgets.
- Use bounded waits; cancel does not confirm runner exit. Keep SPEC `0.4.0`;
  this is not acceptance of the proposed `0.5.0` correlation profile.
- Build source-tag JAR/Release assets only; Maven Central publication is excluded.

## 0.27.0 - 2026-12-27

Source tag `java/v0.27.0`.

- Add the `Contract04` public facade for native SPEC `0.4.0` configuration/MCP
  and governed delegation, with public-entry and isolated JAR artifact checks
  and separate contract04 API snapshots. Legacy `0.3.0` loader behavior and
  published `0.26.0` packages retain their earlier claims; see
  `docs/contract04.md`.

## 0.26.0 - 2026-12-24

Source tag `java/v0.26.0`.

## 0.25.0 - 2026-12-23

Source tag `java/v0.25.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.
- Reject HITL approval handlers that mutate the proposed tool call or its arguments after approval; the call fails with `AGENT_APPROVAL_DENIED` and zero tool effects.

## 0.24.0 - 2026-12-22

Source tag `java/v0.24.0`.

- Bound `McpStreamableHttpTransport` response reads with an async limited body subscriber and a total request/body timeout; cover redirect refusal, response budget, pagination limit, header/body timeouts, SSE and cleanup in `McpHttpSelfTest`, wired into Linux and Windows CI self-test jobs.
- Make Harmovela/OpenTelemetry default clients explicitly refuse redirects; add loopback redirect fixtures and wire both self-tests into Linux and Windows CI.

## 0.23.0 - 2026-12-21

Source tag `java/v0.23.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.22.0 - 2026-12-21

Source tag `java/v0.22.0`.

## 0.21.1 - 2026-12-20

Source tag `java/v0.21.1`.

Preserves sequential tool preparation ordering so a later missing tool does not
replace an earlier primary failure; no public API or wire contract change.

## 0.21.0 - 2026-12-20

Source tag `java/v0.21.0`.

## 0.20.0 - 2026-12-19

Source tag `java/v0.20.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.

## 0.19.0 - 2026-12-18

Source tag `java/v0.19.0`.

- Harden path policy, JSON Schema/portable patterns, provider usage/Gemini completion, cancellation and process lifecycle.
- Add optional PII block policy/redacted event sink and split portable regex complexity checks.

## 0.18.0 - 2026-12-13

Source tag `java/v0.18.0`.

- Preflight every experimental portable-config extension before installing it,
  and add optional `PortableExtensionInstaller.cleanup` calls in reverse order
  after a later failure. Cleanup errors do not replace the primary diagnostic;
  final teardown remains host-owned.

## 0.17.1 - 2026-12-12

Source tag `java/v0.17.1`; Maven Central publication follows.

- Refresh the checked-in API signature constant for the 0.17 line; the 0.17.0
  build failed a signature gate before publication.
- Portable configuration remains the 0.17 feature; no additional API change.

## 0.17.0 - 2026-12-12

Source tag `java/v0.17.0`; Maven Central publication follows.

- Add the package-private portable-configuration loader: strict JSON parsing,
  schema and semantics validation, declarative extensions, and tool scope.
- No public API or wire contract change; `SPEC_VERSION` remains `0.3.0`.

## 0.16.1 - 2026-12-09

Target tag `java/v0.16.1`; Maven Central metadata patch.

- Rename the Maven project and description from Java SDK to Native Java
  Framework for PRAXO-CORE.
- No public API or wire contract change; the contract remains
  `SPEC_VERSION` `0.3.0`.
- This is not a 1.0 or maturity promotion.



## 0.16.0 - 2026-12-08

Target tag `java/v0.16.0`; Maven Central publication follows.

- Prepare the next minor source release after `0.15.2`.
- No public API or wire contract change; the released API snapshot is
  `api/0.16.0.txt` and the contract remains `SPEC_VERSION` `0.3.0`.
- This is not a 1.0 or maturity promotion.


## Unreleased


- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.
- Observe each started parallel tool outcome before raising the first primary
  tool error. Cancelled siblings report a cancellation outcome to observers;
  external cancellation still cancels outstanding work. No public API change.

## 0.15.2 - 2026-12-05

Target tag `java/v0.15.2`; Maven Central publication pending.

- Configure an explicit named tool scope in the isolated final-JAR consumer.
  The 0.15.1 release stopped at this pre-publication check; its tag is retained.
  Runtime behavior and contract 0.3.0 are unchanged from 0.15.1.

## 0.15.1 - 2026-12-05

Source tag `java/v0.15.1`; Maven Central publication follows.

- Cancel outstanding parallel tool futures after the first tool failure while
  preserving that first error. This fixes the cancellation sibling regression in
  0.15.0 without changing the public API or contract version.
- Publish the first Java 0.15.x artifact under 0.15.1 because the protected
  `java/v0.15.0` tag cannot be moved.

## 0.15.0 - 2026-12-05

Source tag `java/v0.15.0`; Maven Central publication follows.

- Adopt `SPEC_VERSION` 0.3.0 with governed defaults, stable execution
  classification, and explicit independent opt-outs. Retain the 0.2.0 vectors
  for unmigrated implementations.
## 0.14.0 - 2026-12-04

Source tag `java/v0.14.0`; Maven Central publishes `0.14.0`.

### Added

- Add the `adapters.Kelivela` sandbox adapter with a caller-supplied transport,
  `open`/`attach` sessions, the five `fs.*` tools, endpoint validation, error
  mapping, `destroy` cleanup confirmation, and `detach` cleanup.
- Add `examples/kelivela` and `KelivelaSelfTest`.

### Compatibility

- New public adapter API and tool surface. No shared wire change; `SPEC_VERSION`
  remains `0.2.0`.

## 0.13.0 - 2026-11-29

Source tag `java/v0.13.0`; Maven Central publishes `0.13.0`.

### Compatibility

- Next minor for runtime hardening and API signature coverage. Review cancellation,
  checkpoint allowlists, and bounded process-plugin I/O when upgrading from
  `0.12.3`; unsafe inputs may now be rejected. The shared wire contract remains
  `SPEC_VERSION` `0.2.0`.

### Security

- Throttle unknown-key JWKS refreshes in the service-auth example, fetch JWKS
  outside the cache monitor, and cover the throttle with a regression test.
- Bound the plugin response queue and fail pending calls when it overflows.

- Reject plugin response frames above the configured byte limit.

- Re-check the final allowlist after approval and execute the authorized
  argument snapshot rather than a callback-visible call.

- Fail conformance when a required vector group is missing or empty, and when
  an unknown group is present without a runner.

## 0.12.3 - 2026-11-27

Source tag `java/v0.12.3`.

### Changed

- Expand the published Maven description with scenario tutorials, reference
  applications, and community entry points. No API or wire change.

## 0.12.2 - 2026-11-27

Source tag `java/v0.12.2`.

### Fixed

- Publish a literal SCM tag in the Maven POM instead of the unresolved
  `${project.version}` property, and keep `Version.SDK_VERSION` aligned. No API
  or wire change.

## 0.12.1 - 2026-11-27

Source tag `java/v0.12.1`.

### Fixed

- Align `Version.SDK_VERSION` with the published Maven artifact version.
- Refresh SCM tag metadata to `java/v0.12.1`. No API or wire change.

## 0.12.0 - 2026-11-26

Source tag `java/v0.12.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.11.0 - 2026-11-20

Source tag `java/v0.11.0`.

### Added

- `plugin.ProcessHost` supervises a JSON-Lines plugin child with token
  authentication, timeout, and cancellation.

## 0.10.0 - 2026-11-14

Source tag `java/v0.10.0`; Maven Central publication is pending.

### Added

- `AgentOptions.requirePolicy` rejects construction without a policy hook.
- `AgentOptions.requireToolScope` rejects construction with an empty
  `allowedTools` list.
- Both guards are opt-in and default to `false`.

## 0.9.0 - 2026-11-14

Source tag `java/v0.9.0`.

### Added

- Local subagent delegation (`agent.delegation.SubagentManager`) with
  launch/check/wait/update/cancel and terminal states.
- Retriever seam (`retriever.Document`, `Retriever`).

### Fixed

- The OpenAI-compatible adapter now emits `tool_calls` and `tool_call_id`
  instead of the core wire names, so tool-result follow-ups work with strict
  endpoints such as DeepSeek.

## 0.8.0 - Not released (included in 0.9.0)

### Added

- OpenTelemetry event sink (`adapters.OtelSink`) over a caller-supplied
  OTLP/HTTP transport, with deterministic trace/span identifiers, default
  event-data exclusion, and an explicit data-key allowlist.

## 0.7.1 - 2026-11-12

Source tag `java/v0.7.1`.

### Fixed

- Treat a missing Anthropic `content_block.input` as an empty object so
  text-only stream blocks do not fail parsing.

## 0.7.0 - 2026-11-12

Source tag `java/v0.7.0`.

### Added

- MCP Streamable HTTP (2025-03-26) transport and client support.
- Native Anthropic Messages and Gemini generateContent model adapters.

## 0.5.0 - 2026-11-10

Source tag `java/v0.5.0`. Maven Central publishes the matching artifact after
the release workflow completes.

### Added

- Harmovela lifecycle event sink with an injectable transport.
- Native stdio MCP client, tool adapters, and registry helper.
- API snapshot `api/0.5.0.txt`.

### Changed

- Adapter implementations live under `com.axisvela.praxo.adapters`; Core remains
  free of provider-specific runtime dependencies.

## 0.4.1 - 2026-11-08

Source tag `java/v0.4.1`. Maven Central publishes the matching artifact after
the release workflow completes.

### Changed

- Package metadata and README now describe the published consumer starter,
  governed negative checks, and coding-agent integration guidance.

### Compatibility

- No runtime or public API changes.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.4.0 - 2026-11-02

Source tag `java/v0.4.0`. Maven Central remains at `0.3.0` until publication.

### Added

- Human-in-the-loop interrupt decisions through `AgentOptions.interruptOn`,
  `onInterruptDecision`, and `onInterrupt`.
- `Interrupt`, `InterruptAction`, and `InterruptDecision` with approve/edit/
  reject/respond actions. Interrupted calls emit `tool.interrupt` and edited
  arguments are reauthorized.

### Compatibility

- New options are optional and default to disabled.
- The Core contract remains `SPEC_VERSION` `0.2.0`.
