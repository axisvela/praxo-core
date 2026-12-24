# Execution Contract 0.4.0 Candidate

**Status:** proposed, 2026-12-24. Active contract remains `0.3.0` until the atomic
activation commit updates `SPEC_VERSION` and catalog/release bindings.

The project owner selected full activation scope (governance, portable
configuration/MCP and governed delegation) with named consumer owner
**`praxo-core`** as the first-party framework runtime (`consumer.owner` and
`consumer.kind` in `contract.json`). This is a first-party owner selection, not
independent external adoption (`externalAdoptionStatus` stays `pending` and is not
an activation blocker). Declared-capability applicability is unchanged:
governance is claimed by Go, Python, TypeScript and Java; portable configuration
and governed delegation are claimed by Go and Python, and not claimed by
TypeScript and Java. Per-component `nativeAcceptance` and `artifactAcceptance` are
scoped by `claimedBy`/`notClaimedBy` and now record `complete` for the verified
native and packaged-artifact checks (including the 40-case `0.4.0` isolated config
manifest and 11 common governance vectors). Remaining `activation` gates are only
`versionIsolation` (applying the catalog flip), `releaseBindings` (binding new
release tags) and `migrationReview` (reviewing the final activation diff).
This candidate includes approval integrity and final reauthorization, portable
configuration with host-bound MCP declarations, and governed delegation with
scope narrowing, shared budgets and immutable depth. Inclusion is a scope
decision, not runtime acceptance, publication or activation.

The machine-readable scope is [contract.json](contract.json). No release tag
is bound to `0.4.0`. Native APIs remain idiomatic; no new Go public API is
authorized merely to match a configuration field.

## Applicability

The active `0.3.0` requirements remain the baseline. Approval integrity and final
reauthorization apply to every implementation claiming governed tool execution.
Portable configuration and governed delegation are declared capabilities: when
claimed, all their requirements apply. An unavailable required capability MUST
reject before activation, model access or effects, never silently fall back to
a permissive constructor, bridge or ungoverned runner. Unsupported is not pass.

`praxo.config/v1` is the definition format version; `0.4.0` is the execution
contract version. Neither is a package version. The MCP declaration is host-bound
configuration, not a replacement for MCP protocol conformance or live transport
verification. Configurable services, common HTTP APIs, UI, durable distributed
budgets, exactly-once effects and token/currency accounting are outside scope.

## Approval And Final Authorization

| ID | Candidate requirement |
| --- | --- |
| GOV4-01 | The final tool target and arguments MUST be privately snapshotted, scope-checked and authorized after preparation; edits cannot reuse authorization for a different operation. |
| GOV4-02 | Approval callback mutation MUST either fail closed with `AGENT_APPROVAL_DENIED` and zero effects, or execute only the original approved snapshot once. Explicit HITL edit decisions remain a distinct, reauthorized path. |
| GOV4-03 | Unmodified approval executes once; rejection executes zero times. History, result IDs and observed execution MUST refer to the same final call. |

Use [governance/v1.json](../governance/v1.json). Its five common vectors are
mandatory. The Go `on-tool-call` vector is required only when that seam is
declared; immutable implementations provide owned-snapshot evidence rather than
skipping common approval integrity. Native coverage must also test nested
mutation, tool-name changes, policy errors and history consistency.

## Portable Configuration And MCP

| ID | Candidate requirement |
| --- | --- |
| CONFIG4-01 | Parse one bounded UTF-8 JSON object; reject duplicate keys, unknown fields, non-finite numbers including nested extension values, invalid integer ranges and undeclared mandatory capabilities before effects. |
| CONFIG4-02 | The requested contract MUST match the exact installed release binding. Bind real model/policy/tool instances through a trusted host; no automatic version downgrade or source-checkout fallback. |
| CONFIG4-03 | Explicit policy and tool scope MUST retain `0.3.0` governance. All-registered snapshots only this definition's declared tools and identities; later registration or same-name replacement cannot widen them. |
| CONFIG4-04 | Preflight every required dependency and extension plan before activation. A failed preparation cannot publish a partial assembly; bounded cleanup preserves the primary error. Runs pin the effective revision and resource ownership. |
| MCP4-01 | MCP declarations carry only IDs, `host-bound` transport, requiredness, capability names and binding IDs; no inline command, URL, headers or secrets. Requiredness defaults to true. |
| MCP4-02 | Required unresolved, mismatched or unsupported bindings MUST reject before activation. Only an absent optional binding may be skipped, with an explicit skip record; a present mismatched binding MUST reject even if optional. |
| MCP4-03 | Resolve all required MCP bindings before opening transports. Declaring a server does not grant tool authority: discovered tools still require explicit binding, frozen scope, policy and approval. Close candidate-owned transports on preparation failure and teardown with bounded cleanup. |

