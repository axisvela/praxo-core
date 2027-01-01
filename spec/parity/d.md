# D Parity

- Tier: core
- SPEC_VERSION: 0.5.0

Source tag `d/v0.23.0` (version `0.23.0`, source tag not created yet; staged in source metadata) binds execution contract 0.4.0 for governance,
portable configuration/MCP and governed delegation; DUB publication is recorded
separately. `d/v0.11.0` shipped the core loop and released
execution-contract 0.3.0 surface; legacy 0.3.0 loaders remain bound to 0.3.0 and
reject 0.4.0 documents. The Core passes all eleven vector groups, its native
tests, and its public API snapshot (`api/0.23.0.txt`). `partial` marks a surface
that covers the vector behavior and common path but not every optional Go hook
or provider adapter. `n/a` marks a requirement the D Core does not claim.

| Go symbol | D symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `praxo.models.Message` | parity | P1 |
| `model.Request` | `praxo.models.Request` | parity | P1 |
| `model.Response` | `praxo.models.Response` | parity | P1 |
| `model.Usage` | `praxo.models.Usage` | parity | P1 |
| `tool.Tool` | `praxo.agent.Tool` | parity | P1 |
| `tool.SpecProvider` | `praxo.agent.SpecProvider` | parity | P1 |
| `tool.Registry` | `praxo.agent.Registry` | parity | P1 |
| `event.Event` | `praxo.models.Event` | parity | P1 |
| `event.Sink` | `praxo.runtime.EventSink` | partial | P1 |
| `policy.Decision` | `praxo.models.Decision` | parity | P1 |
| `policy.PathChecker` | `praxo.runtime.PathChecker` | parity | P1 |
| `memory.Store` | `praxo.runtime.MemoryStore` | parity | P1 |
| `memory.Record` | `praxo.models.MemoryRecord` | parity | P1 |
| `checkpoint.Allowlist` | `praxo.runtime.CheckpointAllowlist` | parity | P1 |
| `agent/context.ContextBudget` | `praxo.runtime.ContextBudget` | parity | P1 |
| `agent/context.EstimateTokens` | `praxo.runtime.estimateTokens` | parity | P1 |
| `agent.Agent` | `praxo.agent.Agent` | parity | P1 |
| `agent.Options` | `praxo.agent.AgentOptions` | parity | P1 |
| `agent.New` | `praxo.agent.runAgent` | parity | P1 |
| `agent/stream.StreamPart` | `praxo.models.streamKinds` | partial | P1 |
| `toolcall.ParseToolCall` | `praxo.toolcall.parseToolCall` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `praxo.toolcall.stripMarkup` | parity | P1 |
| `toolcall.ParseInputJSON` | `praxo.toolcall.parseInputJson` | parity | P1 |
| `tool/jsonschema.Schema` | `praxo.jsonschema.validate` | partial | P1 |
| `plugin.ParseManifest` | `praxo.plugin.parseManifest` | parity | P1 |
| `pkg/plugin/host/process.Host` | `ProcessHost` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `praxo.middleware.CallLimit` | parity | P1 |
| `agent/middleware.FallbackModel` | `praxo.middleware.fallbackModel` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `praxo.middleware.PiiRedactor` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `praxo.runtime.PiiRedactedSink` | parity | P1 |
| `agent/middleware.StructuredOutput` | `praxo.middleware.StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `praxo.middleware.ToolSelection` | parity | P1 |
| `agent/hitl.Interrupt` | `praxo.hitl.Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `praxo.hitl.INTERRUPT_APPROVE` and peers | parity | P2 |
| `agent/hitl.InterruptDecision` | `praxo.hitl.InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `praxo.hitl.InterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `praxo.agent.AgentOptions.onInterrupt` / `onInterruptDecision` | parity | P2 |

## Execution Contract (Released 0.3.0)

`d/v0.11.0` promotes the former opt-in candidate to the released execution
surface. The legacy `praxo.agent.Agent` path remains the permissive compatibility
path; governed execution uses `praxo.candidate.Options` and
`praxo.candidate.Runner`. `CandidateError` retains a native local cause and
exposes only the `{code, category, operation}` projection. `run.failed` events
use that projection. Unsupported streaming is distinct from stream delivery
failure.

| Go symbol | D symbol | Status | Phase |
| --- | --- | --- | --- |
| `agent.Options.Scope` | `praxo.candidate.Options.toolScope`, `toolScopeProvided` | parity | P2 |
| `agent.Options.AllowNoPolicy` | `praxo.candidate.Options.allowNoPolicy` | parity | P2 |
| `agent.Options.RequirePolicy` | `praxo.candidate.Options.requirePolicy` | parity | P2 |
| `agent.Options.RequireToolScope` | `praxo.candidate.Options.requireToolScope` | parity | P2 |
| `agent.ToolScopeAllRegistered` | `praxo.candidate.Options.allRegisteredTools` | parity | P2 |
| `agent.Agent.Run` | `praxo.candidate.Runner.run`, `CandidateError`, `classify`, `boundaryCall`, `projection` | parity | P2 |
| `agent.Options.OnDelta` | `praxo.candidate.Options.onDelta` | parity | P2 |
| `agent.Options.ModelMiddleware` | `praxo.candidate.Options.modelMiddleware` | parity | P2 |
Released execution hooks (not additional Go symbols):

