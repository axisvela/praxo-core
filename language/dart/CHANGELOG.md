# Changelog

## Unreleased

## 0.23.1 - 2027-01-01

Source tag `dart/v0.23.1`.

- Remove the redundant model cast in `Agent` lifecycle streaming so `dart pub publish` validation completes without warnings.

- Add native lifecycle-v1 observer hooks and bounded OTLP lifecycle adapter with explicit flush, strict W3C propagation, metrics, topology and privacy tests; use monotonic lifecycle timing.

- Add the native SPEC 0.5.0 execution-correlation profile: typed snapshot, reference, causal-link, and untrusted validation; run/action/attempt, retry, resume, context resolution and projection; strict W3C trace context and bounded observation/envelope/worker/MCP codecs; worker/MCP context adoption; and product reference mappings, with fixture-driven tests.

## 0.23.0 - 2026-12-30

Source tag `dart/v0.23.0`.

- Remove the legacy ungoverned `SubagentManager`; migrate tests, examples and documentation to governed `Contract04Delegation`. Shared `SubagentRequest`, `SubagentResult`, `SubagentTask` and `SubagentRunner` DTOs remain.

## 0.22.0 - 2026-12-28

Source tag `dart/v0.22.0`.

- Add read-only execution correlation, including candidate runner visibility.
- Release canceled governed queue capacity and suppress late canceled results;
  cancellation is not runner-exit confirmation.
- Cover legacy and final candidate policy backend failures before tool effects.
  Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

## 0.21.0 - 2026-12-25

Source tag `dart/v0.21.0`.

- Stage source release `0.21.0` with public `SPEC_VERSION` `0.4.0`; pub.dev remains
  at `0.14.0` until a separate authorized publication.
- Add native `Contract04Config.assemble` / `load`, structured diagnostics,
  trusted MCP/extension binding plans, frozen tool identities, revision handles,
  bounded reverse cleanup and idempotent teardown.
- Add `Contract04Delegation.admit`, reservation/dispatch/release/cancel methods
  and `launchAgent` / `runAgent`: opaque parent handles, inherited policy chains,
  narrowed frozen scopes, immutable depth, one root budget ledger and bounded
  same-isolate event-loop worker admission before queuing.
- Harden public `Agent.run` policy failure and preparation/approval boundaries.
  `AgentOptions.prepareTool` edits are snapshotted before authorization; explicit
  HITL edits are reauthorized, approval callback mutation rejects without tool
  effects, and final call history matches execution and result IDs.
- Preserve the legacy `tool/portable_config.dart` binding to exact `0.3.0`
  (including explicit rejection of `0.4.0`); generic `SubagentManager` does not
  become governed delegation. The historical candidate-specific version
  constants remain scoped to its `0.3.0` execution path, as in batch-2 languages;
  the public runtime `SPEC_VERSION` in `praxo_core.dart` is `0.4.0`.
- Migration: explicitly use `Contract04Config` for `0.4.0` definitions and provide
  trusted model/policy/tool bindings; use `Contract04Delegation` rather than
  injecting parent IDs or resetting budgets. `intentionalChanges`: present
  optional MCP mismatch rejects; nested non-finite/overflow numbers reject;
  delegation requires three explicit budgets and host-derived depth; MCP IDs
  use the schema grammar, including `catalog.v1`.
- Verify all active component fixtures, real Agent budgets/policies, async
  admission, native stdio and loopback HTTP MCP teardown/rollback, and an
  isolated source archive consumer with runtime-file omission negative control.
  HTTP JSON-RPC requests now send exact UTF-8 Content-Length. Stdio close waits
  for child termination. Only Windows Dart 3.13.7 was executed locally.
- No executable generation is required or performed: artifact consumers run
  Dart source with the existing runtime. AOT executable checks are
  `blocked_by_user_no_exe`; no SEP bypass or executable renaming is used.

## 0.20.0 - 2026-12-23

Source tag `dart/v0.20.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.
- Reject HITL approval handlers that mutate the proposed tool call or its arguments after approval; the call fails with `AGENT_APPROVAL_DENIED` and zero tool effects.

## 0.19.0 - 2026-12-22

Source tag `dart/v0.19.0`.

- Reject non-2xx empty-body MCP Streamable HTTP responses before returning success; add loopback coverage for redirect refusal, 8 MiB response bound, header/body timeouts and cleanup.
- Fail closed before sending when synchronous Harmovela/OpenTelemetry event sink transports are not injected, because `RawSynchronousSocket` cannot enforce timeout; inject a bounded transport.

## 0.18.0 - 2026-12-21

Source tag `dart/v0.18.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.17.1 - 2026-12-21

