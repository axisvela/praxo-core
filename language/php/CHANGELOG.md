# PHP Core Release Notes

## Unreleased

- Add lifecycle-v1 OTLP regression tests to the regular test entry point.
  Start tool actions before authorization and close prepared/skipped actions
  without fabricating tool attempts. Split OTLP payload assembly from lifecycle
  state management.
- Add public native SPEC `0.5.0` execution correlation profile
  (`Praxo\Core\Correlation\Correlation`) covering snapshot/ref/causal-link
  validation, transitions, strict W3C trace context, observation, worker/MCP
  envelope propagation and adoption, product mappings, and failure codes.
- Native tests pass all 56 contract correlation vectors and all 24 COR
  scenarios, including `AGENT_CORRELATION_INVALID` and
  `AGENT_CORRELATION_CONFLICT` failure checks.

## 0.28.0 - 2026-12-30

Source tag `php/v0.28.0`.

- Remove the legacy ungoverned `SubagentManager`; use the 0.4.0 governed
  `Contract04\DelegationManager` with the shared `SubagentRequest`,
  `SubagentResult`, `SubagentTask`, and `SubagentRunner` seam.

## 0.27.0 - 2026-12-28

Source tag `php/v0.27.0`.

- Add read-only execution correlation, including candidate runner visibility,
  and validate policy decision construction before tool effects.
- Align governed delegation cancellation and suppress late canceled results.
  Preserve the documented synchronous execution boundary.
- Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

## 0.26.0 - 2026-12-25

Source tag `php/v0.26.0`.

- Raise `SPEC_VERSION` to `0.4.0`.
- Add public native 0.4.0 governance with all 11 common `v1.json` vectors on the real Agent path (`Praxo\Core\Contract04\Governance`).
- Add public native 0.4.0 portable configuration and host-bound MCP validation, preflight and lifecycle support (`ConfigLoader`, `ConfigAssembler`).
- Add public native 0.4.0 governed delegation with root-owned budgets, inherited policies, frozen scopes and Fiber-based concurrency/cancellation (`DelegationManager`, `DelegationNode`).
- Add packaged consumer acceptance covering the 0.4.0 contract.

## 0.25.0 - 2026-12-23

Source tag `php/v0.25.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.
- Reject HITL approval handlers that mutate the proposed tool call or its arguments after approval; the call fails with `AGENT_APPROVAL_DENIED` and zero tool effects.

## 0.24.0 - 2026-12-22

Source tag `php/v0.24.0`.

- Reject empty non-2xx MCP Streamable HTTP responses before returning success; add subclass regression and loopback redirect coverage.
- Add loopback redirect-refusal fixtures for OpenAI-compatible, Anthropic and Gemini default HTTP transports.
- Preserve response status lines for default PHP HTTP transports after reading streamed bodies; add loopback default success and status assertions.

## 0.23.0 - 2026-12-21

Source tag `php/v0.23.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.22.0 - 2026-12-21

Source tag `php/v0.22.0`.

- Enforce the `praxo-re2-portable-v1` JSON Schema pattern profile with
  structural backtracking guards, rejecting unsupported syntax and pathological
  quantifier or nesting structures, and reject malformed schema shapes.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.
- Add run-scoped execution deadlines, bounded memory outcome ledgers recording
  one terminal outcome per run, and local secondary-error retention for cleanup,
  reporting, and ledger failures without replacing the primary result or error.

## 0.21.0 - 2026-12-20

Source tag `php/v0.21.0`.

## 0.20.0 - 2026-12-19

