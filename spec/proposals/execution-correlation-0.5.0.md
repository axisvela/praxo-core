# Execution Correlation Profile — Proposal Only

**Status: proposed design input; not active, supported, frozen or implemented by
this document. Target: a future independent contract activation, candidate
`0.5.0`, with no runtime fixtures yet.**

`SPEC_VERSION`, `contract-versions.json`, language bindings and parity claims
remain unchanged until activation review. This proposal authorizes no wire/API
addition, package release, tag or product integration. Product mapping remains
with each product's canonical contract. This document owns the transport-neutral
Core execution meanings only.

## 1. Authority and identity

Core consumes trusted host inputs; it does not issue identity or approvals:

```text
Trusted host boundary (verified identity, scope and optional references)
  -> new run or resumed run (owned execution identity)
    -> logical action + revision (authorization subject to final check)
      -> attempt (one real dispatch starts)
        -> decision/human/effect refs owned by respective authorities
          -> optional observation links (trace/span identities and delivery)
```

The model owns no trusted correlation/identity input. The host derives and
supplies a snapshot; Core validates and freezes it per run. A caller-supplied
external reference is retained as an external claim, not promoted to trusted
parent, verified principal or effect acknowledgement.

Proposed conceptual fields (wire names and Go/Python/TS/Java API shapes are not
yet approved):

| Concept | Proposed meaning and lifetime |
| --- | --- |
| `scopeRef` | Host-opaque trusted isolation scope; no mandatory `tenantId`, namespace transfer or universal cross-product join |
| `correlationRef` | Optional opaque host-assigned association with source/version, within scope; not an execution ID or causal proof |
| `sessionRef` | Optional trusted association with an existing session; a session may contain sequential/concurrent runs |
| `processRef` | Optional external durable work/process reference; identity and lifecycle remain external |
| `runId` | Stable logical execution identifier, generated once when a run is admitted; distinct from session and trace |
| `rootRunId` | Top run identity in an explicitly bounded local spawn tree; never inferred from an external caller or an external process ref |
| `parentRunId` | Immediate trusted spawner; absent for a root. Other relations (resume, retry, compensation) need typed references, not a false parent |
| `actionId` | One logical model/tool operation; binds revisions/authorization attempts without treating changed target/arguments as already authorized |
| `revisionRef` | Immutable digest/reference of the effective operation snapshot used for concern-specific checks; hidden/payload data is not exported to telemetry |
| `attemptId` | Generated for one actual dispatch, including retries after unknown outcomes. Only one attempt per dispatch; no guarantee of at-most-once effect |
| `eventId` | Producer-generated stable identity for one durable fact, separate from transport delivery ID; absent in current volatile events |
| `checkpointRef` | Owning store/version reference used to restore new execution; not active span/controller or live credential storage |

References include a source/type/opaque identifier and only applicable version
information. Do not collapse policy decision, human decision, approval and grant
into an untyped `decisionId`, or authorization evaluation/binding with an
attempt. `runId`, `eventId` and `attemptId` must be generated without relying on
process-local clocks for global uniqueness; a complete UUID/ULID-like generator
choice is left for implementation review, with format/permission validation at
the boundary and safe fallback to host-supplied references for legacy events.

*Adoption question:* a source with a legacy session-only event can use a new
run-scoped sink adapter rather than retroactively making old event IDs unique.
No silent reinterpretation of a session, external correlation or trace as run.

## 2. Explicit context, language state and conflicts

- A typed, read-only snapshot passed through Core boundaries is authoritative.
  Go `context.Context`, Python `ContextVar`, TS `AsyncLocalStorage` or language
  equivalents may carry that snapshot for wiring; storage medium does not make
  mutable metadata trusted. No new arbitrary caller-set identity field.
- A host can pass an explicit source object at an exported API boundary. The
  object is copied; errors during lookup, missing fields and malformed values
  reject or become unverified references with no inherited privilege.
- If an explicit context and an ambient snapshot disagree on identity, reject
  the conflict before dispatch. Do not silently prefer ambient. An outbound
  transport with only observational context may keep both as separate links.
- Async tasks inherit by value/snapshot. Do not share cancellation objects,
  mutable maps, active spans or credentials across runs. A forked session may
  carry history but must not silently carry another run's trusted scope.
- Core events project the snapshot only through allowlisted fields. Old
  `runId`/`sessionId` JSON stays compatible during migration. A nested context
  or top-level new object is introduced only via versioned design; unknown
  fields on existing artifacts cannot be assumed safe by all consumers.
- Discovery via language idioms (e.g. an accessor from the current scope) can
  reduce parameter churn. It must be read-only, check its source and not expose
  a setter allowing a tool to invent rootRunId/scope.