Source tag `dart/v0.17.1`.

- Remove an unused pub.dev validation warning parameter from portable pattern translation.

## 0.17.0 - 2026-12-21

Source tag `dart/v0.17.0`.

- Enforce the `praxo-re2-portable-v1` JSON Schema pattern profile with
  structural backtracking guards, rejecting unsupported syntax and pathological
  quantifier or nesting structures, and reject malformed schema shapes.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.
- Add optional execution deadlines with propagated remaining-time helpers,
  terminal outcome ledgers (`OutcomeRecord`, `OutcomeLedger`,
  `MemoryOutcomeLedger`), and local secondary-error retention on primary
  errors.

## 0.16.0 - 2026-12-20

Source tag `dart/v0.16.0`.

## 0.15.1 - 2026-12-19

Source tag `dart/v0.15.1`.

- Remove an unused import flagged by pub.dev package validation.

## 0.15.0 - 2026-12-19

Source tag `dart/v0.15.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.

- Bound plugin admission to 64 pending exchanges, include queue waiting in the
  timeout, and reject invalid response versions. Queue overload returns
  `INVALID_REQUEST`; expired queued requests are not sent to the plugin.
- Plugin environments no longer inherit ambient variables. Pass required
  variables explicitly in `PluginProcessConfig.env`.

## 0.14.0 - 2026-12-18

Source tag `dart/v0.14.0`.

- Harden MCP streams and plugin lifecycle/process groups; bound provider and event-sink reads.
- Fail closed on unbounded synchronous provider HTTP transport; add optional PII redacted event sink.

## 0.13.0 - 2026-12-13

Source tag `dart/v0.13.0`.

- Resolve experimental portable-config extensions only after model, tool, and
  policy binding, so a missing binding has no extension side effect.
- No stable API or active wire contract change.

## 0.12.2 - 2026-12-12

Source tag `dart/v0.12.2`; pub.dev publication follows.

- Whitelist the reference application `bin/` path in the repository ignore rules
  so pub validation no longer reports a checked-in ignored file; the package
  still excludes `application/` via `.pubignore`.
- The portable-config loader pilot is unchanged.

## 0.12.1 - 2026-12-12

Source tag `dart/v0.12.1`; pub.dev publication follows.

- Exclude the reference application directory from the published package to
  clear the pub validation warning. The portable-config loader pilot is
  unchanged.

## 0.12.0 - 2026-12-12

Source tag `dart/v0.12.0`; pub.dev publication follows.

- Add an internal experimental portable-configuration loader with strict
  duplicate-key detection, schema and semantics validation, declarative
  extensions, and tool scope.
- No stable public API or wire contract change.

## 0.11.0 - 2026-12-06

Source tag `dart/v0.11.0`; pub.dev publication and the shared release binding are
separate steps. This release promotes the governed entry to the `0.3.0` execution
contract with `SPEC_VERSION` `0.3.0`.

### Added

- Release `package:praxo_core/candidate.dart` with `CandidateOptions`,
  `CandidateRunner`, `CandidateError`, `CandidateMiddleware`, the finite
  `Boundary` classifier, and ERR-03/OBS-01 helpers.
- Require Policy and a declared tool scope at candidate run entry unless
  independently opted out, with explicit empty scope permitting zero tools.
- Snapshot all-registered tool names at assembly and freeze effective run
  configuration at each entry.
- Reconcile recorded `toolCalls` with final authorized ids, names and arguments
  after HITL and middleware edits and pair results by final id (EXEC-01).
- Apply one declared `modelMiddleware` ordering to streaming and non-streaming
  calls (EXEC-02).
- Observe every started batch outcome through `onToolResult` with a bounded
  `maxParallelTools` observer and keep the first error primary (EXEC-03).
- Check `cancellation` before terminal commit; pre-commit cancellation prevents
  completion and exactly one terminal event is delivered (EXEC-04).
- Keep the first primary error through `afterRun` cleanup and sink reporting
  failures (EXEC-05).
- Report `SINK_DELIVERY_FAILED` for `run.completed` delivery without emitting
  `run.failed` (EXEC-06).
- Add `effects` and `outcome` for independent execution state, reason code and
  effect certainty (ERR-03), and `metricLabels` for bounded metric labels
  (OBS-01).
- Add an isolated `dart pub` packaged allow/deny consumer.

### Compatibility

- `Agent(AgentOptions(...))` remains the permissive legacy path. Adopting
  `CandidateRunner` is explicit and can introduce earlier rejections. The
  conformance runner now targets `0.3.0`. No shared wire or Go API change.

## 0.10.0 - 2026-12-03

Source tag `dart/v0.10.0`; pub.dev publication pending.

### Added

- Add the optional `KelivelaConfig`, `KelivelaSession`, `KelivelaTransport`, and
  sandbox-backed `fs.read`, `fs.write`, `fs.list`, `fs.delete`, and `fs.execute`
  tools, with open, attach, and close lifecycle handling.

### Security

- Keep Windows drive separators intact, resolve links before parent segments,
  and freeze grant roots at checker construction.

- Resolve policy paths against the real filesystem, including dangling
  symlinks and Windows drive-relative rejection, before containment checks.

## 0.9.0 - 2026-11-30

Source tag `dart/v0.9.0`; pub.dev publication pending.

- Snapshot approved tool arguments before policy checks and event emission so a
  sink cannot change the arguments that execute.

## 0.8.2 - 2026-11-27

Source tag `dart/v0.8.2`.

### Changed

- Add dartdoc comments across the public API so pub.dev documents the exported
  classes, constructors, fields, methods, and typedefs. No public API or wire
  change.

## 0.8.1 - 2026-11-27

Source tag `dart/v0.8.1`.

### Changed

- Reorder the README so install, quickstart, examples, tutorials, and reference
  applications appear before internals, and publish the scenario tutorials,
  reference-application status, and community links on pub.dev. No public API
  or wire change.

## 0.8.0 - 2026-11-26

Source tag `dart/v0.8.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.6.2 - 2026-11-18

