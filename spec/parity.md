# Contract Parity Inventory

Newer Core implementations keep their inventories under `spec/parity/` (`rust.md`, `c.md`,
`csharp.md`, `php.md`, `swift.md`, and the bridge files). This page remains the
inventory for the original core languages.

Every exported Go contract package and core symbol must have a row here. The Core
columns record declared feature coverage relative to Go; they do not assert full
Go feature parity. The parity linter consumes this file and the
`api/<version>.txt` snapshots.

## Maturity Dimensions

Keep these dimensions separate:

- **Contract conformance:** the Core's declared vector groups, API snapshot, and
  build/tests pass.
- **Feature coverage:** the rows below relative to Go. `partial` and `planned`
  rows are expected outside a Core's declared scope and may remain inside a
  declared subset.
- **Operational evidence:** real runtime, provider, platform, failure, and
  production observations. A source tag or a `complete` matrix label does not
  supply this evidence.

`complete` in [the language matrix](languages.md) means declared-scope
conformance, not that every parity row is `parity`.

## Status Legend

| Status | Meaning | Released Core gate |
| --- | --- | --- |
| `planned` | Mapped in the design, outside the currently implemented subset | allowed when outside the declared scope |
| `partial` | Implemented for a subset of the row's Go symbols or behaviors | allowed with a documented scope gap; not a vector-conformance failure by itself |
| `parity` | Declared symbols implemented and covered by vectors | required for the row's declared scope |
| `n/a` | Not applicable; the language provides its own harness | allowed |

A released Core must pass its declared vector groups, API snapshot, and language
tests. Its inventory must record known `planned` or `partial` rows honestly.
Those rows describe relative feature coverage and do not by themselves fail a
release; the matrix notes and the declared scope decide what the release claims.

## Package Inventory

| Go package | Contract area | Python | TypeScript | Java | Phase |
| --- | --- | --- | --- | --- | --- |
| `pkg/model` | model, provider, messages, usage | partial | partial | partial | P1 |
| `pkg/tool` | tool, registry, gateway, middleware, retry | partial | partial | partial | P1 |
| `tool.SpecProvider` | tool spec and parameter schema | parity | parity | parity | P1 |
| `pkg/tool/jsonschema` | JSON Schema subset | partial | partial | partial | P1 |
| `pkg/toolcall` | tool-call parsing | parity | parity | parity | P1 |
| `pkg/agent` | agent loop and options | partial | partial | partial | P1 |
| `pkg/agent/types` | run state, hooks, session | partial | partial | partial | P1 |
| `pkg/agent/stream` | typed stream projections | parity | parity | parity | P1 |
| `pkg/agent/context` | budget, compact, offload, AGENTS.md | parity | parity | partial | P1 |
| `pkg/agent/middleware` | call limits, fallback, PII, structured output, tool selection, todos | partial | partial | partial | P1 |
| `pkg/agent/hitl` | interrupt decisions | parity | parity | parity | P2 |
| `pkg/agent/evaluation` | rubric evaluation | planned | planned | planned | P2 |
| `pkg/agent/delegation` | shared delegation DTOs | partial | partial | partial | P2 |
| `pkg/agent/governeddelegation` | unified public governed delegation engine | partial | partial | partial | P2 |
| `pkg/correlation` | proposed 0.5.0 execution correlation profile | planned | planned | planned | P2 |
| `pkg/event` | event envelope and sinks | partial | partial | partial | P1 |
| `pkg/memory` | memory store and context assembler | partial | partial | partial | P1 |
| `pkg/checkpoint` | checkpoint store and allowlist | partial | partial | partial | P1 |
| `pkg/policy` | authorization and path containment | parity | parity | parity | P1 |
| `pkg/prompt` | prompt templates | planned | planned | planned | P2 |
| `pkg/flow` | runnable, chain, parallel | planned | planned | planned | P2 |
| `pkg/retriever` | document retrieval contract | parity | parity | parity | P2 |
| `pkg/httpclient` | retry-capable HTTP transport | planned | planned | planned | P2 |
| `pkg/sandbox` | sandbox and interpreter seam | planned | planned | planned | P2 |
| `pkg/vfs` | virtual filesystem backend | planned | planned | planned | P2 |
| `pkg/vfs/localfs` | confined local backend | planned | planned | planned | P2 |
| `pkg/vfs/vfstools` | `fs.*` tools | planned | planned | planned | P2 |
| `pkg/formatter` | formatter registry | planned | planned | planned | P3 |
| `pkg/scheduler` | schedule contract and engine | planned | planned | planned | P3 |
| `pkg/plugin` | Manifest v1, lifecycle, registry | partial | partial | partial | P3 |
| `pkg/plugin/bridge` | host to provider adapters | planned | planned | planned | P3 |
| `pkg/plugin/host/process` | process host and envelopes | partial | partial | partial | P3 |
| `pkg/plugin/host/wasm` | WASM host and guest ABI | planned | planned | planned | P4 |
| `pkg/plugin/tck` | host conformance kit | n/a | n/a | n/a | P3 |
| `pkg/conformance` | reusable Go contract checks | n/a | n/a | n/a | n/a |