Schema and parser fixtures remain at [portable-config](../portable-config/README.md).
Their existing `0.3.0` documents are experimental historical fixtures, not release
bindings or `0.4.0` acceptance. Activation requires version-isolated `0.4.0`
fixtures and native assembly/runtime tests. The strict-numeric and MCP fixture
manifests are included in the candidate, not optional omissions for a loader
claiming the complete `0.4.0` portable configuration capability.

Go now replays all eight configuration cases through native assembly and consumes
the strict-numeric manifest through the candidate loader. Its internal MCP
planner resolves metadata without opening transports. Candidate-owned leases
open only after dependency and extension-plan preflight; borrowed host resources
are not closed. Owned resources, including partial or late opens, get one cleanup
attempt. Cleanup waiting is bounded; errors and unresolved cleanup remain
observable without replacing the primary preparation failure.

The isolated `language/go/tests/portable-config/lifecycle` module combines the
candidate with the existing optional MCP adapter. Real stdio and loopback HTTP
transports against shared fake servers cover allow/deny, process/session cleanup
and rollback after later extension activation failure. These are local source
checks, not hosted CI, independent adoption or final-package acceptance.
`CONFIG_CLEANUP_FAILED` and `CONFIG_CLEANUP_INCOMPLETE` are provisional internal
candidate diagnostics, not additions to the active wire error catalog.

## Python Second-Implementation Cross-Check

Python now provides private, underscore-prefixed candidate modules:
`_portable_candidate.py` (native `load_candidate` over real `Agent`) and
`_delegation_candidate.py` (bounded worker queue and shared ledger over real
`Agent.run`). They are not exported in public API snapshots. Public
`portable_config.load_with_report` and `SubagentManager` remain unchanged.

Both Python candidates execute native replays of the shared scenarios: all eight
configuration cases, the strict-numeric manifest, and all 17 delegation traces.
`python -m scripts.validation.run_spec04_crosscheck` compares actual outputs from
the specification model, Go native boundaries and Python native boundaries;
on 2026-12-24 local runs it reported `status: matched` for all 17 delegation
traces and all 8 configuration cases. CI instead runs each language's native tests
in its own language/core workflow and `test_spec04` in `docs.yml`, preserving the
repository rule against single-SDK changes launching cross-SDK runtime jobs.

Cross-checking also exposed the same MCP identifier grammar bug in Go and Python
loaders (both applied the stricter extension ID pattern instead of the published
schema pattern); both are corrected with regression tests while extension ID
validation stays unchanged. Python tests also cover real stdio and loopback HTTP
fake MCP transports with the existing Python MCP client/transport.

This is two-implementation source evidence, not complete `0.4.0` capability
acceptance. Installed-artifact acceptance, public API/parity decisions, runner
inventories, wire error mappings, versioned `0.4.0` schema fixture sets and
release bindings remain pending.

These rules include intentional migration: existing experimental loaders may
skip a present optional MCP binding when its identity/capabilities mismatch, and
some do not implement strict nested numeric checks. Those paths do not satisfy
MCP4-02/CONFIG4-01. Keep their old evidence version-scoped; add candidate native
regressions rather than declaring existing `0.3.0` artifacts to support `0.4.0`.

## Governed Delegation

| ID | Candidate requirement |
| --- | --- |
| DELEG4-01 | Child tools MUST be a subset of the parent's delegable frozen scope and host ceiling. Reject widening rather than silently granting it. Empty scope is valid; later registration cannot widen an existing child. |
| DELEG4-02 | Every inherited parent policy remains mandatory; child policy can add restrictions but cannot replace, disable or turn a parent denial/error into allow. Reauthorize final child operations after edits. |
| DELEG4-03 | A root-owned ledger atomically accounts for `childRuns`, `modelCalls` and `toolCalls` across every sibling and descendant. Limits are explicit non-negative integers; omitted, boolean, fractional, negative and overflow values reject. No child gets a copied or replenished ledger. |
| DELEG4-04 | Admit a child before queuing it and debit `childRuns` once. Reserve a model/tool call before dispatch and debit once when dispatch starts. A canceled pre-dispatch reservation may be released; a started operation, failed request or unknown-effect timeout MUST NOT refund its debit. |
| DELEG4-05 | Root depth is 0 and root `maxDepth` is immutable. Derive child depth as parent depth plus one from trusted context; reject depth overflow, unknown parent or any attempted depth/ledger/limit reset before child/model/tool effects. |
| DELEG4-06 | Queued cancellation prevents runner entry and effects. In-flight cancellation propagates without claiming remote rollback. Batch admission cannot oversubscribe the ledger, and one child's failure cannot reset sibling accounting. |