Source tag `php/v0.20.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.

## 0.19.0 - 2026-12-18

Source tag `php/v0.19.0`.

- Isolate plugin environments and process groups, bound provider/MCP/event-sink responses, validate headers and PII redaction.
- Add optional PII block policy and redacted event sink.

## 0.18.1 - 2026-12-14

Source tag `php/v0.18.1`. Replacement release after the Packagist `v0.18.0` version was deleted and could not be re-indexed. No public API or wire contract change.

## 0.18.0 - 2026-12-13

Source tag `php/v0.18.0`.

- Resolve experimental portable-config extensions only after model, tool, and
  policy binding, so a missing binding has no extension side effect.
- File entry points bound reads before parsing.
- No stable API or active wire contract change.

## 0.17.0 - 2026-12-12

Source tag `php/v0.17.0`; split-repository synchronization and Packagist
publication follow.

- Add an internal experimental portable-configuration loader with strict
  duplicate-key/UTF-8 scanning, schema and semantics validation, declarative
  extensions, and tool scope.
- No stable public API or wire contract change.

## 0.16.0 - 2026-12-09

Source tag `php/v0.16.0`; split-repository synchronization and Packagist
publication follow.

- Add the review-only Drupal content copilot module host under
  `application/drupal-content-copilot`.
- Reorder the Packagist README as a PHP Framework page with Get started and
  Quickstart first, collapsed adapters, and Development at the end.
- No Core API or wire contract change; the contract remains
  `SPEC_VERSION` `0.3.0`.
- This is not a 1.0 or maturity promotion.


## 0.15.0 - 2026-12-08

Source tag `php/v0.15.0`; split tag `v0.15.0` at `1ea0bf7` is published
on Packagist.

- Prepare the next minor source release after `0.14.0`.
- No public API or wire contract change; the contract remains
  `SPEC_VERSION` `0.3.0`.
- This is not a 1.0 or maturity promotion.


## 0.14.0 - 2026-12-06

Source tag `php/v0.14.0`; Packagist publication follows the split repository.
This release declares execution `SPEC_VERSION` `0.3.0` for the governed
`new Agent($options, new ExecutionControls(...))` path and promotes the former
candidate API to the released `api/0.14.0.txt` snapshot.

- Rewrite recorded assistant tool calls to the final authorized name, id and
  arguments chosen by middleware or approval, and pair every tool result with
  the effective call id (EXEC-01).
- Apply the declared model middleware ordering to streaming and non-streaming
  calls through the same chain (EXEC-02).
- Prepare a full batch before invocation, observe every started tool outcome
  even after an earlier failure, and keep the first error primary (EXEC-03).
- Linearize cancellation against terminal commit: an accepted pre-commit
  cancellation prevents completion, while a committed completion is not
  overwritten and emits exactly one terminal event (EXEC-04).
- Preserve the first primary error across secondary cleanup and reporting
  failures (EXEC-05), and keep a `run.completed` delivery failure separate from
  any opposite `run.failed` claim (EXEC-06).
- Add `ExecutionOutcome`, `EffectEvidence` and `EffectCertainty` so execution
  state, reason code and effect certainty stay independent. No code alone proves
  zero effects or authorizes retry; `retryAuthorized` requires verified effect
  evidence plus explicit retry safety (ERR-03).
- Add `ExecutionMetricLabels` with the bounded `{code, category, operation}`
  projection; run/session ids, messages, tool names, URLs, arguments and causes
  are rejected (OBS-01).
- Require Policy and explicit scope at governed run entry unless independently
  opted out; accept explicit empty scope, snapshot all-registered names at
  assembly, and copy effective run configuration before callbacks.
- Keep stable boundary classifications, local native causes, allowlisted error
  projection, and trusted identity preservation.
- Add `tests/package_governance_consumer.php`, which loads a staged packaged
  artifact and runs governed allow plus deny scenarios with no checkout fallback.

### Compatibility And Migration

- The one-argument `new Agent($options)` path retains the legacy permissive
  behavior; it is not governed by default. Use the second `ExecutionControls`
  argument for the released 0.3.0 governed path.
- Switch conformance from the supported `0.2.0` vectors to the active `0.3.0`
  vectors. The vector groups are unchanged, so existing scenarios keep running.
- `ToolResult::$error` widened from `?PraxoException` to `?\Throwable` so a
  started batch can observe raw invocation failures. Code that expected only
  `PraxoException` should handle `Throwable` or catch the classified rethrow.
- `batchToolInvoker` may now return a `ToolResult` for an individual started
  call to report a per-call error; returning a plain value still means success.
- All requested tool calls are prepared and authorized before the first
  invocation. A call-limit or pre-invocation failure therefore rejects the batch
  before any tool runs, matching the reference loop.
- `runStream` now applies `modelMiddleware`; a wrapper that was only exercised
  in non-streaming mode will also run for streaming calls.
- Catch both `ExecutionFailure` and legacy `PraxoException`, and rebuild Agents
  to refresh all-registered name snapshots. See [execution guidance](CANDIDATE.md).

## 0.13.0 - 2026-12-04

Source tag `php/v0.13.0`; Packagist publication follows the split repository.

- Next minor after the KELIVELA sandbox adapter. No shared wire change;
  `SPEC_VERSION` remains `0.2.0`.

## 0.12.0 - 2026-11-30

Source tag `php/v0.12.0`; Packagist publication follows the split repository.

- Stop following redirects in the Harmovela and OpenTelemetry sinks so event
  bodies are not forwarded to another origin.

## 0.11.0 - 2026-11-29

Source tag `php/v0.11.0`.

### Security

- Apply start and invoke timeouts to plugin pipe reads and writes.

- Bound plugin request and response frames and abort an oversized stream.

- Re-check the final allowlist after approval, execute the authorized argument
  snapshot, and refuse provider redirects that would forward credentials.

## 0.10.2 - 2026-11-28

Source tag `php/v0.10.2`.

### Fixed

- Include `src/PluginProcessHost.php` and every canonical runtime file in the
  Packagist split artifact, restoring Composer autoload and the consumer path.
- Verify the full split inventory and an isolated Composer allow/deny consumer,
  including a missing-plugin negative control, before publication.

### Changed

- Add the `praxocore` discovery alias, relevant Composer keywords, and ordered
  installation, example, tutorial, application, and community entries.
- No public API or shared wire change. The API snapshot is unchanged from 0.10.1.

## 0.10.1 - 2026-11-27

Source tag `php/v0.10.1`.

### Fixed

- Publish a new Packagist tag after the previous split tag reference diverged.
- Refresh the package README with scenario tutorials, reference applications,
  and community links. No API or wire change.

## 0.10.0 - 2026-11-26

Source tag `php/v0.10.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.9.0 - 2026-11-20

