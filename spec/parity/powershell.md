# PowerShell Core Parity

- Tier: core
- SPEC_VERSION: 0.3.0

The PowerShell Core is a shared-runtime wrapper over the C# Core. The agent
loop, policy, middleware, checkpoints, and event contracts execute in the C#
Core assembly; PowerShell exposes typed constructors and command wrappers. The
wrapper binds to `SPEC_VERSION` 0.3.0 through the released C# Core.

| Go symbol | PowerShell symbol | Status | Phase |
| --- | --- | --- | --- |
| `tool.SpecProvider` | `New-PraxoFuncTool -Parameters -Risk` | parity | P1 |
| `toolcall.ParseToolCall` | `Get-PraxoToolCall` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `Remove-PraxoToolCallMarkup` | parity | P1 |
| `tool/jsonschema.Schema` | `Test-PraxoJsonSchema` | parity | P1 |
| `plugin.ParseManifest` | `Get-PraxoPluginManifest` | parity | P1 |
| `memory.Store` | `New-PraxoMemoryStore`, `Add-PraxoMemoryRecord`, `Find-PraxoMemory` | parity | P1 |
| `event.Event` | C# `Praxo.Core.Event` | parity | P1 |
| `agent/stream.StreamPart` | `Get-PraxoStreamKinds` | partial | P1 |
| `checkpoint.Allowlist` | `New-PraxoCheckpointAllowlist`, `ConvertTo-PraxoCheckpoint`, `ConvertFrom-PraxoCheckpoint` | parity | P1 |
| `policy.PathChecker` | `New-PraxoPathChecker`, `Test-PraxoPath` | parity | P1 |
| `agent/context.ContextBudget` | `New-PraxoContextBudget`, `Invoke-PraxoContextCompact` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `New-PraxoPiiRedactor`, `Invoke-PraxoPiiRedaction` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `New-PraxoPiiRedactedSink` | parity | P1 |
| `agent.Agent` | `New-PraxoAgent`, `Invoke-PraxoAgent`, `Invoke-PraxoAgentStream` | parity | P1 |
| `agent.Options.Scope` | `New-PraxoToolScope`, `AgentOptions.Scope` | parity | P2 |
| `agent.ToolScopeAllRegistered` | `New-PraxoToolScope -Mode AllRegistered` | parity | P2 |
| `agent.Options.AllowNoPolicy` | `New-PraxoAgentOptions -Governed`, `AgentOptions.AllowNoPolicy` | parity | P2 |
| `agent/hitl.Interrupt` | C# `Praxo.Core.Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | C# `InterruptAction` | parity | P2 |
| `agent/hitl.InterruptDecision` | `New-PraxoInterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `New-PraxoInterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `New-PraxoInterruptApproval` / `Add-PraxoInterruptTool` | parity | P2 |

Released execution acceptance (not additional Go symbols):

- Error classification and bounded labels: `Get-PraxoErrorClass`, C#
  `Praxo.Core.ErrorClassifier`, and the `Praxo.Core.ErrorClass` projection
  `{Code, Category, Operation}`.
- Governed options and scope: `New-PraxoAgentOptions -Governed`,
  `New-PraxoToolScope`, C# `AgentOptions.AllowNoPolicy`, and
  `AgentOptions.Scope`.

## Execution Contract 0.3.0

The default `New-PraxoAgentOptions` constructor remains the legacy permissive
compatibility path. `New-PraxoAgentOptions -Governed` selects the C# governed
options object; governed runs require an explicit `Scope` and a Policy unless
`AllowNoPolicy` is set. `language/powershell/tests/run.ps1` contains named
native tests that exercise the accepted behavior through the C# Core:

- `Test-Gov01MissingPolicy`, `Test-Gov02ScopeRequired`,
  `Test-Gov03AllRegisteredSnapshot`, `Test-Gov04RunEntryFreeze`, and
  `Test-Gov05IndependentOptOuts` cover governed construction, scope snapshots,
  frozen effective configuration, and independent opt-outs.
