# Elixir Core Release Notes

## Unreleased

## 0.27.1 - 2027-01-01

Source tag `elixir/v0.27.1`.

- Resolve the SPEC 0.5.0 correlation fixture directory from `PRAXO_SPEC_ROOT` with repository-relative fallbacks and skip cleanly when fixtures are absent from a packaged consumer, fixing Hex archive validation.

- Add native SPEC `0.5.0` execution-correlation profile support under
  `Praxo.ExecutionCorrelation` with helpers `Praxo.Correlation.Model`,
  `Praxo.Correlation.Transitions`, `Praxo.Correlation.Propagation`, and
  `Praxo.Correlation.Mapping`: snapshot/ref/causal-link validation and
  untrusted handling, `start_run`, `start_action`, `start_attempt`,
  `authorize_retry`, `resume_run`, `add_causal_link`, `add_domain_ref`,
  `resolve_context`, `project`, strict W3C traceparent/tracestate headers,
  observation/envelope/worker/MCP `_meta` codecs, worker/MCP adoption, and
  product mappings with `AGENT_CORRELATION_INVALID` /
  `AGENT_CORRELATION_CONFLICT` errors.
- Add native Elixir runner tests covering all 56 0.5.0 correlation,
  propagation and product-mapping vectors plus COR-01..24 model scenarios
  (`tests/correlation_profile_test.exs`, `tests/correlation_cor_test.exs`),
  and refresh `api/0.27.0.txt` for the added public exports.

## 0.27.0 - 2026-12-30

Source tag `elixir/v0.27.0`.

- Remove the legacy ungoverned `Praxo.SubagentManager` symbols under the named
  2026-12-30 compatibility exception and migrate to `Praxo.Contract04.Delegation`.
  Shared `Praxo.SubagentRequest`, `Praxo.SubagentResult`, and
  `Praxo.SubagentTask` structs remain public.

## 0.26.0 - 2026-12-28

Source tag `elixir/v0.26.0`.

- Add read-only execution correlation, including candidate runner visibility,
  and strictly validate policy decisions and final inherited policy.
- Correct legacy and governed delegation cancellation settlement; observe
  runner exit rather than treating a cancellation request as confirmation.
- Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

## 0.25.0 - 2026-12-25

Source tag `elixir/v0.25.0`.

- Staged source release, not published to Hex. Installation pins remain on
  published `0.24.0`; runtime version is `0.25.0`, `SPEC_VERSION` is `0.4.0`.
- Add public native `Praxo.Contract04.Agent.new/2` and `run/3`,
  `Config.load/3`, revision-pinned `Assembly.run/3` / `release/1`, and
  `Delegation.start/2` / `run_child/6` with opaque parent handles, GenServer
  ledger, reservations, cancellation and admission-before-queue workers.
- Final prepared tool calls are reauthorized, including explicit HITL edits;
  approval callbacks retain immutable original snapshots. Policy errors fail
  closed and recorded final calls/result IDs match execution.
- Intentional changes: reject present optional MCP identity/capability mismatch,
  nested non-finite numbers, duplicate keys, unknown fields and integer overflow;
  use the MCP schema's ID grammar (including `catalog.v1`). Preflight all
  dependencies, close owned resources in reverse order with bounded cleanup,
  preserve borrowed resources, and pin active runs until teardown.
- Governed delegation requires explicit depth and all three nonnegative integer
  budgets; siblings and descendants share atomic cumulative accounting.
  Cancellation never refunds admissions or started model/tool operations.
- Migration: use `Contract04.Config` for exact `0.4.0` documents. The legacy
  experimental portable loader accepts only `0.3.0`; its candidate-specific
  target constant remains `0.3.0`. Generic `SubagentManager` is unchanged.
- Add complete active-fixture suites, real Agent policy/budget cases, concurrent
  admission, live stdio/HTTP MCP lifecycle checks and isolated Hex consumption
  with a missing-runtime-file negative control. These generate `.beam`, not
  `.exe`; tested on Windows Elixir 1.20.4 / OTP 29 only.

## 0.24.0 - 2026-12-23

Source tag `elixir/v0.24.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.

## 0.23.0 - 2026-12-22

Source tag `elixir/v0.23.0`.

- Map MCP Streamable HTTP request timeouts to `MCP_TIMEOUT`; add loopback tests for redirect refusal, empty non-2xx responses and request timeout handling.
- Add loopback redirect-refusal tests for OpenAI-compatible, Anthropic, Gemini, Harmovela and OpenTelemetry default transports.
- Bound `httpc` connect timeouts alongside request timeouts for default model, Harmovela and OpenTelemetry transports.

## 0.22.0 - 2026-12-21

Source tag `elixir/v0.22.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.21.0 - 2026-12-21

Source tag `elixir/v0.21.0`.

- Add opt-in execution deadlines (`deadline_ms`/`deadline`) with
  `AGENT_DEADLINE_EXCEEDED` propagation and ownership helpers, plus bounded
  outcome records, an in-memory outcome ledger, and local secondary-error
  retention.