Source tag `php/v0.9.0`.

### Added

- `PluginProcessHost` supervises a JSON-Lines plugin child with token
  authentication.

## 0.8.2 - 2026-11-18

Source tag `php/v0.8.2`; Packagist publication follows the split-repository release.

### Added

- Representative-chain, advanced-delegation, and the expanded task-oriented
  example index, including MCP, OTel/Harmovela, and governance checks.
- Registry README links for the current example set.

### Compatibility

- No public API or wire change; `SPEC_VERSION` remains `0.2.0`.


## 0.8.1 - 2026-11-15

### Changed

- Expanded the registry README with a Get started section and a task-oriented example index.

## 0.8.0 - 2026-11-15

Source tag `php/v0.8.0`.

### Added

- Opt-in `requirePolicy` guard: agent construction fails with
  `AGENT_INVALID_OPTIONS` when a policy is required but no policy hook is
  configured.
- Opt-in `requireToolScope` guard: agent construction fails with
  `AGENT_INVALID_OPTIONS` when tool scope is required but `allowedTools` is
  empty.

## 0.7.0 - 2026-11-13

Source tag `php/v0.7.0`.

### Added

- OpenTelemetry event sink (`OtelSink`) over a caller-supplied OTLP/HTTP
  transport.
- Synchronous subagent seam (`SubagentManager`, `SubagentRunner`); PHP has no
  in-process thread manager.
- Retriever seam (`Document`, `Retriever`, `FuncRetriever`).

## 0.6.0 - 2026-11-12

Source tag `php/v0.6.0`.

### Added

- MCP Streamable HTTP (2025-03-26) transport and client support.
- Native Anthropic Messages and Gemini generateContent model adapters.
- Minimal stdio MCP client with pagination, tool calls, timeouts, and
  cancellation notifications.

## 0.4.1 - 2026-11-09

Source release tag `php/v0.4.1`. Packagist publishes
`axisvela/praxo-core==0.4.1` from split tag `v0.4.1`.

### Added

- Optional `Praxo\Core\Adapters\OpenAICompatible` adapter. It is not required
  by the Core and is not included in the `0.4.0` package.

### Fixed

- `composer.json` now declares `src/autoload.php` through `autoload.files`, so a
  Composer consumer loads the SDK classes. Published `0.4.0` does not contain
  this metadata; consumers on `0.4.0` must require the package autoload file
  after `vendor/autoload.php` until `0.4.1` is published.
- The conformance API check reads the snapshot version from `composer.json`
  instead of a hardcoded `0.3.0` path.

### Compatibility

- The new adapter is additive. Existing `0.4.0` classes and methods are
  unchanged; `api/0.4.1.txt` adds only the adapter surface.

## 0.4.0 - 2026-11-02

Source release tag `php/v0.4.0`. Packagist publishes
`axisvela/praxo-core==0.4.0` from split tag `v0.4.0`.

### Added

- Human-in-the-loop interrupt decisions through `AgentOptions::$interruptOn`,
  `$onInterruptDecision`, and `$onInterrupt`.
- `Interrupt`, `InterruptAction`, and `InterruptDecision` with approve/edit/
  reject/respond actions. Interrupted calls emit `tool.interrupt` and edited
  arguments are reauthorized.
- API snapshot `api/0.4.0.txt`.

## 0.3.0 - 2026-11-01

Source version `0.3.0`; tag creation is a release step. The Packagist package
remains `axisvela/praxo-core@0.1.0` until publication.

### Added

- Caller-provided `batchToolInvoker` and `maxParallelTools` for bounded
  cooperative parallel tool dispatch.
- API snapshot `api/0.3.0.txt`.

### Compatibility

- New `AgentOptions` fields are additive.
- The Core does not create threads; the batch invoker owns concurrency and the
  native test uses PHP Fibers.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.2.0 - 2026-11-01

Source release tag `php/v0.2.0`. The Packagist package remains
`axisvela/praxo-core@0.1.0` until publication.

### Added

- `Agent::runStream` and streaming model callbacks.
- Cancellation through `AgentOptions::cancellation`.
- `parseSseStream` for OpenAI-compatible SSE streams.
- API snapshot `api/0.2.0.txt`.

### Fixed

- Final tool names are checked against the allowlist, middleware changes are
  reauthorized, and the final registered tool is executed.
- Middleware entered before a startup failure is cleaned up without run events.
- Later after-run callbacks continue after one fails, and cleanup failures after
  success fail the run closed.
- Truncated and half-packet SSE streams are rejected.

### Compatibility

- New options and methods are backward compatible for callers.
- Parallel tool execution remains unsupported: PHP has no standard threads, and pcntl/parallel extensions are not portable across CLI, FPM, and Windows.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## Earlier Releases

See the repository [changelog](../../CHANGELOG.md) for `0.1.x` history.
