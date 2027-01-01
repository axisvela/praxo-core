# contract04 API

PRAXO-CORE (praxo-core, praxocore) provides native SPEC `0.4.0`
configuration/MCP and governed delegation in source version `0.29.0` both as the
`contract04` namespace export of the package root
(`import { contract04 } from "@axisvela/praxo-core"` or
`const { contract04 } = require("@axisvela/praxo-core")`) and as the submodule
`@axisvela/praxo-core/dist/contract04`. Both expose the same functions and types
from `src/contract04.ts`. Source tag `typescript/v0.29.0` is staged in source
metadata and not created; npm `0.27.0` is published and exposes only the
`@axisvela/praxo-core/dist/contract04` submodule (use the submodule path until a
package carrying root `contract04` is published). Existing root exports and the
legacy `0.3.0` portable loader retain their behavior; the ungoverned legacy
`SubagentManager` has been removed in favor of governed `contract04` delegation,
while shared DTO types and `SubagentUpdateUnsupported` remain in
`src/delegation.ts`. `contract04` is added as one namespace export so names such
as `SPEC_VERSION` inside the namespace do not collide with root exports.

## Configuration and MCP

Call `await load(bytes, { bindings })`; input must declare
`apiVersion: "praxo.config/v1"` and `contractVersion: "0.4.0"`.
`LoadResult` returns an Agent and `AssemblyReport`. Always await
`report.release()` after use. `report.revision` is the input SHA-256;
the report also lists resolved/skipped extensions and MCP servers.

`Bindings` supplies synchronous trusted model/tool/policy factories, optional
`ModelHints`, capabilities, and host-selected extension/MCP bindings.
Configuration never authorizes a URL, command, download, or arbitrary module.
An MCP declaration does not grant any tools to the Agent.

`mcpPlanner` returns `MCPPlan` with a verified `MCPServerBinding` and an
optional asynchronous `open(signal)`. Opened `MCPTransport` resources are
owned; prebound `mcpServers` values without an opener are borrowed.
Throw `MCPBindingAbsent` only for genuine absence. An optional but present
mismatched binding is an error. Required capabilities must match before
model factories, transport opens or extension installation.

`ExtensionInstaller` must implement synchronous `plan` and `verify`, and
`install`, `activate`, `cleanup` with synchronous or asynchronous completion.
All plans are checked before any installation. Throw `PartialResourceError`
with an acquired resource if an opener/installer fails after acquiring it.
Successful activation and failed partial activation both retain cleanup
ownership. Late acquisitions after timeout are closed when they complete.

`LoadOptions` supports an AbortSignal and positive bounded
`openTimeoutMs`/`cleanupTimeoutMs`. Release is reverse and idempotent; incomplete
cleanup and cleanup failures are explicit `Diagnostic` values. A
`ConfigurationError` retains primary diagnostics, secondary cleanup results,
and the report. Arbitrary provider errors are not copied into diagnostics.
`PortableConfigError` is the common configuration error type.
Timeouts bound asynchronous work; JavaScript cannot preempt a synchronous
host callback that blocks its event loop. Such callbacks remain host-owned.

## Governed delegation and combined host

`newRoot` (or `Node.createRoot`) accepts trusted model/tools, delegable names,
the host ceiling, policy, and explicit `Limits`. `parseLimits` validates a
strict JSON envelope. Limits/scopes are copied; child scope only narrows,
policies are inherited and children share root-owned child/model/tool budgets.
`usage()` returns a copy. Ordinary `host.agent.run` is outside that child ledger.

`Node.child`, `run`, `reserve`, `cancel`, and `drain` expose native boundaries.
`BudgetUnit` identifies budget counters. A `Reservation` is single-use:
`dispatch` reauthorizes the frozen request and commits usage just before
calling the native implementation; `release` is legal only before dispatch.
Failed or cancelled started operations are not refunded. Cancel releases
undispatched reservations. `drain` waits for started operations; call it
after cancellation when no more operations can be admitted.

`DelegationManager` schedules real Agent runs with bounded workers and queue.
Use its opaque manager-owned `Handle` objects, not objects reconstructed from
ids. `launchJSON` uses the strict `parseLaunch` envelope; child requests cannot
reset depth, limits, policy or registry. `wait` returns a copied
`DelegationTask`; canceled task status does not prove the underlying operation
has ended. `close` cancels and waits for both tasks and started operations.
It returns false on timeout, retaining ownership for a subsequent close.
`DelegationError.reason` is a `DelegationReason`; it distinguishes scope,
budget, depth, policy, reset, ownership, cancellation and queue failures.

`await buildHost(bytes, HostOptions)` combines configuration and delegation
without rebinding model/tools/policy a second time. `Host` supplies `agent`,
`report`, `revision`, `delegation`, `rootHandle`, `launchChild`, `waitChild`,
and `close`. A failed drain does not release MCP/extension resources while
started work is still running; retry close after that work finishes.

## Acceptance and publication boundaries

Native tests cover the 40 configuration cases, eight MCP configuration
scenarios, 17 delegation traces, real Agent allow/deny, native concurrent
admission, late cleanup, and stdio/HTTP MCP fixture handshakes/tool calls.
Separate final npm archive consumers exercise public behavior, declaration
compilation, and a required-runtime-file omission control outside the source
workspace. These source and artifact checks do not establish production
acceptance. npm `@axisvela/praxo-core@0.27.0` is published. Check candidate
`contract04` API files with `--contract04 --check` on the existing API
snapshot/signature tools; earlier release snapshots remain separate.