`pkg/conformance` and `pkg/plugin/tck` are Go harnesses. Each Core implementation ships its own
runner over `spec/vectors`; a Go-only harness is not a parity gap.

The Go reference also contains optional host/integration surfaces such as
`pkg/vfs`, `pkg/sandbox`, `pkg/plugin/host/wasm`, `pkg/plugin/bridge`,
`pkg/agent/evaluation`, `pkg/prompt`, `pkg/flow`, `pkg/formatter`, and
`pkg/scheduler`. A `planned` row for one of these means only that the optional
Go surface is outside that implementation's current scope; it is not a
requirement for Core conformance and need not be implemented when the runtime
cannot support it or no consumer needs it. See
[the per-language parity guide](parity/README.md#optional-go-reference-surfaces).

## Seed Symbol Inventory

This is the starting set for the symbol-level linter. Expand it as each Core implementation
lands. Names in the Core columns are required targets, not current symbols.

| Go symbol | Kind | Python | TypeScript | Java | Phase |
| --- | --- | --- | --- | --- | --- |
| `model.Model` | interface | `praxo.model.Model` | `Model` | `Model` | P1 |
| `model.Provider` | interface | `praxo.model.Provider` | `Provider` | `Provider` | P1 |
| `model.ChatModel` | type | `praxo.model.ChatModel` | `ChatModel` | `ChatModel` | P1 |
| `model.Message` | struct | `praxo.model.Message` | `Message` | `Message` | P1 |
| `model.ContentBlock` | struct | `praxo.model.ContentBlock` | `ContentBlock` | `ContentBlock` | P1 |
| `model.Request` | struct | `praxo.model.Request` | `Request` | `Request` | P1 |
| `model.Response` | struct | `praxo.model.Response` | `Response` | `Response` | P1 |
| `model.ToolCall` | struct | `praxo.model.ToolCall` | `ToolCall` | `ToolCall` | P1 |
| `model.ToolSpec` | struct | `praxo.model.ToolSpec` | `ToolSpec` | `ToolSpec` | P1 |
| `model.Usage` | struct | `praxo.model.Usage` | `Usage` | `Usage` | P1 |
| `tool.Tool` | interface | `praxo.tool.Tool` | `Tool` | `Tool` | P1 |
| `tool.Registry` | struct | `praxo.tool.Registry` | `Registry` | `Registry` | P1 |
| `tool.Gateway` | interface | `praxo.tool.Gateway` | `Gateway` | `Gateway` | P1 |
| `event.Event` | struct | `praxo.event.Event` | `Event` | `Event` | P1 |
| `event.Sink` | interface | `praxo.event.Sink` | `Sink` | `Sink` | P1 |
| `policy.Hook` | interface | `praxo.policy.Hook` | `Hook` | `Hook` | P1 |
| `policy.Decision` | struct | `praxo.policy.Decision` | `Decision` | `Decision` | P1 |
| `memory.Store` | interface | `praxo.memory.Store` | `Store` | `Store` | P1 |
| `memory.Record` | struct | `praxo.memory.Record` | `MemoryRecord` | `Record` | P1 |
| `memory.Frame` | type | `praxo.memory.Frame` | `Frame` | `Frame` | P1 |
| `checkpoint.Checkpoint` | struct | `praxo.checkpoint.Checkpoint` | `Checkpoint` | `Checkpoint` | P1 |
| `checkpoint.Store` | interface | `praxo.checkpoint.Store` | `Store` | `Store` | P1 |
| `agent.Agent` | struct | `praxo.agent.Agent` | `Agent` | `Agent` | P1 |
| `agent.Options` | struct | `praxo.agent.Options` | `AgentOptions` | `AgentOptions` | P1 |
| `agent.New` | function | `praxo.agent.Agent` | `Agent` | `Agent.create` | P1 |
| `agent/types.Session` | struct | `praxo.agent.Session` | `Session` | `Session` | P1 |
| `agent/types.Result` | struct | `praxo.agent.Result` | `Result` | `Result` | P1 |
| `agent/stream.StreamPart` | struct | `praxo.stream.StreamPart` | `StreamPart` | `Streams.StreamPart` | P1 |
| `agent/types.Middleware` | struct | `praxo.middleware.Middleware` | `Middleware` | `Middleware` | P1 |
| `agent/types.RunState` | struct | `praxo.middleware.RunState` | `RunState` | `RunState` | P1 |
| `agent/types.ModelCall` | struct | `praxo.middleware.ModelCall` | `ModelCall` | `ModelCall` | P1 |
| `agent/types.ToolCall` | struct | `praxo.middleware.ToolCall` | `ToolCall` | `ToolCall` | P1 |
| `agent/types.ToolResult` | struct | `praxo.middleware.ToolResult` | `ToolResult` | `ToolResult` | P1 |
| `agent/context.MaxAgentsMDBytes` | const | `praxo.context.MaxAgentsMDBytes` | `MAX_AGENTS_MD_BYTES` | `Contexts.MAX_AGENTS_MD_BYTES` | P1 |
| `agent/context.ErrContextBudget` | var | `praxo.errors.ContextBudgetError` | `ContextBudgetError` | `ContextBudgetException` | P1 |
| `agent/context.EstimateTokens` | function | `praxo.context.estimate_tokens` | `estimateTokens` | `Contexts.estimateTokens` | P1 |
| `agent/context.LoadAgentsMD` | function | `praxo.context.load_agents_md` | `loadAgentsMd` | `Contexts.loadAgentsMd` | P1 |
| `agent/context.ContextBudget` | struct | `praxo.context.ContextBudget` | `ContextBudget` | `ContextBudget` | P1 |
| `agent/context.ContextCompactor` | interface | `praxo.context.ContextCompactor` | `ContextCompactor` | `ContextCompactor` | P1 |
| `agent/context.ModelSummarizer` | struct | `praxo.context.ModelSummarizer` | `ModelSummarizer` | `ModelSummarizer` | P1 |
| `agent/context.OffloadFunc` | type | `praxo.context.OffloadFunc` | `OffloadFunc` | `OffloadFunc` | P1 |
| `agent/context.Offloader` | interface | `praxo.context.Offloader` | `Offloader` | `Offloader` | P1 |
| `agent/middleware.CallLimitMiddleware` | function | `praxo.middleware.call_limit_middleware` | `callLimitMiddleware` | `Middleware.callLimit` | P1 |
| `agent/middleware.FallbackModel` | function | `praxo.middleware.fallback_model` | `fallbackModel` | `Middleware.fallbackModel` | P1 |
| `agent/middleware.PIIMiddleware` | function | `praxo.middleware.pii_middleware` | `piiMiddleware` | `Middleware.pii` | P1 |
| `agent/middleware.PIIRedactor` | struct | `praxo.middleware.PIIRedactor` | `PiiRedactor` | `PiiRedactor` | P1 |
| `agent/middleware.PIIRule` | struct | `praxo.middleware.PIIRule` | `PiiRule` | `PiiRule` | P1 |
| `agent/middleware.NewPIIRule` | function | `praxo.middleware.new_pii_rule` | `newPiiRule` | `PiiRule.of` | P1 |
| `agent/middleware.DefaultPIIRules` | function | `praxo.middleware.default_pii_rules` | `defaultPiiRules` | `PiiRules.defaults` | P1 |
| `agent/middleware.PIIFieldPolicy` | type | `praxo.middleware.PII_FIELD_KEEP` | `PIIFieldPolicy` | `PiiFieldPolicy` | P1 |
| `agent/middleware.PIIBlockPolicy` | struct | `praxo.middleware.PIIBlockPolicy` | `PIIBlockPolicy` | `PiiBlockPolicy` | P1 |
| `agent/middleware.DefaultPIIBlockPolicy` | function | `praxo.middleware.PIIBlockPolicy` | `PIIBlockPolicy` | `PiiBlockPolicy.defaults` | P1 |
| `agent/middleware.PIIMiddlewareWithBlockPolicy` | function | `praxo.middleware.pii_middleware` | `piiMiddleware` | `PiiMiddleware` | P1 |
| `agent/middleware.PIIRedactedSink` | function | `praxo.middleware.PIIRedactedSink` | `PIIRedactedSink` | `PiiRedactedSink` | P1 |
| `agent/middleware.StructuredOutput` | struct | `praxo.middleware.StructuredOutput` | `StructuredOutput` | `StructuredOutput` | P1 |
| `agent/middleware.ToolSelector` | interface | `praxo.middleware.ToolSelector` | `ToolSelector` | `ToolSelector` | P1 |
| `agent/middleware.ToolSelectionMiddleware` | function | `praxo.middleware.tool_selection_middleware` | `toolSelectionMiddleware` | `Middleware.toolSelection` | P1 |
| `agent/middleware.ModelToolSelector` | struct | `praxo.middleware.ModelToolSelector` | `ModelToolSelector` | `ModelToolSelector` | P1 |
| `tool/jsonschema.Schema` | struct | `praxo.jsonschema.Schema` | `Schema` | `Schema` | P1 |
| `tool/jsonschema.ValidationError` | struct | `praxo.jsonschema.ValidationError` | `ValidationError` | `ValidationError` | P1 |
| `tool/jsonschema.FromJSON` | function | `praxo.jsonschema.from_json` | `fromJson` | `Schemas.fromJson` | P1 |
| `toolcall.ParseToolCall` | function | `praxo.toolcall.parse_tool_call` | `parseToolCall` | `ToolCalls.parse` | P1 |
| `toolcall.StripToolCallMarkup` | function | `praxo.toolcall.strip_tool_call_markup` | `stripToolCallMarkup` | `ToolCalls.stripMarkup` | P1 |
| `toolcall.ParseInputJSON` | function | `praxo.toolcall.parse_input_json` | `parseInputJson` | `ToolCalls.parseInputJson` | P1 |

## 0.4.0 Public Facade Inventory

These symbols are published public facades for contract `0.4.0`, tracked in
the separate `api/contract04*` snapshots rather than the immutable Go `2.24.0`,
Python `0.26.0`, TypeScript `0.26.0`, or Java `0.26.0` main API snapshots. Go
uses the top-level `contract04` package (introduced in `2.25.0`, current in
`2.27.0` candidate) without breaking `pkg/...`; Python uses `praxo.contract04` (current
`0.28.0`); TypeScript exports `contract04` from the package root and
`dist/contract04` (current `0.28.0`); Java uses the public
`portableconfig.Contract04` facade and `Contract04Host`, `Contract04Manager`,
`Contract04Node` (source `0.28.0`; Maven Central `0.20.0` predates these
facades). Public release claims are bound per source tag in
`spec/release-records/0.4.0/migration.json`; current 31 Core source bindings
carry all three public claims, while historical tags keep their original
claims. TypeScript and Java classify delegation failures with a typed reason on
`DelegationError` rather than Python's separate exception subclasses; cleanup
protocols are asynchronous in Go/Python/TypeScript and explicit in Java.

| Go contract04 symbol | Python praxo.contract04 symbol | TypeScript / Java | Gate |
| --- | --- | --- | --- |
| `SpecVersion` | `SPEC_VERSION` | TS: `SPEC_VERSION`; Java: `Contract04.SPEC_VERSION` | public |
| `Assemble` | `load` | TS: `load`; Java: `Contract04.load` | public |
| `Build` | `build_host` | TS: `buildHost`; Java: `Contract04Host.build` | public |
| `Host` | `Host` | TS: `Host`; Java: `Contract04Host` | public |
| `DelegationConfig` | explicit build_host arguments | TS: `HostOptions`; Java: `Contract04Host.Options` | public |
| `Binder` | `HostBindings` | TS: `Bindings`; Java: `Contract04.Bindings` | public |
| `optional binder interfaces` | `Bindings` | TS: `Bindings`; Java: `Contract04.Bindings` | public |
| `Diagnostic` | `Diagnostic` | TS: `Diagnostic`; Java: `Contract04.Diagnostic` | public |
| `diagnostics return value` | `PortableConfigError` | TS: `PortableConfigError`; Java: `Contract04.ConfigurationError` | public |
| `AssemblyReport` | `AssemblyReport` | TS: `AssemblyReport`; Java: `Contract04.AssemblyReport` | public |
| `ModelHints` | `ModelHints` | TS: `ModelHints`; Java: `Contract04.ModelHints` | public |
| `ModelBinderWithHints` | HostBindings.model_with_hints | TS: `Bindings`; Java: `Contract04.Bindings.modelWithHints` | public |
| `ExtensionPlan` | `ExtensionPlan` | TS: `ExtensionPlan`; Java: `Contract04.ExtensionPlan` | public |
| `ExtensionInstaller` | `ExtensionInstaller` | TS: `ExtensionInstaller`; Java: `Contract04.ExtensionInstaller` | public |
| `ExtensionVerifier` | ExtensionInstaller.verify | TS: `ExtensionInstaller`; Java: `Contract04.ExtensionInstaller.verify` | public |
| `ExtensionCleaner` | ExtensionInstaller.cleanup | TS: `ExtensionInstaller`; Java: `Contract04.ExtensionInstaller.cleanup` | public |
| `ContextExtensionCleaner` | asynchronous cleanup | TS: `ExtensionInstaller`; Java: `Contract04.ExtensionInstaller.cleanup` | public |
| `MCPServerBinding` | `MCPServerBinding` | TS: `MCPServerBinding`; Java: `Contract04.MCPServerBinding` | public |
| `MCPServerBinder` | HostBindings.mcp_servers | TS: `Bindings`; Java: `Contract04.Bindings.mcpServers` | public |
| `MCPServerPlan` | `MCPPlan` | TS: `MCPPlan`; Java: `Contract04.MCPPlan` | public |
| `MCPServerPlanner` | Bindings.mcp_planner | TS: `Bindings`; Java: `Contract04.Bindings.planMCPServer` | public |
| `MCPTransport` | asynchronous close protocol | TS: `MCPTransport`; Java: `Contract04.MCPTransport` | public |
| `ErrMCPBindingAbsent` | `MCPBindingAbsent` | TS: `MCPBindingAbsent`; Java: `Contract04.MCPBindingAbsent` | public |
| partial-open cleanup return | `PartialResourceError` | TS: `PartialResourceError`; Java: `Contract04.PartialResourceError` | public |
| `Limits` | `Limits` | TS: `Limits`; Java: `Contract04.Limits` | public |
| `ParseLimits` | `parse_limits` | TS: `parseLimits`; Java: `Contract04.parseLimits` | public |
| `NewRoot` | `new_root` | TS: `newRoot`; Java: `Contract04Node.newRoot` | public |
| `Node` | `Node` | TS: `Node`; Java: `Contract04Node` | public |
| `Manager` | `DelegationManager` | TS: `DelegationManager`; Java: `Contract04Manager` | public |
| `NewManager` | `DelegationManager` constructor | TS: `DelegationManager`; Java: `Contract04Manager` | public |
| `Handle` | opaque manager-owned handle | TS: `Handle`; Java: `Contract04Manager.Handle` | public |
| error return | `DelegationError` | TS: `DelegationError`; Java: `Contract04.DelegationError` | public |
| error return | `DelegationBudgetError` | TS: `DelegationError`; Java: `Contract04.DelegationError` | public |
| error return | `DelegationCancelledError` | TS: `DelegationError`; Java: `Contract04.DelegationError` | public |
| error return | `DelegationDepthError` | TS: `DelegationError`; Java: `Contract04.DelegationError` | public |
| error return | `DelegationInputError` | TS: `DelegationError`; Java: `Contract04.DelegationError` | public |
| error return | `DelegationParentError` | TS: `DelegationError`; Java: `Contract04.DelegationError` | public |
| error return | `DelegationPolicyDeniedError` | TS: `DelegationError`; Java: `Contract04.DelegationError` | public |
| error return | `DelegationQueueFullError` | TS: `DelegationError`; Java: `Contract04.DelegationError` | public |
| error return | `DelegationReservationError` | TS: `DelegationError`; Java: `Contract04.DelegationError` | public |
| error return | `DelegationResetError` | TS: `DelegationError`; Java: `Contract04.DelegationError` | public |
| error return | `DelegationScopeError` | TS: `DelegationError`; Java: `Contract04.DelegationError` | public |

### TypeScript Public Facade

The published `@axisvela/praxo-core` package (`0.28.0`) exports `contract04`
from its root and as `dist/contract04`, implementing the configuration/MCP and
governed-delegation paths. Its 40 config cases, eight MCP configuration
scenarios and 17 delegation traces exercise native public entry points;
separate tests exercise real Agent/concurrent workers and stdio/HTTP MCP
fixture calls, and release workflow checks cover packed npm artifacts and
required-file omission. Earlier npm tags such as `0.26.0` keep their narrower
published claims.

| TypeScript symbol | Scope | Gate |
| --- | --- | --- |
| `AssemblyReport` | revision, resolved/skipped components, release | public |
| `Bindings` | trusted host dependencies and planners | public |
| `BudgetUnit` | shared ledger counters | public |
| `ConfigurationError` | primary/secondary diagnostics and retained report | public |
| `DelegationError` | governed denial reason | public |
| `DelegationManager` | real Agent worker queue and operation drain | public |
| `DelegationReason` | typed denial reasons | public |
| `DelegationTask` | copied task state | public |
| `Diagnostic` | configuration stage/code/path | public |
| `ExtensionInstaller` | plan/verify/install/activate/cleanup | public |
| `ExtensionPlan` | trusted installation metadata | public |
| `Handle` | opaque manager-owned task identity | public |
| `Host` | combined configuration and delegation owner | public |
| `HostOptions` | explicit host limits, scope and bindings | public |
| `Limits` | root-owned portable integer budgets and depth | public |
| `LoadOptions` | host binding, limits, signal and deadlines | public |
| `LoadResult` | Agent and resource report | public |
| `MCPBindingAbsent` | genuine absence sentinel | public |
| `MCPPlan` | preflight identity and owned opener | public |
| `MCPServerBinding` | trusted identity/capabilities/value | public |
| `MCPTransport` | owned close boundary | public |
| `ModelHints` | non-authoritative host hints | public |
| `Node` | inherited policy, frozen scope, shared budgets, native Agent | public |
| `PartialResourceError` | cleanup ownership after partial acquisition | public |
| `PortableConfigError` | common configuration refusal | public |
| `Reservation` | single-use pre-dispatch reservation | public |
| `SPEC_VERSION` | contract binding | public |
| `buildHost` | one-pass host dependency resolution | public |
| `load` | strict 0.4.0 configuration assembly | public |
| `newRoot` | governed tree construction | public |
| `parseLaunch` | strict non-resettable child envelope | public |
| `parseLimits` | explicit bounded root limits | public |

### Java Public Facade

Source release `java/v0.29.0` provides the public
`com.axisvela.praxo.portableconfig.Contract04` facade and `Contract04Host`,
`Contract04Manager`, `Contract04Node` for configuration/MCP and
governed-delegation. The 40 configuration cases, eight MCP configuration
scenarios, 17 delegation traces, concurrent real-Agent budget cases,
reservation/cancel/drain cases, resource cleanup and stdio/HTTP MCP fixtures
pass in `Contract04SelfTest` in CI, and the GitHub Release JAR build passed
isolated candidate consumer and required-class omission checks. The legacy
`0.3.0` loader rejects incompatible declared contract versions. Maven Central
still serves `0.20.0`, which does not contain this facade; Central publication
acceptance remains separate.

| Java contract04 symbol | Scope | Gate |
| --- | --- | --- |
| `Contract04` | version, strict load, limits/launch/error records and interfaces | public |
| `Contract04.AssemblyReport` | revision, resolved/skipped components, release | public |
| `Contract04.Bindings` | trusted host factories, capabilities, MCP planner | public |
| `Contract04.ConfigurationError` | primary/secondary diagnostics and retained report | public |
| `Contract04.DelegationError` | typed governed denial reason | public |
| `Contract04.Diagnostic` | configuration stage/code/path | public |
| `Contract04.ExtensionInstaller` | synchronous plan/verify/install/activate/cleanup | public |
| `Contract04.ExtensionPlan` | trusted installation metadata | public |
| `Contract04.Launch` | strict non-resettable child envelope | public |
| `Contract04.Limits` | root-owned portable integer budgets and depth | public |
| `Contract04.LoadOptions` | bindings, limits, deadlines and cancellation | public |
| `Contract04.LoadResult` | Agent and resource report | public |
| `Contract04.MCPBindingAbsent` | genuine absence sentinel | public |
| `Contract04.MCPOpener` | owned transport opener with cancellation token | public |
| `Contract04.MCPPlan` | preflight identity and optional owned opener | public |
| `Contract04.MCPServerBinding` | trusted identity/capabilities/value | public |
| `Contract04.MCPTransport` | owned close boundary | public |
| `Contract04.ModelHints` | non-authoritative host hints | public |
| `Contract04.PartialResourceError` | cleanup ownership after partial acquisition | public |
| `Contract04.Reservation` | single-use pre-dispatch reservation | public |
| `Contract04.SPEC_VERSION` | contract binding | public |
| `Contract04.load` | strict 0.4.0 configuration assembly | public |
| `Contract04.parseLaunch` | strict child-envelope validation | public |
| `Contract04.parseLimits` | explicit root-limit validation | public |
| `Contract04Host` | combined configuration and delegation owner | public |
| `Contract04Host.Options` | explicit host limits, scope and worker bounds | public |
| `Contract04Host.build` | one-pass host dependency resolution | public |
| `Contract04Manager` | real Agent queue, cancellation and close | public |
| `Contract04Manager.Handle` | opaque manager-owned task identity | public |
| `Contract04Manager.Task` | copied task state | public |
| `Contract04Node` | inherited policy, frozen scope, shared budgets, native Agent | public |
| `Contract04Node.newRoot` | governed tree construction | public |
| `Contract04Node.reserve` | single-use reservation and final authorization | public |
| `Contract04Node.run` | budgeted real Agent execution | public |
| `Contract04Node.cancel` | cancellation without refunding started work | public |
| `Contract04Node.drain` | waits for started operations before release | public |

## Linter Rules

The parity linter:

1. Reads `api/<version>.txt` and fails on any exported `pkg/...` package absent
   from the package inventory.
2. Discovers released Core scopes from [the language matrix](languages.md) and
   fails when a released Core has no split parity inventory. It does not require
   every P1 package row to be `parity`: `partial` and `planned` rows are feature
   coverage records, not vector-conformance results.
3. Validates declared rows and fails when a row names a symbol that the Core
   does not export, when a status/phase is invalid, or when a `parity`/`partial`
   row lacks its language symbol.
4. Fails when a wire artifact in `spec/wire` references an event, error, stream
   kind, or plugin field absent from the Go reference.
5. Does not compare source signatures; it compares symbol existence and vector
   behavior. It does not infer runtime, provider, or production maturity from a
   parity row or matrix label.

## Change Process

1. Add or change the Go declaration.
2. Update `spec/wire/` if the wire changed.
3. Add the package or symbol row here.
4. Add a vector for the behavior.
5. Confirm the Go runner passes.
6. Implement in each Core implementation. Record `parity` when the declared
   behavior is implemented and covered; record a documented `partial` gap when
   it is intentionally outside the current scope.

See [Multilingual Core design](../docs/contributing/core-design.md).
