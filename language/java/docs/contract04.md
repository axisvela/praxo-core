# contract04 API

PRAXO-CORE (praxo-core, praxocore) provides native SPEC `0.4.0`
configuration/MCP and governed delegation in the Java package
`com.axisvela.praxo.portableconfig` of source version `0.29.0` (source tag
`java/v0.29.0` is pushed to origin; Maven Central
publishes `0.29.0` and earlier source tags retain their earlier claim). Existing package APIs remain governed by their
immutable release snapshots and the legacy portable loader accepts only `0.3.0`.

## Configuration and MCP

Use `Contract04.load(bytes, Contract04.LoadOptions)`. The document must declare
`apiVersion: "praxo.config/v1"` and `contractVersion: "0.4.0"`. The result is a
`Contract04.LoadResult` containing an Agent and `AssemblyReport`. Always call
`report.release()` after work completes; it is reverse, repeatable, and returns
explicit cleanup diagnostics.

`Contract04.Bindings` supplies trusted model, tool, policy, and capability
host resolution. `ModelHints` are hints, not authorization. `mcpServers()` returns
prebound host values; those transports are borrowed. Override `planMCPServer`
to return an `MCPPlan`; its `MCPOpener` can return an owned `MCPTransport`.
`MCPBindingAbsent` means genuine absence only: an optional server that is
present but mismatched fails preflight. Configuration never specifies commands,
URLs, downloads, or arbitrary classes as authority. MCP declarations do not
grant Agent tools.

Preflight validates all MCP identities/capabilities and extension plans before
model factories, transport opens, or extension installation. Extension
installation uses `Contract04.ExtensionInstaller` (`plan`, `verify`, `install`,
`activate`, `cleanup`). If activation fails after acquiring a resource, throw
`PartialResourceError(resource)` so cleanup retains ownership. The same
applies to an opened transport. Timeouts and cancellation bound asynchronous
work and late acquisitions are still closed when they complete; a synchronous
callback that blocks the calling thread is host-owned. Cleanup failures remain
secondary diagnostics and never replace the primary failure or expose raw
host error strings.

## Governed delegation and combined host

`Contract04Node.newRoot` constructs the root ledger with explicit `Limits`,
trusted model/tools, delegable names, host ceiling and policy. Tool descriptors
and scope snapshots are frozen at construction. `Contract04.parseLimits` and
`Contract04.parseLaunch` enforce strict JSON envelopes; child requests cannot
reset depth, limits, policy, or registry.

`Contract04Node.child`, `reserve`, `run`, `cancel`, `usage`, `drain` expose
native boundaries. A `Contract04.Reservation` is single-use: `dispatch`
reauthorizes the frozen request and commits usage immediately before invoking
the native implementation. `release` is legal only before dispatch. Cancelled
or failed started operations are not refunded; root-owned child/model/tool
budgets are shared by all descendants. Policies are inherited and can only
narrow tool scope.

`Contract04Manager` schedules real Agent runs with bounded workers and queue.
`launchJSON` accepts the strict `parseLaunch` envelope. `Handle` values are
opaque manager-owned identities; handles from another manager are rejected.
`waitFor` returns copied `Contract04Manager.Task` state. A cancelled task does
not prove the underlying model/tool operation ended. `close` cancels tasks and
waits for both tasks and started operations, returning `false` on timeout while
retaining ownership for retry. `Contract04.DelegationError.reason()` distinguishes
input, scope, budget, depth, policy, reset, ownership, cancellation, and queue
failures. The legacy ungoverned `SubagentManager` is removed; migrate callers
to `Contract04Node` and `Contract04Manager`, while shared `agent.delegation`
request/result/task/runner DTOs remain available.

`Contract04Host.build` resolves model/tools/policy once during preflight and
returns a host with `agent()`, `report()`, `revision()`, `delegation()`,
`rootHandle()`, `launchChild()`, `waitChild()`, and `close()`. A failed drain
does not release configuration resources while started work is still running.

## Acceptance and publication boundaries

Native tests cover the 40 configuration cases, eight MCP configuration
scenarios, 17 delegation traces, public Agent allow/deny, concurrent
reservations and real Agents, bounded queue/cancel/drain, resource cleanup, and
stdio/HTTP MCP fixture handshakes/tool calls. Separate isolated JAR consumers
exercise public runtime behavior and a required-class omission control outside
the source workspace. Check candidate `contract04` artifacts with
`--contract04 --check` on `ApiSnapshot` and `ApiSignatures`; immutable `0.26.0`
release snapshots remain separate. Source and artifact checks do not establish
Maven Central acceptance; Java source tag `java/v0.29.0` and Maven Central
`0.29.0` are published while earlier tags remain historical.