This specification selects budget units, charging boundaries and depth semantics;
it does not establish a native implementation. A concurrency-safe native ledger,
trusted parent context, final authorization and installed-artifact tests remain
mandatory. The [delegation traces](delegation.json) run against a specification
model and Go's internal native admission/reservation/dispatch boundaries.
Native replay holds the worker queue paused; it does not pretend that each
trace runs a complete Agent loop. Separate Go tests exercise real queued Agent
runs, concurrent admission/calls, cancellation and final authorization. Neither
sequential replay nor a local race-detector pass is complete artifact acceptance.

The internal Go candidate includes a bounded worker queue using the existing
`SubagentRunner` interface. Child admission precedes queue publication, and a
private parent handle pins the inherited node rather than accepting a parent
identity from JSON. Its internal input envelope rejects duplicate keys, omitted
limits, invalid portable integers and child attempts to replace root controls.
That envelope is not a new shared wire contract or public Go API. The generic
public `SubagentManager` remains unchanged. Complete capability acceptance,
cross-implementation and final-artifact gates remain pending.

`childRuns` is a cumulative admission limit, not a max-parallel setting. Each
successful admission stays charged even if canceled before execution, so repeated
launch/cancel cannot replenish capacity. Ancestor restrictions remain applicable
through the full descendant chain. No request-controlled `allowNoPolicy`, tool
registry, budget or depth field can replace trusted parent state.

## Compatibility And Activation

1. Review observable behavior, validation and wire/error mappings separately.
   Existing approval codes remain unchanged. Delegation model decisions in the
   fixture are not new public error codes; error-catalog mappings remain pending.
2. Preserve immutable tags and exact old release bindings. Freeze/isolate the
   supported `0.3.0` wire and vector suite before activating `0.4.0`.
3. Coordinate runner inventories and capability declarations. Go, Python,
   TypeScript and Java must pass shared governance through real Agent paths.
   Claimed config/delegation capabilities need their complete native protocols.
4. Review API/parity, previous-release migration, minimum runtimes and final
   candidate artifacts. Retrieve published payloads and accept them separately.
5. Update the contract catalog, `SPEC_VERSION`, release bindings, migration docs
   and bilingual status together only after the applicable gates pass.

### Activation Preparation Artifacts (Still Pending)

`contract.json` `preparation` lists version-scoped `0.3.0` snapshots already
staged in the repository (`spec/vectors-0.3.0`, `spec/wire-0.3.0`,
`spec/execution-0.3.0`). While `0.3.0` is active they are checked byte-for-byte
against the active directories by `scripts.checks.check_contract_isolation`.
The `0.3.0` catalog entry now declares `"execution": "execution"`. The tested
`plan_catalog_activation` helper produces the atomic catalog transition where
`0.3.0` becomes `supported` pointing only at its three frozen directories and
`0.4.0` becomes `active` on `vectors`/`wire`/`execution`; activation must apply
it together with `SPEC_VERSION`, runner inventories and release coordination.

The [error mapping decision](errors.json) is now complete with **zero new wire
codes and zero `operations` vocabulary changes** (`activation.errorMappings` is
`complete`). Pre-run launch admission denials (`childRuns` budget exhaustion and
launch scope widening) map to `AGENT_INVALID_OPTIONS` (`run.validate`), because
they occur before run admission; runtime `tool.invoke` scope denial keeps
`AGENT_TOOL_NOT_ALLOWED` and runtime model/tool call limits keep
`AGENT_MODEL_CALL_LIMIT`/`AGENT_TOOL_CALL_LIMIT`. `reservation-denied` is an
internal-only precondition (`wireExposure: false`); `CONFIG_*` cleanup codes stay
non-wire assembly diagnostics. Every referenced code, category and operation is
machine-checked against active `spec/execution/errors.json`.

The [migration and capability claim plan](migration.json) is staged
(`migrationReview` and `releaseBindings` remain `pending` until public entry
points and artifact acceptance exist). Its invariants forbid rebinding existing
tags, forbid changing existing `implementation-bindings.json` entries at
activation, and require rejecting unsupported mandatory capabilities while
never forcing optional capabilities on implementations that do not claim them.
Go and Python target `0.4.0` governance plus their current partial private
config/delegation capabilities; TypeScript and Java target `0.4.0` governance
with optional config/delegation explicitly `not-claimed` until native protocols
are implemented.

Review inputs that remain `pending`:
- [Runner inventory](runners.json): accounts for all 43 release bindings (30
  native `0.3.0` verified locally, 1 MATLAB native not run, 7 `0.2.0` bridge/sample
  passed, 5 shared-runtime samples not run locally). Every entry stays
  `keep-bound-until-upgraded`; shared-runtime samples are not independent
  implementations.

Do not require an external consumer to approve a security fix. A named consumer
is still required before expanding framework delegation APIs; scope selection
does not invent one. Independent reproduction and continued use are separate
adoption milestones, not implied by maintainer fixtures.
