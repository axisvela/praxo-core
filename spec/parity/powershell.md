# PowerShell Core Parity

- Tier: core
- SPEC_VERSION: 0.5.0
- Source version: 0.22.0 (`powershell/v0.22.0`, source tag not created yet; staged in source metadata)

The PowerShell Core is a shared-runtime wrapper over the C# Core. The agent
loop, policy, middleware, checkpoints, and event contracts execute in the C#
Core assembly; PowerShell exposes typed constructors and command wrappers. The
wrapper binds to `SPEC_VERSION` 0.4.0 through C# Core source (`0.26.0`); packaged
releases bundle that build's `Praxo.Core.dll`.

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

- Lifecycle-v1 uses real shared C# run, policy, model/tool action and attempt
  hooks, including denial without an execution attempt, cancellation, timeout,
  batch-error cleanup, streaming, and observer exception isolation. It adds no
  independent PowerShell agent runtime. Shared Core currently wraps
  ModelMiddleware-internal provider retries in one model attempt; the PowerShell
  regression explicitly reports this gap rather than inventing physical attempts.
- The optional PowerShell-owned OTLP bridge adapter maintains parent/child spans
  and monotonic durations; run/attempt counts and duration histograms use bounded
  outcome/error labels without legacy failure-metric duplication. Correlation
  IDs are opt-in; prompts, arguments, results and exception messages are excluded.
  W3C parent/tracestate and at most 16 explicit links are validated strictly.
  Active spans and drop-new export queues share an explicit capacity (default
  256). Observation never performs network I/O. `Sync-PraxoOtelLifecycle` drains
  explicitly under a total cancellation deadline; the HTTP transport also has a
  per-request timeout. It returns whether the queue drained, not collector
  acceptance; `FailureCount` records transport/status failures. Close discards
  remaining queued observations without exporting. Test transport is the
  thread-safe C# in-memory transport, not an unbounded user callback.
  `tests/lifecycle_otel.ps1` runs in the normal suite and covers real loop scopes,
  privacy, topology, strict propagation, queue overflow, local HTTP failure and
  bounded flush cancellation.

- Error classification and bounded labels: `Get-PraxoErrorClass`, C#
  `Praxo.Core.ErrorClassifier`, and the `Praxo.Core.ErrorClass` projection
  `{Code, Category, Operation}`.
- Governed options and scope: `New-PraxoAgentOptions -Governed`,
  `New-PraxoToolScope`, C# `AgentOptions.AllowNoPolicy`, and
  `AgentOptions.Scope`.

## Lifecycle Observation 0.5.0

| Go symbol | Language symbol | Status | Phase |
| --- | --- | --- | --- |
| `agent.LifecycleKind` | `Kind` on `Praxo.Core.LifecycleEvent` | partial | P2 |
| `agent.LifecyclePhase` | `Phase` on `Praxo.Core.LifecycleEvent` | partial | P2 |
| `agent.LifecycleOutcome` | `Outcome` on `Praxo.Core.LifecycleEvent` | partial | P2 |
| `agent.LifecycleError` | bounded shared C# classification | partial | P2 |
| `agent.LifecycleEvent` | `Praxo.Core.LifecycleEvent` | partial | P2 |
| `agent.LifecycleObserver` | `New-PraxoLifecycleObserver`, `New-PraxoAgentOptions -Lifecycle` | partial | P2 |
| `agent.Options.Lifecycle` | `New-PraxoOtelLifecycle`, `Sync-PraxoOtelLifecycle` | partial | P2 |
| `correlation.ParseTraceParent` | `New-PraxoOtelLifecycle -TraceParent` | partial | P2 |
| `correlation.FormatTraceParent` | `Praxo.Core.OtelLifecycleAdapter` injection | partial | P2 |
| `correlation.ParseTraceState` | `New-PraxoOtelLifecycle -TraceState` | partial | P2 |

`tests/lifecycle_otel.ps1` runs in the normal PowerShell suite over the shared C# Core assembly. Local verification passed real run/policy/model/tool spans, denial without attempts, cancellation, timeout, streaming, observer isolation, strict W3C, privacy, bounded queue/flush and local HTTP failure. ModelMiddleware-internal provider retries remain one shared Core attempt; PowerShell does not fabricate physical attempts. PowerShell 7.4+ is required for the module.

## Execution Contract 0.4.0