Source tag `dart/v0.7.0`.

Source tag `dart/v0.6.2`; pub.dev publication follows the release workflow.

### Added

- Representative-chain, advanced-delegation, and the expanded task-oriented
  example index, including MCP, OTel/Harmovela, and governance checks.
- Registry README links for the current example set.

### Compatibility

- No public API or wire change; `SPEC_VERSION` remains `0.2.0`.

## 0.7.0 - 2026-11-20

### Added

- Deterministic representative-chain example covering MCP, final-argument
  authorization, governed child delegation, OTel/Harmovela events, and an edited
  denial with zero effects.
- Advanced-delegation example plus six application-level governance checks.

## 0.6.1 - 2026-11-16

Source tag `dart/v0.6.1`.

### Added

- A minimal `example/` entry for pub.dev and a README index for the thirteen
  repository examples.
- GitHub Actions OIDC publishing configuration in the monorepo.

### Changed

- The published archive excludes the plural `language/go/examples/` directory; the README
  links the full examples from the repository.
- Corrected the published version reference to `0.4.0` while the source moves to
  `0.6.1`.

## 0.6.0 - 2026-11-15

Source tag `dart/v0.6.0`.

### Added

- HITL interrupt decisions via `AgentOptions.interruptOn`,
  `onInterruptDecision`, and `onInterrupt`, with approve, edit, reject, and
  respond actions, `tool.interrupt` events, and edit reauthorization.

## 0.5.0 - 2026-11-15

Source tag `dart/v0.5.0`.

### Added

- `AgentOptions.requirePolicy` rejects construction without a policy hook.
- `AgentOptions.requireToolScope` rejects construction with an empty
  `allowedTools` list.
- Both guards are opt-in and default to `false`.

## 0.4.0 - 2026-11-13

Source tag `dart/v0.4.0`.

### Added

- OpenTelemetry OTLP/HTTP sink over an injected `OtelTransport`.
- Retriever document/query/limit seam with `FuncRetriever`.
- Synchronous subagent delegation seam with `SubagentManager`.
- MCP Streamable HTTP (2025-03-26) transport and client support.

## 0.3.0 - 2026-11-12

Source tag `dart/v0.3.0`.

- Add native Anthropic Messages and Gemini generateContent adapters with sync
  and async transports.
- Add a stdio MCP client with pagination, tool calls, timeouts, and
  cancellation notifications.

## 0.1.1

- Publish the package to pub.dev as `praxo_core` with publisher metadata,
  `lib/praxo_core.dart`, and the conventional `test/` layout.

## 0.1.0

- Initial Dart Core package for the PRAXO-CORE agent framework.
- Implements all eleven conformance vector groups.
- Includes the agent loop, tools, policy, events, memory, checkpoints, context,
  middleware, JSON Schema, and plugin manifest parsing.