- Enforce the `praxo-re2-portable-v1` JSON Schema pattern profile with
  structural backtracking guards, rejecting unsupported syntax and pathological
  quantifier or nesting structures, and reject malformed schema shapes.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.

## 0.20.0 - 2026-12-20

Source tag `elixir/v0.20.0`.

## 0.19.0 - 2026-12-19

Source tag `elixir/v0.19.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.
- Add an optional PII-redacted event sink.

## 0.18.0 - 2026-12-18

Source tag `elixir/v0.18.0`.

- Resolve path links, bound MCP/plugin deadlines and httpc chunked responses, reject automatic redirects, and terminate plugin process groups.

## 0.17.0 - 2026-12-13

Source tag `elixir/v0.17.0`.

- Resolve experimental portable-config extensions only after model, tool, and
  policy binding, so a missing binding has no extension side effect.
- No stable API or active wire contract change.

## 0.16.3 - 2026-12-12

Source tag `elixir/v0.16.3`; Hex publication follows.

- Point the packaged consumer at the repository spec fixtures through
  `PRAXO_SPEC_ROOT` so portable-config tests can run against the archived
  package; no library change.

## 0.16.2 - 2026-12-12

Source tag `elixir/v0.16.2`; Hex publication follows.

- Include the `tool/` directory in the Hex package so the packaged consumer
  can load the portable-config loader; the loader pilot is unchanged.

## 0.16.1 - 2026-12-12

Source tag `elixir/v0.16.1`; Hex publication follows.

- Align the candidate version metadata with the 0.16 source line; the
  portable-config loader pilot is unchanged.

## 0.16.0 - 2026-12-12

Source tag `elixir/v0.16.0`; Hex publication follows.

- Add an internal experimental portable-configuration loader under
  `lib/praxo/experimental/` with strict duplicate-key/UTF-8 scanning, schema and
  semantics validation, declarative extensions, and tool scope.
- No stable public API or wire contract change.

## 0.15.0 - 2026-12-08

Source tag `elixir/v0.15.0`; Hex publication follows.

- Prepare the next minor source release after `0.14.0`.
- No public API or wire contract change; the contract remains
  `SPEC_VERSION` `0.3.0`.
- This is not a 1.0 or maturity promotion.


## 0.14.0 - 2026-12-06

Source tag `elixir/v0.14.0`; declares execution contract `SPEC_VERSION` 0.3.0.
The default published API snapshot now includes the released execution-contract
symbols.

### Added

- Released execution contract 0.3.0 governed path through
  `Praxo.Candidate.Options` and `Praxo.Candidate.Runner.run/3`: required Policy
  and declared scope unless independently opted out, explicit empty scope,
  assembly-time name snapshot, and per-entry revalidation.
- `Praxo.Candidate.Boundary` finite classifier and `Praxo.Candidate.Error`
  bounded projection with native causes retained locally.
- `Praxo.Candidate.Outcome` and `Praxo.Candidate.Error.outcome/2` keep execution
  state, reason and effect certainty distinct. `committed`, `no-effect` and
  `unknown` are explicit; no code proves zero effects or authorizes retry.
- `Praxo.Candidate.Metrics` and `Praxo.Candidate.Error.metric_labels/2` bound
  metric labels to `code`, `category` and `operation`.
- Declared model middleware (`Options.model_middleware`) composes the same
  ordered wrappers for streaming and non-streaming calls.
- `Options.on_tool_result` observes every started batch outcome, including
  outcomes after an earlier same-batch failure.
- EXEC-01 history rewrite records final authorized tool call names, ids and
  arguments and pairs results by effective id.
- Atomic completion ordering keeps one terminal event: pre-commit cancellation
  fails, a committed completion is not overwritten, and a failed `run.completed`
  delivery reports `SINK_DELIVERY_FAILED` without an opposite `run.failed`.
- Named native regressions in `language/elixir/tests/execution_contract_test.exs`.

### Changed

- `VERSION` and `mix.exs` are `0.14.0`; `api/0.14.0.txt` is the default released
  snapshot at `SPEC_VERSION` 0.3.0 and includes the candidate/execution symbols.
- The conformance binding is now `SPEC_VERSION` 0.3.0 (same eleven vector groups).

### Compatibility

- `Praxo.Agent.run_agent/3` remains the permissive shipped compatibility path.
  Adopting `Praxo.Candidate.Runner` is explicit and revalidated per run. No
  shared wire or Go API change.
- The Go reference tests remain reference evidence; the native Elixir tests
  establish the Elixir behavior.

## 0.13.0 - 2026-12-04

Source tag `elixir/v0.13.0`; Hex publication follows.

- Include the KELIVELA sandbox adapter in the published package. No shared wire
  change; `SPEC_VERSION` remains `0.2.0`.

## 0.12.0 - 2026-11-30

Source tag `elixir/v0.12.0`; Hex publication pending.

- Authorize `model.generate` before each step and spawn MCP processes without a
  shell.

## 0.11.1 - 2026-11-27

Source tag `elixir/v0.11.1`.

### Changed

- Reorder the README so install, quickstart, examples, tutorials, and reference
  applications appear before internals, and publish the scenario tutorials,
  reference-application status, and community links on the Hex page. No public
  API or wire change.

## 0.11.0 - 2026-11-26

Source tag `elixir/v0.11.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.10.0 - 2026-11-20