- Tool-result observation: `praxo.candidate.Options.onToolResult` (EXEC-03).
- Cleanup/run-error hooks: `praxo.candidate.Options.onCleanup`, `praxo.candidate.Options.onRunError` (EXEC-05).
- Cancellation: `praxo.candidate.Options.cancellation`, `praxo.candidate.Cancellation` (EXEC-04).
- Metrics: `praxo.candidate.Options.metrics`, `praxo.candidate.Metrics` (OBS-01).
Summary columns: `agent.Result`, `praxo.candidate.ExecutionOutcome`, `Runner.lastOutcome`, parity, P2.

Requirement acceptance:

- `GOV-01` Missing Policy rejects unless independently and explicitly opted out. `parity` (P2).
- `GOV-02` Omitted scope rejects; explicit empty scope allows zero tools. `parity` (P2).
- `GOV-03` All-registered scope snapshots names at assembly. `parity` (P2).
- `GOV-04` Direct run entry enforces required controls and freezes effective configuration. `parity` (P2).
- `GOV-05` Policy/tool-scope opt-outs do not disable each other or other checks. `parity` (P2).
- `EXEC-01` Final authorized tool call ids, names, and arguments match conversation history and result ids. `parity` (P2).
- `EXEC-02` Streaming uses the same declared model middleware ordering as non-stream execution. `parity` (P2).
- `EXEC-03` Every started batch outcome is observed despite an earlier failure. `parity` (P2).
- `EXEC-04` Cancellation and terminal commit have a defined single-terminal ordering. `parity` (P2).
- `EXEC-05` The first primary error survives secondary cleanup and reporting failures. `parity` (P2).
- `EXEC-06` Completion delivery failure does not imply rollback or an opposite terminal event. `parity` (P2).
- `ERR-01` Covered boundaries expose a stable code without parsing messages. `parity` (P2).
- `ERR-02` Native causes stay local and are excluded from default projection. `parity` (P2).
- `ERR-03` Execution state, reason, and effect certainty remain distinct; no code implies zero effects or retry safety. `parity` (P2).
- `OBS-01` Metrics use bounded `{code, category, operation}` labels, not messages or correlation ids. `parity` (P2).
- `SPEC-01` Claimed optional capabilities satisfy their complete declared behavior. `parity` (P2) — portable configuration/MCP and governed delegation are claimed as public native 0.4.0 entry points.

## Staged 0.4.0 Components

Public native entry points: `praxo.contract04.config_types` (`Contract04Bindings`, `Contract04AssemblyHandle`, `Contract04McpPlan`, `Contract04ExtensionInstaller`, `Contract04Policy`), `praxo.contract04.config_schema` (`Contract04Diagnostic`, `schemaDiagnostics`), `praxo.contract04.config_validate` (`parseContract04`, `validateContract04`), `praxo.contract04.json_strict` (`parseStrictAnyBytes`, `copyContractJson`), `praxo.contract04.config_assembly` (`Contract04Assembler`), `praxo.contract04.config_lifecycle` (`Contract04ResourceLifetime`), `praxo.contract04.delegation` / `delegation_types` / `delegation_agent` (`Contract04Delegation`, `Contract04Parent`, `Contract04Reservation`, `Contract04Task`, `runDelegatedAgent`), and governance through `praxo.candidate` (`Options`/`Runner` approval snapshot integrity, final reauthorization, `AGENT_POLICY_DENIED`/`AGENT_APPROVAL_DENIED`).

- **`GOV4-01`..`GOV4-03`**: D status: parity; Evidence: 11 common `governance.json` vectors on real `praxo.candidate.Runner` paths; Go-only `on-tool-call` seam explicitly skipped with declared reason (`language/d/source/spec04/governance.d`)
- **`CONFIG4-01`..`CONFIG4-04`, `MCP4-01`..`MCP4-03`**: D status: parity; Evidence: 40 `config-manifest.json` cases + real Agent allow/deny, 8 `configuration.json` scenarios, strict JSON/nested non-finite rejection, preflight-before-open, owned/borrowed cleanup, revision pinning, frozen tool identities, lifecycle/strictness=8 (`language/d/source/spec04/configuration.d`, `lifecycle.d`); legacy 0.3.0 loader rejects 0.4.0 before model resolution
- **`DELEG4-01`..`DELEG4-06`**: D status: parity; Evidence: 17 `delegation.json` traces (46 steps) + root/reservation edges=17 and 11 real-Agent tests with shared budgets, inherited policies, frozen scope, immutable depth, queued/in-flight cancellation and concurrent admission admitted=4 denied=20 (`language/d/source/spec04/delegation.d`, `delegation_agent.d`)

Packaged-artifact acceptance (`language/d/tests/run_spec04_artifact_consumer.py`) stages the canonical split package, executes all 0.4.0 suites from the isolated package and performs omission negative control on the staged delegation module. Local no-exe harness: `language/d/tests/run_spec04_local_noexe.py` (DLL + ctypes, zero executable creation). Source tag `d/v0.23.0` is not created yet (staged in source metadata).

See `language/d/CHANGELOG.md` and `language/d/source/tests.d` for the named
EXEC-01 through EXEC-06, ERR-03, and OBS-01 regression evidence. Adapter/deadline
mappings beyond the in-process runner, exporter privacy, and live-provider
effect evidence remain outside this release.
