# D Core Release Notes

## Unreleased

- Add native SPEC `0.5.0` ExecutionCorrelation profile modules (`praxo.correlation` and helpers): snapshot/ref/link validation, run/action/attempt lifecycle, retry authorization, context resolution/projection, W3C trace observation propagation, bounded canonical worker/MCP envelopes and adoption, and NOMIVELA/EIDOVELA/SYMBIVELA/RHEOVELA/AEGIVELA/HARMOVELA/ONTOVELA/KELIVELA product mappings. Add D tests consuming the 56 correlation/propagation/mapping vectors and 24 COR model scenarios, and regenerate the API snapshot.
- Add Core lifecycle observation hooks (`praxo.lifecycle`, `AgentOptions.lifecycle`) for run, policy, model/tool action and attempt spans with bounded outcomes and error classification, and the transport-seam `lifecycle-v1` OpenTelemetry adapter (`praxo.otel_lifecycle`, `praxo.otel_propagation`) emitting OTLP/HTTP JSON spans, lifecycle metrics, W3C trace propagation, optional correlation IDs/links/parent context, and non-blocking bounded export errors. Existing event-sink and failure-metric behavior remains unchanged; regenerate the API snapshot.

## 0.23.0 - 2026-12-30

Source tag `d/v0.23.0`.

- Remove legacy ungoverned `SubagentManager` and `runSubagent` from `praxo.delegation`; migrate tests, examples and documentation to governed `Contract04Delegation`. Shared `SubagentRequest`, `SubagentResult`, `SubagentTask` and `SubagentRunner` DTOs remain.

## 0.22.0 - 2026-12-28

Source tag `d/v0.22.0`.

- Add read-only execution correlation, including candidate runner visibility,
  and classify legacy policy backend failures before tool effects.
- Correct governed subtree cancellation traversal and queue capacity release;
  cancellation is not runner-exit or remote-effect confirmation.
- Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

## 0.21.0 - 2026-12-25

Source tag `d/v0.21.0` (pushed); DUB publishes `praxo-core==0.21.0`.

- Bind `SPEC_VERSION` `0.4.0` with public native entry points for approval integrity/governance, portable configuration/MCP and governed delegation.
- Add `praxo.contract04` modules: `meta`, `json_strict`, `config_schema`, `config_validate`, `config_types`, `config_lifecycle`, `config_assembly`, `delegation_types`, `delegation`, `delegation_agent`.
- Harden `praxo.candidate.Runner` approval snapshot integrity and final reauthorization (`AGENT_APPROVAL_DENIED` on callback mutation; original approved snapshot executes once or explicit HITL edit reauthorizes).
- Keep legacy 0.3.0 loaders (`praxo.experimental.portable_shared_config`, `praxo.candidate` target `0.3.0`) bound to 0.3.0 and rejecting 0.4.0 documents.
- Verification: governance common=11, config manifest=40, scenarios=8, delegation traces=17 (46 steps), lifecycle/strictness=8, real Agent delegation=11 incl. concurrent admission (4 admitted / 20 denied), isolated packaged artifact consumer with omission negative control, native tests on GitHub CI and local no-executable DLL evidence.

## 0.20.0 - 2026-12-23

Source tag `d/v0.20.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.
- Reject HITL approval handlers that mutate the proposed tool call or its arguments after approval; the call fails with `AGENT_APPROVAL_DENIED` and zero tool effects.

## 0.19.0 - 2026-12-22

Source tag `d/v0.19.0`.

- Reject empty non-2xx MCP Streamable HTTP responses before returning success.
- Bound default `curl` transports with connect and total timeouts; map MCP HTTP curl timeouts to `MCP_TIMEOUT`.
- Ignore user curl startup configuration in default `curl` transports.

## 0.18.0 - 2026-12-21

Source tag `d/v0.18.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.17.0 - 2026-12-21

Source tag `d/v0.17.0`.

- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.
- Add execution deadlines, bounded outcome ledgers, and secondary-error retention to the candidate runtime.

## 0.16.0 - 2026-12-20

Source tag `d/v0.16.0`.

## 0.15.0 - 2026-12-19

