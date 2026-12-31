# Haskell Parity

- Tier: core
- SPEC_VERSION: 0.5.0

Source tag `haskell/v0.24.0` (version `0.24.0`, source tag not created yet (staged in source metadata)) binds execution contract `0.4.0` for governance,
portable configuration/MCP and governed delegation; Hackage publication is recorded
separately. `haskell/v0.14.0` shipped the earlier `0.3.0` surface;
legacy 0.3.0 portable-config loaders remain bound to 0.3.0 and reject 0.4.0
documents. The Core passes the eleven vector groups, native regression tests,
native execution-contract tests for EXEC-01 through EXEC-06, ERR-03 and OBS-01,
the 0.4.0 contract04 suites, and the `api/0.23.0.txt` source API snapshot.
`partial` marks a surface that covers the vector behavior and common path but not
every optional Go hook or provider adapter.

## Core API

| Go symbol | Haskell symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `Praxo.Agent.Message` | parity | P1 |
| `model.Request` | `Praxo.Agent.AgentOptions` | partial | P1 |
| `model.Response` | `Praxo.Agent.Response` | parity | P1 |
| `model.Usage` | `Praxo.Agent.Response` | partial | P1 |
| `tool.Tool` | `Praxo.Agent.Tool` | partial | P1 |
| `tool.SpecProvider` | `Praxo.Agent.SpecProvider` | parity | P1 |
| `tool.Registry` | `Praxo.Agent.AgentOptions` | partial | P1 |
| `event.Event` | `Praxo.Runtime.Event` | parity | P1 |
| `event.Sink` | `Praxo.Runtime.Sink` | parity | P1 |
| `policy.Decision` | `Praxo.Runtime.Decision` | parity | P1 |
| `policy.PathChecker` | `Praxo.Runtime.PathChecker` | parity | P1 |
| `memory.Store` | `Praxo.Runtime.MemoryStore` | parity | P1 |
| `memory.Record` | `Praxo.Runtime.MemoryRecord` | parity | P1 |
| `checkpoint.Allowlist` | `Praxo.Runtime.checkpointMarshal` | parity | P1 |
| `agent/context.ContextBudget` | `Praxo.Runtime.ContextBudget` | parity | P1 |
| `agent/context.EstimateTokens` | `Praxo.Runtime.estimateTokens` | parity | P1 |
| `agent.Agent` | `Praxo.Agent.runAgent` | parity | P1 |
| `agent.Options` | `Praxo.Agent.AgentOptions` | parity | P1 |
| `agent.New` | `Praxo.Agent.AgentOptions` | parity | P1 |
| `agent/stream.StreamPart` | `Praxo.Runtime.streamKinds` | partial | P1 |
| `toolcall.ToolCall` | `Praxo.ToolCall.ToolCall` | parity | P1 |
| `toolcall.ParseToolCall` | `Praxo.ToolCall.parseToolCall` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `Praxo.ToolCall.stripToolCallMarkup` | parity | P1 |
| `toolcall.ParseInputJSON` | `Praxo.ToolCall.parseInputJson` | parity | P1 |
| `tool/jsonschema.Schema` | `Praxo.JsonSchema.validateSchema` | partial | P1 |
| `tool/jsonschema.ValidationError` | `Praxo.JsonSchema.ValidationError` | parity | P1 |
| `plugin.ParseManifest` | `Praxo.Plugin.parseManifest` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `Praxo.Middleware.callLimit` | parity | P1 |
| `agent/middleware.FallbackModel` | `Praxo.Middleware.fallbackEither` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `Praxo.Middleware.piiRedact` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `Praxo.Runtime.piiRedactedSink` | parity | P1 |
| `agent/middleware.StructuredOutput` | `Praxo.Middleware.structuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `Praxo.Middleware.toolSelection` | parity | P1 |
| `agent/hitl.Interrupt` | `Praxo.Agent.Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `Praxo.Agent.interruptApprove` | parity | P2 |
| `agent/hitl.InterruptDecision` | `Praxo.Agent.InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `Praxo.Agent.InterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `Praxo.Agent.AgentOptions` | parity | P2 |

## Execution 0.3.0 Acceptance

Released in `haskell/v0.14.0` for `SPEC_VERSION` 0.3.0. Requirement rows are
bullet lists so the parity linter above continues to validate only the
Go-symbol table.

- GOV-01 — parity (P2): missing Policy rejects unless independently and
  explicitly opted out; no model or tool access occurs.
- GOV-02 — parity (P2): omitted scope rejects; explicit empty scope allows zero
  tools and still rejects a requested tool.
- GOV-03 — parity (P2): all-registered scope snapshots registered names at
  assembly; later registration does not widen authority.
- GOV-04 — parity (P2): direct run entry revalidates required controls and copies
  effective configuration.
- GOV-05 — parity (P2): Policy and tool-scope opt-outs are independent and do not
  disable each other or other checks.
- EXEC-01 — parity (P3): final authorized tool calls replace the proposed calls
  in conversation history, and result IDs follow the effective calls after HITL
  edits and middleware replacements.
- EXEC-02 — parity (P3): stream and non-stream model calls share the declared
  model middleware ordering.
- EXEC-03 — parity (P3): a started batch reports every outcome through the
  declared result sink even when an earlier call fails, while the first error
  remains primary.
- EXEC-04 — parity (P3): accepted pre-commit cancellation is honored and produces
  a single terminal event.
- EXEC-05 — parity (P3): the first primary error survives secondary cleanup and
  failure-reporting failures.