## 3. Transition, retry and result rules

| Situation | Required behavior |
| --- | --- |
| New top-level admission | New run/root; model/caller cannot pick them |
| Trusted synchronous/spawned execution | New run, parent=the dispatching run, root inherited; external correlation/process refs may carry over |
| Retry a logical action | Same action; new attempt. Retry permission requires explicit effect evidence, not an ID match |
| Resume/retry a whole run | New run, linked to prior checkpoint/run with a typed relation; do not overwrite historical facts |
| Human request to cancel | Request identity/status from destination, separate from runtime exit and effect certainty |
| A cancellation ignored or work still active | Do not commit completed/canceled prematurely; explicit incomplete/unknown state rather than false confirmation |
| Dependency/late success after cancellation request | Preserve terminal state; do not publish late output as success or infer prior effect rollback |
| A provided trace exists/absent | Add/omit observation link only. Policy, budget, idempotency and audit retention do not depend on sampling or collector availability |

Attempts remain distinct even if an implementation reuses a single outbound
HTTP request. A retry after an ambiguous result is another attempt; effect
authority deduplicates by its own operation/idempotency identity. Do not
promote an ID to a capability by expecting consumers to enforce uniqueness.

Cancellation settlement cannot require an optional cooperative runner to
accept cancellation for its terminal commit; record the request and the real
observed local exit separately. Runtime termination is not evidence remote
effects were stopped, rolled back, or never started.

## 4. Observation mapping, compatibility and security

- Observation is optional. No Core identity/authorization or event/sink
  durability depends on an OTel SDK/exporter. Spans, if present, cover real
  run/action/attempt lifetimes; propagation uses standard W3C trace context and
  explicit links for fan-in/async continuation. A business correlation may
  span multiple traces and long-lived waits.
- Standard trace/span identity is never a domain runId/actionId or authorization
  reference. Inbound trace headers require validate/trust policy; attempt-bound
  flags/sampling do not authorize new work or alter internal cancellation.
- Default telemetry export excludes trusted scope/identity labels, prompts,
  arguments, outputs, credentials, grants and evidence bodies unless an
  explicit policy permits a bounded projection. Variable IDs enter traces/logs
  only under configured privacy policy; do not enter metric labels (OBS-01).
- Existing per-event OTel adapters are event projections, not truthful
  end-to-end latency. Replacing/adding lifecycle instrumentation requires a
  distinct explicit mode/version and account for old+new trace population;
  no duplicate completion metrics or silent semantic change of old spans.
- Queue/outbox storage serializes only permitted, bounded, versioned
  correlation/observation context. Restoring execution never restores an ended
  span, active cancellation signal or replayable credential. Trust is rechecked
  at the external authority on each dispatch/resume where required.
- World-state evidence remains with ONTOVELA; identities/approvals/effects with
  their products; this profile maps references only. Success, execution result,
  effect certainty and world-status observation are independent axes.

## 5. Activation gates and impact (not yet met)

1. Freeze names/format/limits for the minimal execution and reference objects
   in a versioned profile. Decide timestamp/version, maximum lengths/counts,
   error categories and unknown-version behavior; do not use an open map for
   trusted identity.
2. Add protocol-neutral correlation acceptance vectors focused on Core plus
   explicit product mapping vectors with local fakes first. A product's own
   schema/version can map later; product-specific world, registry, identity and
   authorization facts remain domain references. Cross-product/real-OTLP
   scenarios are separate evidence, not fulfilled here.
3. Version review before activation: possible Go v3/module path and new API,
   Python/TS minor breaking migration or compatibility accessor, Java records
   are immutable so constructors/method overloads need an explicit migration,
   event JSON/wire additions and SDK snapshots/parity. Do not edit frozen 0.4.0
   or publish/tag under old versions. Activation/package releases need explicit
   approval, not implied by this proposal or the earlier safety fix rounds.
4. Public context contract must cover actual boundary ownership and failure
   paths before broad migration: authorize, middleware, HITL, model/tool,
   events, checkpoint/resume, delegation. Do not label a single runId field or
   tracing header as full COR acceptance.
5. The lifecycle changes for TS/Python delegation are local safety corrections
   with migration guidance documented separately; this profile makes no claim
   that all 31 implementations or current released packages have those changes.

## References

- [Active execution requirements](../execution/requirements.md)
- [Contract versioning rules](../README.md)
- [Core design inputs](../../docs/reference/contract-evolution.md)
- [Delegation and retrieval seams](../../docs/reference/delegation-and-retrieval.md)
- Product-specific authority and mapping are owned by each product's canonical
  contract; this proposal does not embed product internals or credentials.
