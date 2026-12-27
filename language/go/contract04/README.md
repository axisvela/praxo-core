# contract04 public facade

PRAXO-CORE (praxo-core, praxocore) exposes the native SPEC `0.4.0`
configuration/MCP and governed-delegation implementations through
`github.com/axisvela/praxo-core-go/v2/contract04` in source version `2.25.0`
(tag `go/v2.25.0`; published module `v2.25.0` includes this facade; earlier
`go/v2.24.0` retains its earlier claim).
It does not change the existing `pkg/...` interfaces or the legacy `0.3.0`
portable configuration loader.

## Entry points

- `Assemble`: parse and preflight a `praxo.config/v1` byte document with
  `contractVersion: "0.4.0"` against trusted host bindings.
- `Build`: assemble an Agent and a governed delegation manager together.
- `NewRoot`, `NewManager`, `ParseLimits`: build a delegation tree separately.

Host applications implement `Binder`; configuration is never permission to
download extensions, execute commands, or trust remote MCP endpoints.
Optional host interfaces are `ModelBinderWithHints`, `ExtensionInstaller`,
`ExtensionVerifier`, `ExtensionCleaner`, `ContextExtensionCleaner`,
`MCPServerBinder`, and `MCPServerPlanner`. The associated value types are
`ModelHints`, `ExtensionPlan`, `MCPServerBinding`, `MCPServerPlan`, and
`MCPTransport`. `ErrMCPBindingAbsent` means genuine absence, not a mismatched
present binding. A planner's opened transports are owned; prebound values
are borrowed. Handle `Diagnostic` results before using an assembled Agent.

`AssemblyReport` retains a configuration revision and cleanup hooks. Call
`ReleaseContext` or `Release` when present; hooks may be nil if assembly owns
no resources. `Host.Close` shuts down children before releasing resources.
Do not abandon a host or report while work is running.

`DelegationConfig` supplies root `Limits`, delegable names, and the ceiling.
`Node`, `Manager`, and opaque `Handle` are aliases to the native implementation.
Children inherit policy, cannot widen tool scope, and share root-owned budgets.
Calls already started are not refunded. A host's ordinary `Agent.Run` is
distinct from its governed child-run ledger.

## Current verification boundary

External-package tests exercise assembly, real parent/child Agent calls,
allow/deny, scope/reset rejection, and child budget exhaustion using only
public imports. Internal native vector and lifecycle tests remain required.
Four-language public capability acceptance and release binding updates are
recorded as source claims for pushed tags; registry installation is verified
separately from source-archive acceptance.
