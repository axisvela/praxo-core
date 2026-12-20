# Configured Service Design

**Status: long-term, post-1.0 design proposal; not an active service contract;
2026-12-13.**
PRAXO-CORE (praxo-core, praxocore) remains an embeddable MIT framework. This
proposal describes an optional service boundary over native Framework
Implementations, not a managed platform or another agent loop. Existing HTTP
examples and the local prototype under `language/go/tests/portable-config/service` do not
implement the API proposed here.

Configurable services, the common HTTP API, and the independent shared UI are
deferred until after the participating Framework Implementations reach their
applicable 1.0/stable baseline and pass a separate entry review. Go retains its
existing v2 module line; this is not a portfolio-wide version requirement.
Current work prioritizes embeddable framework stability, configuration validation,
security fixes, and packaged-consumer acceptance. Existing prototype repairs do
not authorize building a new service host or UI before that gate.

## Architecture

The existing primary integration is **embeddable**: applications construct and
inject native framework instances and host-owned model/tool/policy dependencies
directly, without a portable loader, HTTP service, or shared UI. Portable assembly
is an optional experimental convenience, not a prerequisite for embedding.
The diagram below describes only the deferred service path:

```text
independent UI project / application client
                |
versioned HTTP service protocol
                |
language-native service adapter
                |
host-authorized service catalog + immutable configuration revisions
                |
portable definition + scoped trusted bindings
                |
native Framework Implementation agent loop
```

Embedded applications may optionally use the assembly layer without HTTP or a UI. Core
must not import a service host, frontend, optional adapter, or product runtime.
Backend language selection happens at deployment; switching an endpoint does
not migrate an in-flight run, session, or checkpoint.

## Configuration Boundaries

| Object | Responsibility |
| --- | --- |
| Portable Agent definition | One Agent's model, tools, policy, scope, limits, requirements, and extensions. |
| Host deployment catalog | Map authorized service IDs to definitions, revisions, binding sets, quotas, and implementation artifacts. |
| Configuration revision | Immutable host-assigned identity for a definition and its selected binding versions; not a credential or trust proof. |
| Runtime assembly | Frozen targets and owned resources for one effective configuration. |
| Run | One execution pinned to a service and effective revision within an authorized tenant boundary. |

Keep the current `praxo.config/v1` proposal's single `agent` shape. Multiple
definitions can coexist; do not add a top-level `agents` or `services` field,
implicit inheritance, file includes, or deployment settings to that schema.
The deployment catalog is host-owned and has no accepted portable syntax yet.
Definition identity, service identity, revision, session, and run ID are distinct.
A content digest alone does not identify different host bindings or permissions.

One process may host multiple named services. Single-service hosting is the
same model with one entry, not another API. Requests select an explicit
`serviceId`; an unknown or unauthorized selection never falls back to a more
permissive service. Tenant identity comes from verified host context, not an
untrusted tenant header. A service ID grants no authority.

## Assembly And Reload

The following are acceptance obligations, not claims about current loaders:

1. Parse bounded UTF-8 input and validate schema, versions, effective limits,
   and capabilities without installation, model calls, or tool execution.
2. Preflight every required binding and extension plan before installation or
   activation. Plans are side-effect-free; artifact verification is host-owned.
3. Prepare a separate candidate assembly with explicit resource ownership.
4. Activate the candidate and publish it only after all required preparation
   succeeds. Activation must remain candidate-local until publication.
5. Atomically select the new revision for new runs. In-flight runs retain the
   old assembly; drain and release it when its users finish.

An invalid definition or missing required dependency must cause zero extension
installations and activations. Failure during preparation or activation requires
bounded cleanup of candidate-owned resources; preserve the primary error and
report cleanup failures separately. Do not promise rollback of arbitrary remote
effects or exactly-once installation. An extension that cannot support this
lifecycle is not eligible for automatic hot reload.

Bindings must not mutate an active assembly through a shared global registry.
Same-name tools may resolve to different instances in different assemblies.
Shared connection pools need concurrency-safe ownership; disposing one service
must not close another service's resources. Session, memory, checkpoint, cache,
and event namespaces require explicit tenant/service boundaries.

## Proposed HTTP Surface

These paths are design candidates, not supported endpoints or a frozen OpenAPI
document. A future isolated proposal must specify schemas, authentication,
status codes, state transitions, and fixtures before implementation claims.

| Endpoint | Proposed purpose |
| --- | --- |
| `GET /api/v1/capabilities` | Protocol/config/contract versions and authorized backend capabilities. |
| `GET /api/v1/services` | Discover services visible to the authenticated subject. |
| `GET /api/v1/services/{serviceId}` | Public service description, availability, and enabled capabilities. |
| `POST /api/v1/config/validate` | Pure bounded validation; never assemble, probe, or install. |
| `POST /api/v1/runs` | Submit input to an explicit authorized `serviceId`. |
| `GET /api/v1/runs/{runId}` | Read authorized status and retained result, including effective revision. |
| `GET /api/v1/runs/{runId}/events` | Bounded SSE projection when explicitly supported. |
| `POST /api/v1/runs/{runId}/cancel` | Request cooperative cancellation, not rollback of external effects. |