Source tag `d/v0.15.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.

## 0.14.0 - 2026-12-18

Source tag `d/v0.14.0`.

- Resolve path links, validate grants, bound curl responses and MCP/plugin timeouts.
- Add optional PII redacted event sink and aligned defaults.

## 0.13.0 - 2026-12-13

Source tag `d/v0.13.0`.

- Preflight experimental portable-config extensions before installing them, and
  add optional failure cleanup for already activated values. Cleanup errors do
  not replace the primary diagnostic; final teardown remains host-owned.
- No stable API or active wire contract change.

## 0.12.0 - 2026-12-12

Source tag `d/v0.12.0`. Released against `SPEC_VERSION` `0.3.0`.

- Add an internal experimental portable-configuration loader under
  `source/praxo/experimental/` with strict duplicate-key/UTF-8 scanning, schema
  and semantics validation, declarative extensions, and tool scope.
- No stable public API or wire contract change.

## 0.11.0 - 2026-12-06

Source tag `d/v0.11.0`. Released against `SPEC_VERSION` `0.3.0`.

This release promotes the former opt-in execution candidate to the released D
surface. `VERSION` is `0.11.0`, `contract.d` declares `praxoSpecVersion = "0.3.0"`,
conformance runs the active 0.3.0 vectors, and `api/0.11.0.txt` is the released
API snapshot.

### Added

- `praxo.candidate.Options`, `Runner`, `CandidateError`, `ExecutionOutcome`,
  `Cancellation`, `Metrics`, `ToolCallState`, and `BeforeToolHandler` are now
  part of the released API.
- `Options.modelMiddleware` applies the same declared model middleware ordering
  to stream and non-stream model calls.
- `Options.onToolResult` observes every started batch outcome, including outcomes
  after an earlier tool failure, and `Options.cancellation` defines pre-commit
  cancellation ordering.
- `Options.onCleanup`, `Options.onRunError`, and `Options.metrics` keep primary
  failures separate from secondary cleanup/reporting failures and record only
  bounded `{code, category, operation}` metric labels.
- `ExecutionOutcome` and `CandidateError.effectCertainty` expose
  `committed`/`no-effect`/`unknown` as explicit evidence, never inferred from an
  error code.
- Final authorized tool call ids, names, and arguments are rewritten into the
  conversation history and tool result ids after HITL, middleware replacement,
  and skip decisions.

### Governance And Errors

- Missing model, missing Policy, and omitted scope fail at every direct
  `Runner.run` entry, before middleware, Policy callbacks, event sinks, model
  calls, or tools. Construction alone is not validation.
- `toolScopeProvided = false` means omitted. `toolScopeProvided = true` with an
  empty `toolScope` explicitly authorizes and advertises zero tools. A requested
  tool outside the effective scope fails with `AGENT_TOOL_NOT_ALLOWED`.
- `allowNoPolicy` and `allowAllTools` are independent explicit opt-outs. Neither
  disables a configured Policy, approval, selector, cancellation, or resource
  limit, and `requirePolicy` / `requireToolScope` still enforce their controls.
- `allRegisteredTools()` snapshots registry names at assembly; later registration
  adds no permission. The all-tools opt-out snapshots names at run entry.
  Explicit scope with the all-tools opt-out is rejected, and scope names must be
  nonempty strings.
- Every run revalidates and copies effective configuration at entry. Callback
  mutation of the source options during a run cannot widen scope or swap bound
  references. Service objects remain caller-owned and are not deep-cloned.
- Trusted framework classifications preserve their original code and owning
  operation. Unsupported streaming is `MODEL_OPERATION_UNSUPPORTED`, distinct from
  `STREAM_DELIVERY_FAILED`. `run.failed` events use the allowlisted
  `{code, category, operation}` projection, not raw messages or causes.

### Verification

Run from `language/d`:

```powershell
dmd -i -Isource -O -release source/tests.d -of=build/tests; ./build/tests
dmd -i -Isource -O -release source/conformance.d -of=build/conformance; ./build/conformance
python api-snapshot.py --check
```

The native suite includes named EXEC-01 through EXEC-06, ERR-03, and OBS-01
tests. Conformance now targets the active 0.3.0 vectors.

### Remaining Gaps

`praxo.agent.Agent`, `praxo.agent.AgentOptions`, and `praxo.agent.runAgent`
remain the legacy permissive compatibility path, including an empty
`allowedTools` list meaning all tools. Adapter/deadline mappings beyond the
in-process runner, exporter privacy, and live-provider effect evidence remain
outside this release.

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
