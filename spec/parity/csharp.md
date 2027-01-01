# C# Parity

- Tier: core
- SPEC_VERSION: 0.5.0
- Source version: 0.26.1 (`csharp/v0.26.1`, source tag not created yet; staged in source metadata)

The C# core passes all eleven vectors and checks a public API snapshot. The
rows below map the implemented surface to the Go reference. `partial` means the
C# API covers the vector behavior and the common path, but not every optional
Go hook or adapter feature.

Source version `0.26.1` (source tag `csharp/v0.26.1`, source tag not created yet; staged in source metadata) targets `SPEC_VERSION` `0.4.0`. It
passes all 11 common `governance` vectors on real `Agent` runs (skipping only the
Go-only `on-tool-call` seam without counting it as a pass) and adds public native
`0.4.0` portable configuration with host-bound MCP lifecycle
(`Praxo.Core.Config04.PortableConfig04`) and governed delegation over real `Agent`
runs (`Praxo.Core.Delegation.GovernedDelegation04`). The legacy `0.3.0` loaders
remain version-scoped to `0.3.0`.

| Go symbol | C# symbol | Status | Phase |
| --- | --- | --- | --- |
| `tool.SpecProvider` | `IToolSpecProvider` | parity | P1 |
| `toolcall.ParseToolCall` | `ToolCallParser.Parse` | partial | P1 |
| `toolcall.StripToolCallMarkup` | `ToolCallParser.StripMarkup` | partial | P1 |
| `toolcall.ParseInputJSON` | `ToolCallParser.ParseInputJson` | partial | P1 |
| `tool/jsonschema.Schema` | `JsonSchema.Validate` | partial | P1 |
| `plugin.ParseManifest` | `Plugin.ParseManifest` | partial | P1 |
| `policy.NewPathChecker` | `PathChecker` constructor | parity | P1 |
| `memory.NewMemoryStore` | `InMemoryMemoryStore` constructor | parity | P1 |
| `event.Event` | `Event` | parity | P1 |
| `event.MultiSink` | `MultiSink` | parity | P1 |
| `event.FilterSink` | `FilterSink` | parity | P1 |
| `agent.New` | `Agent` constructor | partial | P1 |
| `agent.Result` | `RunResult` | partial | P1 |
| `agent.EstimateTokens` | `ContextEstimator.EstimateTokens` | parity | P1 |
| `agent.StructuredOutput` | `StructuredOutput` | partial | P1 |
| `agent.PIIRedactor` | `PiiRedactor` | parity | P1 |
| `agent.PIIRule` | `PiiRule` | parity | P1 |
| `agent/middleware.PIIFieldPolicy` | `PiiFieldPolicy` | parity | P1 |
| `agent/middleware.PIIBlockPolicy` | `PiiBlockPolicy` | parity | P1 |
| `agent/middleware.DefaultPIIBlockPolicy` | `PiiBlockPolicy.Defaults` | parity | P1 |
| `agent/middleware.PIIMiddlewareWithBlockPolicy` | `PiiMiddleware` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `PiiRedactedSink` | parity | P1 |
| `agent.FallbackModel` | `ModelFallback.Fallback` | parity | P1 |
| `agent/hitl.Interrupt` | `Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `InterruptAction` | parity | P2 |
| `agent/hitl.InterruptDecision` | `InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `IInterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `IInterruptApproval` | parity | P2 |