- EXEC-06 — parity (P3): completion delivery failure does not emit an opposite
  `run.failed`; partial sink acceptance does not create contradictory claims.
- ERR-01 — parity (P2): covered boundaries expose stable catalog codes without
  parsing messages.
- ERR-02 — parity (P2): native causes stay local; default projection exports only
  code, category and operation.
- ERR-03 — parity (P3): execution reason and effect certainty stay distinct;
  cancellation, deadline and generic timeout leave effect certainty `unknown`,
  and committed/no-effect require explicit evidence.
- OBS-01 — parity (P3): metric labels are bounded to code, category and
  operation; messages and run/session correlation IDs are rejected.
- SPEC-01 — partial (P4): core boundaries satisfy their declared behavior, but
  optional provider and adapter surfaces are not all claimed as parity.

The isolated packaged Cabal consumer remains BLOCKED in the local toolchain
because `cabal-install` is not available. The consumer harness is present under
`language/haskell/consumer/` and reports BLOCKED instead of a false pass.

## Staged 0.4.0 Components

Public native entry points: `Praxo.Contract04.Config` (`validateConfig04Text`, `validateConfig04Bytes`, `loadConfig04Bytes`, `promoteContractVersionBytes`), `Praxo.Contract04.Json`, `Praxo.Contract04.Schema`, `Praxo.Contract04.Types`, `Praxo.Contract04.Lifecycle`, `Praxo.Contract04.Governance` (`runGovernedAgent`), `Praxo.Contract04.Delegation`, `Praxo.Contract04.DelegationAgent` (`launchDelegationAgent`, `delegationTaskWait`, `delegationPause`, `delegationResume`, `runDelegatedAgent`) and `Praxo.Contract04.Hash`.

- **`GOV4-01`..`GOV4-03`**: Haskell status: `Praxo.Contract04.Governance.runGovernedAgent`; Evidence: 11 common `governance.json` vectors on real `Praxo.Agent.runAgent` paths; Go-only `on-tool-call` seam skipped with declared reason; trust negative covered (`language/haskell/tests/Spec04Governance.hs`)
- **`CONFIG4-01`..`CONFIG4-04`, `MCP4-01`..`MCP4-03`**: Haskell status: `Praxo.Contract04.Config.validateConfig04Text`; Evidence: 40 `config-manifest.json` cases + real Agent allow/deny, 8 `configuration.json` scenarios, strict JSON/nested non-finite rejection, preflight-before-open, owned/borrowed cleanup, revision pinning, frozen tool identities, lifecycle/strictness=8; legacy 0.3.0 loader rejects 0.4.0 before model resolution (`Spec04Configuration.hs`, `Spec04Lifecycle.hs`)
- **`DELEG4-01`..`DELEG4-06`**: Haskell status: `Praxo.Contract04.Delegation.newDelegationManager`; Evidence: 17 `delegation.json` traces (46 steps) + root/reservation edges and 11 real-Agent tests with shared budgets, inherited policies, frozen scope, immutable depth, cancellation and concurrent admission admitted=4 denied=20 (`Spec04Delegation.hs`, `Spec04DelegationAgent.hs`)

Local no-exe workflow uses `runghc -fghci` against `src` and `tests` with zero executable creation; the packaged-artifact consumer stages the canonical Cabal source package and runs the same suites through the interpreter with omission negative control on the staged delegation module. Source tag `haskell/v0.24.0` is not created yet (staged in source metadata).

## Tool registry and candidate invocation boundary

`AgentOptions` exposes one `invoke` function and an immutable `registeredTools`
name snapshot; there is no framework `tool.Registry` with mutable
registration, lookup, get, or listing operations. `candidateAllowAllRegisteredTools`
and explicit scope operate on that name snapshot, while portable-config
`Praxo.PortableConfig.Assembly` resolves its separate `ToolBinding` map at
assembly time. Invocation, service state, and synchronization remain
caller-owned (`IORef` or other effects are outside the framework boundary).
Adding a registry API would require a named consumer, ownership/lifecycle
semantics, and an explicit compatibility decision; the current candidate design
does not silently bind names to mutable tool objects or widen advertised specs.

## Lifecycle Observation 0.5.0

| Go symbol | Language symbol | Status | Phase |
| --- | --- | --- | --- |
| `agent.LifecycleKind` | `LifecycleSpan` / lifecycle names | partial | P2 |
| `agent.LifecyclePhase` | `LifecycleSpan` start/end observation | partial | P2 |
| `agent.LifecycleOutcome` | `lifecycleResult` | partial | P2 |
| `agent.LifecycleError` | `lifecycleCode` bounded classification | partial | P2 |
| `agent.LifecycleEvent` | `LifecycleSpan` | partial | P2 |
| `agent.LifecycleObserver` | `LifecycleObserver`, `withLifecycleObserver` | partial | P2 |
| `agent.Options.Lifecycle` | `Praxo.Lifecycle`, `Praxo.Otel.Lifecycle` | partial | P2 |
| `correlation.ParseTraceParent` | `PraxoCorrelation.Propagation` / `Praxo.Otel.Lifecycle` validation | partial | P2 |
| `correlation.FormatTraceParent` | `Praxo.Otel.Lifecycle` propagation helpers | partial | P2 |
| `correlation.ParseTraceState` | `Praxo.Otel.Lifecycle` strict tracestate checks | partial | P2 |

`tests/Spec05Observation.hs` runs through the GHC test executable and covers native topology, retries, denial, timeout, cancellation, privacy, links and bounded flush. Full Haskell tests and conformance passed locally after using a monotonic clock; no live collector is claimed.