Execution requests cannot upload a replacement definition, select arbitrary
bindings, supply host credentials, or raise quotas. Configuration publication,
activation, and retirement belong to a separately authorized management plane;
remote code installation is outside the initial scope. Pure validation is not
permission to publish a configuration.

Backend capabilities and per-service enabled capabilities are different.
Unsupported mandatory capabilities reject before execution, never silently
degrade. Keep protocol, configuration, execution contract, package, and binding
versions separate; unknown versions reject rather than select a global latest.

Map existing execution errors and events explicitly, preserving shared wire
identities. Define service-only classifications in the service proposal rather
than editing frozen envelopes. Clients consume stable codes and structured
diagnostics, not native exception messages. Do not expose credentials, raw
provider responses, tool arguments, or private binding catalogs by default.

The protocol must specify admission, status transitions and terminal outcomes,
event ordering, cancellation races, retention, restart loss, and retry semantics.
A timeout or disconnect is not evidence that a side effect did not occur;
clients must not automatically resubmit effectful runs without an accepted
deduplication contract. SSE needs bounded buffers and explicit replay support
or an explicit no-replay limitation. Do not present buffered output as live
streaming or cancellation acceptance as completed cancellation.

## Hosting And Isolation

Apply process-wide, tenant, and service quotas together. Bound service count,
candidate revisions, queued/admitted runs, request bytes, body-read time, run
time, event buffers, output, and retained results. Limit file reads before
allocating the full file; a parser limit after an unbounded read is insufficient.
Slow bodies and event consumers must release resources within a deadline.

Authenticate and authorize every listing, submission, status, event, cancel,
and management request. Loopback is not an authentication boundary. Fail closed
on authentication or policy failure, and authorize model endpoint and credential
references through the host rather than trusting configuration hints.

Default to rejecting startup when a required service fails to load. Partial
availability requires an explicit host setting and visible per-service readiness.
A failed reload keeps the previous active revision. Readiness reports serving
capacity, not only that the process is alive.

In-process separation is not a process, memory, or privilege sandbox. Untrusted
extensions or stronger tenant isolation require separate processes, containers,
or deployments. An initial bounded in-memory run store must declare expiry and
loss on restart; persistence, recovery, distributed scheduling, and cross-language
run migration are not implied.

## Independent UI

The reusable UI should be a separate API-consumer project with its own license,
dependencies, build, release, and maintenance ownership. This design does not
create that project or select its name. Core packages and backend startup must
work without it; do not add a frontend build dependency to framework conformance.

Use one protocol client and capability-driven UI, not language-specific backend
branches. The minimal integration checks service selection, configuration
diagnostics, submission, events, results, cancellation, and revision display
against both Go and Python native backends. Cross-origin deployments require an
explicit CORS allowlist and reviewed authentication/CSRF behavior; provider keys
stay server-side, and event connections use an authentication-capable transport
without putting bearer tokens in URLs. Treat model/tool content as untrusted
display data, not executable HTML.

Product identity, approval workflows, durable business data, and administration
remain product-owned. A common UI client does not make product UIs equivalent
or turn PRAXO-CORE into a hosted control plane.

## Acceptance

The following design IDs are not active conformance symbols or completed gates.
Use one black-box HTTP test set and deterministic bindings for comparison; allow
different run IDs, timestamps, scheduling, and model wording.

| ID | Required evidence |
| --- | --- |
| CS-01 | Single- and multi-service hosts use the same requests; no unknown-service fallback. |
| CS-02 | Two configurations with same-name tools and different policies cannot cross-bind or widen authority. |
| CS-03 | Invalid/missing-dependency assembly installs and activates nothing; failed candidates are cleaned up. |
| CS-04 | Reload pins in-flight revisions; retirement of one service cannot break another. |
| CS-05 | Cross-tenant listing, status, events, cancellation, and management are denied. |
| CS-06 | Size/depth/non-finite input, slow clients, quotas, retention, and cleanup are bounded. |
| CS-07 | Go and Python execute native loops behind the same client without language-specific business logic. |
| CS-08 | Capability/version rejection, error mapping, SSE termination, and cancellation races match the proposal. |
| CS-09 | Isolated packaged consumers pass allow/deny and upgrade checks without checkout fallbacks. |
| CS-10 | Independent UI has safe rendering/authentication and no provider secrets or Core build dependency. |

Current examples establish neither these gates nor a production hosting claim.
See [Portable Configuration](portable-configuration.md),
[Architecture](architecture.md), and the
[existing HTTP tutorial](../guides/embedded-service-tutorial.md).