- `Test-Exec01FinalAuthorizedHistory` covers the final authorized name,
  arguments, result id, and conversation history.
- `Test-Exec02SharedModelMiddleware` covers the same declared model middleware
  ordering for streaming and non-streaming runs.
- `Test-Exec03BatchOutcomeObservation` covers observing every started batch
  outcome after the first failure.
- `Test-Exec04CancellationTerminalOrdering` covers cancellation before
  completion with one terminal event.
- `Test-Exec05PrimaryErrorPrecedence` covers the first primary error surviving
  a cleanup callback failure.
- `Test-Exec06CompletionDeliveryFailure` covers a completion delivery failure
  that emits no opposite terminal event.
- `Test-Err03EffectCertaintyBlocked` records the effect-certainty gap.
- `Test-Obs01BoundedMetricLabels` covers the bounded
  `{code, category, operation}` projection.

Requirement acceptance:

- `GOV-01` Missing Policy is rejected unless `AllowNoPolicy` is set. `partial`
  (P2). BLOCKED exact sentinel: the C# Core raises `InvalidOperationException`
  with a policy message, not `AGENT_POLICY_REQUIRED`.
- `GOV-02` Omitted scope is rejected; explicit empty scope allows zero tools.
  `partial` (P2). BLOCKED exact sentinel: the C# Core raises
  `InvalidOperationException` with a tool-scope message, not
  `AGENT_TOOL_SCOPE_REQUIRED`.
- `GOV-03` All-registered scope snapshots names at assembly. `parity` (P2).
- `GOV-04` Direct run entry revalidates required controls and freezes effective
  configuration. `partial` (P2). C# construction revalidates and freezes the
  scope; the wrapper does not expose a separate run-entry sentinel.
- `GOV-05` Policy and tool-scope opt-outs do not disable each other or other
  safety checks. `parity` (P2).
- `EXEC-01` Final authorized tool calls match conversation history and result
  ids. `parity` (P2).
- `EXEC-02` Streaming uses the same declared model middleware ordering.
  `parity` (P2).
- `EXEC-03` Started batch outcomes are all observed despite an earlier failure.
  `parity` (P2).
- `EXEC-04` Cancellation and terminal commit have a defined single-terminal
  ordering. `parity` (P2).
- `EXEC-05` The first primary error survives cleanup and reporting failures.
  `parity` (P2).
- `EXEC-06` Completion delivery failure does not imply rollback or an opposite
  terminal event. `parity` (P2).
- `ERR-01` Covered boundaries expose a stable code without parsing messages.
  `partial` (P2). The C# classifier keeps a finite reviewed subset and projects
  unknown boundaries to a bounded fallback.
- `ERR-02` Native causes stay local and are excluded from the default
  projection. `partial` (P2). The `ErrorClass` projection excludes messages,
  causes, arguments, and provider bodies; the C# `PraxoException` does not
  retain a native cause chain.
- `ERR-03` Execution state, reason, and effect certainty remain distinct.
  `n/a` (P2). BLOCKED: the C# `ErrorClass` exposes only code, category, and
  operation; committed, no-effect, and unknown certainty and retry safety are
  not observable through the wrapper.
- `OBS-01` Metrics use bounded `{code, category, operation}` labels, not raw
  messages or correlation ids. `partial` (P2). The classifier projection is
  bounded; the wrapper does not emit metrics or provide an exporter.
- `SPEC-01` Claimed optional capabilities satisfy their complete declared
  behavior. `n/a` (no optional capability is claimed beyond the shared C# Core
  surface).

The packaged consumer at `language/powershell/examples/consumer` imports the
module with `Praxo.Core.dll` in the module directory and verifies deterministic
governance allow/deny behavior. The C# Core owns the EXEC, ERR, and OBS runtime
behavior; this inventory records wrapper delegation and the named acceptance
tests, not independent PowerShell reimplementation.