Source tag `elixir/v0.10.0`.

### Added

- Process plugin host and provider streaming updates.

## 0.9.2 - 2026-11-18

Source tag `elixir/v0.9.2`; Hex publication follows the release workflow.

### Added

- Representative-chain, advanced-delegation, and the expanded task-oriented
  example index, including MCP, OTel/Harmovela, and governance checks.
- Registry README links for the current example set.

### Compatibility

- No public API or wire change; `SPEC_VERSION` remains `0.2.0`.


## 0.9.1 - 2026-11-15

### Changed

- Expanded the registry README with a Get started section and a task-oriented example index.

## 0.9.0 - 2026-11-15

Source tag `elixir/v0.9.0`.

### Added

- Opt-in `require_policy` guard: `Praxo.Agent.run_agent/3` returns
  `AGENT_INVALID_OPTIONS` when a policy is required but no policy hook is
  configured.
- Opt-in `require_tool_scope` guard: `Praxo.Agent.run_agent/3` returns
  `AGENT_INVALID_OPTIONS` when tool scope is required but `allowed_tools` is
  empty.

## 0.8.0 - 2026-11-13

Source tag `elixir/v0.8.0`.

### Added

- OpenTelemetry event sink (`Praxo.OtelSink`) over a caller-supplied OTLP/HTTP
  transport.
- Local subagent delegation (`Praxo.SubagentManager`) with
  launch/check/wait/update/cancel.
- Retriever seam (`Praxo.Document`, `Praxo.FuncRetriever`).

## 0.7.0 - 2026-11-12

Source tag `elixir/v0.7.0`.

### Added

- MCP Streamable HTTP (2025-03-26) transport and client support.
- Native Anthropic Messages and Gemini generateContent model adapters.

## 0.5.1 - 2026-11-10

Source release tag `elixir/v0.5.1`. Hex publishes `praxo_core==0.5.1` and
HexDocs `0.5.1` through `.github/workflows/elixir-release.yml`.

### Fixed

- Release workflow compiles `lib/praxo/adapters/` before running tests.
- API snapshot `api/0.5.1.txt`.

## 0.5.0 - 2026-11-10

Source release tag `elixir/v0.5.0` failed before publication because the
release workflow did not compile adapter modules. Superseded by `0.5.1`.

### Added

- Harmovela HTTP event sink with an injectable transport.
- Native stdio MCP client, tool adapters, and registry helper.
- API snapshot `api/0.5.0.txt`.

### Changed

- Adapter implementations live under `lib/praxo/adapters/`; Core remains free
  of provider-specific runtime dependencies.
- MCP default client version is `0.5.0`.

## 0.4.1 - 2026-11-09

Source release tag `elixir/v0.4.1`. Hex publishes `praxo_core==0.4.1` and
HexDocs `0.4.1` through `.github/workflows/elixir-release.yml`.

### Added

- Optional `Praxo.OpenAICompatible` adapter. It is additive and not required by
  the Core.
- API snapshot `api/0.4.1.txt`.

## 0.4.0 - 2026-11-02

Source release tag `elixir/v0.4.0`. The Hex package `praxo_core==0.4.0` is
published from that tag via interactive 2FA OTP.

### Added

- Human-in-the-loop interrupt decisions through `AgentOptions.interrupt_on`,
  `on_interrupt_decision`, and `on_interrupt`.
- `Praxo.Interrupt` and `Praxo.InterruptDecision` with approve/edit/reject/
  respond actions. Interrupted calls emit `tool.interrupt` and edited arguments
  are reauthorized.
- API snapshot `api/0.4.0.txt`.

## 0.3.0 - 2026-11-01

Source version `0.3.0`; tag creation is a release step.

### Added

- Cancellation option with model/tool cancellation cleanup.
- Stream parts and `on_stream` callbacks; stream errors fail closed.
- Native `Praxo.SSE.parse/1` parser rejecting truncated and half-packet streams.
- Bounded parallel tool execution through `max_parallel_tools`.
- API snapshot `api/0.3.0.txt`.

### Compatibility

- New `AgentOptions` fields are additive.
- The Hex package remains `praxo_core@0.1.1` until publication.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.2.0 - 2026-11-01

Source release tag `elixir/v0.2.0`. The Hex package remains `praxo_core@0.1.1`
until publication.

### Added

- Policy hooks and middleware hooks for before-run, after-run, and before-tool.
- Final tool-name allowlist checks and reauthorization of middleware changes.
- Lifecycle cleanup for startup failures, after-run continuation, and fail-closed
  cleanup errors.
- API snapshot `api/0.2.0.txt`.

### Compatibility

- New `AgentOptions` fields are additive.
- Cancellation, streaming, SSE, parallel tools, and run-state isolation remain
  unsupported.
- The Core contract remains `SPEC_VERSION` `0.2.0`.
