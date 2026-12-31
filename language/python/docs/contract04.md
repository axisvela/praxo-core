# contract04 API

PRAXO-CORE (praxo-core, praxocore) exposes native SPEC `0.4.0`
configuration/MCP and governed delegation through `praxo.contract04` in source
version `0.29.0` (source tag `python/v0.29.0` is pushed to origin
and not created; PyPI `praxo-core==0.27.0` is published; earlier `0.26.0`
retains its earlier claim). Existing
`praxo.portable_config` `0.3.0` behavior is unchanged. The ungoverned legacy
`praxo.delegation.SubagentManager` has been removed; use
`praxo.contract04.DelegationManager`, while shared `Subagent*` DTO and runner
contracts remain in `praxo.delegation`.

Use `load(data, bindings=Bindings(base))`, where `base` is `HostBindings`
containing trusted model, tool and policy factories. Definitions must declare
`contractVersion: "0.4.0"`; inline commands and arbitrary extension loading are
not supported. Inspect `PortableConfigError.diagnostics` on failure. Successful
assembly returns an Agent and `AssemblyReport`; always await `report.release()`
after work finishes. The report carries a content revision and cleanup results.

`ModelHints`, `ExtensionPlan`, `ExtensionInstaller`, and `MCPServerBinding`
are the host binding types. `Bindings.mcp_planner` can return `MCPPlan` for an
owned asynchronous transport. Only genuine absence raises `MCPBindingAbsent`;
a present binding with wrong identity/capabilities must fail. Borrowed
prebound transports are not closed. `PartialResourceError` preserves a
partially acquired resource for cleanup. `Diagnostic` carries stage/code/path.

`build_host` returns `Host`, combining the Agent, report and
`DelegationManager`. Supply explicit `Limits` (or use `parse_limits`),
delegable tool names and a ceiling. Use `host.root_handle`,
`host.launch_child`, and `host.wait_child`; always await `host.close()`.
For standalone assembly, `new_root` returns `Node`; give that root to
`DelegationManager`. Handles are owned by their manager, not serializable
authorities. Child scope can only narrow, policies are inherited, and limits
are root-owned across children. Ordinary `host.agent.run` calls are separate
from the child-run ledger.

`DelegationError` is the common catch type. Typed reasons include
`DelegationBudgetError`, `DelegationCancelledError`, `DelegationDepthError`,
`DelegationInputError`, `DelegationParentError`, `DelegationPolicyDeniedError`,
`DelegationQueueFullError`, `DelegationReservationError`, `DelegationResetError`,
and `DelegationScopeError`. Private backing modules are implementation details;
applications must import the public facade.

Candidate snapshots are checked with `api-snapshot.py --contract04 --check`
and `api-signatures.py --contract04 --check`, separately from immutable
release snapshots. Native vector/lifecycle and public-entry tests do not
replace all-language or published-registry acceptance. Four-language public
coverage is recorded as source claims for pushed tags; Go module, PyPI and npm
published the 2.25.0/0.27.0 packages, while Java Maven Central remains at
`0.20.0`.