Source version `0.20.0` (`powershell/v0.22.0`) targets `SPEC_VERSION` `0.4.0`
through the in-process C# Core `0.24.0` runtime (`Praxo.Core.Config04` and
`Praxo.Core.Delegation`). It passes all 11 common `governance` vectors on the
public PowerShell Agent path, skipping only the Go-only `on-tool-call` seam, and
adds public native PowerShell entries for portable configuration/MCP and
governed delegation:

- Governance: existing `New-PraxoAgentOptions`/`New-PraxoAgent`/`Invoke-PraxoAgent`,
  `New-PraxoInterruptHandler`, `New-PraxoInterruptDecision`,
  `New-PraxoInterruptApproval`, and `Add-PraxoInterruptTool` now run against
  the 0.4.0 C# Core approval-integrity behavior: callback mutation fails closed
  with `AGENT_APPROVAL_DENIED` and zero effects, explicit HITL edit decisions are
  reauthorized once on the edited arguments, history/result IDs match execution,
  and policy backend failures fail closed.
- Portable configuration/MCP: `New-PraxoConfigBindings`,
  `Test-PraxoConfigDocument`, `Import-PraxoConfigAssembly`, and
  `Close-PraxoConfigAssembly` wrap `PortableConfig04` over a separate
  `Praxo.PowerShell.dll` bridge (same .NET process, no FFI). They enforce strict
  bounded UTF-8 parsing, exact `0.4.0` contract binding, explicit host
  capability/extension/binding resolution, host-bound MCP preflight and owned
  lifecycle, frozen declared tool scope, and reverse cleanup with bounded
  timeout. The legacy 0.3.0 `PortableConfigBridge` loader stays bound to `0.3.0`
  and rejects `0.4.0` documents.
- Governed delegation: `New-PraxoDelegationLimits`,
  `ConvertFrom-PraxoDelegationLimits`, `New-PraxoGovernedDelegation`,
  `Invoke-PraxoDelegationLaunch`, `Invoke-PraxoDelegationCancel`,
  `Get-PraxoDelegationTask`, `Get-PraxoDelegationNode`,
  `New-PraxoDelegationCall`, `Invoke-PraxoDelegationDispatch`,
  `Invoke-PraxoDelegationRelease`, `Get-PraxoDelegationUsage`, and
  `Close-PraxoGovernedDelegation` wrap `DelegationNode04` and
  `GovernedDelegation04` with host-owned root limits, shared atomic ledger,
  immutable depth, inherited policy chain, frozen delegable scope, queued and
  in-flight cancellation, real Agent child runs, and concurrent admission over a
  bounded worker queue. The legacy `New-PraxoSubagentManager` export was removed on 2026-12-30; the shared request/result/task seam remains and is not governed delegation.

Native tests live in `language/powershell/tests/spec04_governance.ps1`,
`spec04_config.ps1`, `spec04_config_lifecycle.ps1`, `spec04_mcp_transport.ps1`,
`spec04_delegation.ps1`, and `spec04_delegation_agent.ps1`. The config lifecycle
tests use the host-owned transport seam for preflight, reverse cleanup, bounded
timeout, partial-open rollback, and extension activation failure rollback; the
MCP transport test separately exercises the shared C# Core's real MCP client
over fake stdio and loopback Streamable HTTP fixtures, including tool allow/deny
results, process reaping, and DELETE session cleanup. Source/artifact verification is
`pwsh -NoProfile -File language/powershell/tests/run_spec04_suite.ps1` and
`python language/powershell/tests/run_spec04_artifact_consumer.py`; the latter
runs the suite from an isolated module directory containing the `.psd1`,
`.psm1`, `Contract04.ps1`, `Praxo.Core.dll`, and `Praxo.PowerShell.dll` with a
clean `pwsh -NoProfile`, asserts all code origins are inside the isolated
package, and runs omission negative controls deleting `Contract04.ps1` and
`Praxo.PowerShell.dll`.

Intentional 0.4.0 compatibility notes: present optional MCP binding mismatches
reject, nested non-finite configuration numbers reject, delegation limits and
depth are explicit trusted-parent inputs, and MCP IDs follow the schema pattern
(`catalog.v1` is valid) rather than the extension ID grammar. The PowerShell
Gallery registry version remains the published `0.19.0` until the staged
`powershell/v0.22.0` source release is published.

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
