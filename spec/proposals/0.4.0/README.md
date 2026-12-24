# Execution Contract 0.4.0 (Activated)

**Status:** active, 2026-12-24. `spec/SPEC_VERSION` is `0.4.0`. The previous
`0.3.0` contract is `supported` and resolves only to its frozen `vectors-0.3.0`,
`wire-0.3.0` and `execution-0.3.0` directories.

The project owner selected full activation scope (governance, portable
configuration/MCP and governed delegation) with named consumer owner
**`praxo-core`** as the first-party framework runtime (`consumer.owner` and
`consumer.kind` in `contract.json`). This is a first-party owner selection, not
independent external adoption (`externalAdoptionStatus` stays `pending` and is not
an activation blocker). At activation, governance was claimed by Go, Python,
TypeScript and Java through supported public Agent entry points; portable
configuration and governed delegation were claimed in `0.4.0` for Go and Python
and not claimed by TypeScript and Java. The batch-2 expansion adds Rust, C#, C,
PHP, Ruby and Lua as public native claimants for all three components while
TypeScript and Java remain not claimed for portable configuration and governed
delegation.

This contract includes approval integrity and final reauthorization, portable
configuration with host-bound MCP declarations, and governed delegation with
scope narrowing, shared budgets and immutable depth.

The machine-readable scope is [contract.json](contract.json), and all five
`activation` gates (`versionIsolation`, `runnerInventories`, `errorMappings`,
`releaseBindings`, `migrationReview`) record `complete`. Public external release
claims of the four `0.4.0`-bound source tags are limited to governance; Go and
Python portable configuration and governed delegation remain non-public external
SDK surface consumed by first-party `praxo-core` through `internal/praxohost` and
`praxo/_candidate_host.py` (see `migration.json` `publicSurfaceGate` and
`releaseClaims`). Public Go `pkg/...` APIs, public `SubagentManager` and legacy
`0.3.0` config loaders are not widened.

### Batch-2 Expansion (Rust, C#, C, PHP, Ruby, Lua)

The batch-2 expansion adds six planned source release tags to the `0.4.0`
release group: `rust/v0.26.0`, `csharp/v0.24.0`, `c/v0.29.0`, `php/v0.26.0`,
`ruby/v0.25.0` and `lua/v0.22.0` (rock `0.22.0-1`). Each implementation moves
to `SPEC_VERSION` `0.4.0` and exposes public native entry points for governance,
portable configuration/MCP and governed delegation, with native and packaged
artifact acceptance. Their planned release tags claim all three capabilities in
`publicReleaseClaims` and `firstPartyPraxoCoreClaims`; `runners.json` now covers
53 `(language, releaseTag)` bindings while every pre-existing binding remains
unchanged. The six tags are planned in source only: this expansion creates no
git tags and publishes no packages, and each language's recorded
`published_version` stays at its previously published version. TypeScript and
Java remain not claimed for portable configuration and governed delegation.

## Applicability

Approval integrity and final reauthorization apply to every implementation
claiming governed tool execution. Portable configuration and governed delegation
are declared capabilities: when claimed, all their requirements apply. An
unavailable required capability MUST reject before activation, model access or
effects, never silently fall back to a permissive constructor, bridge or ungoverned
runner. Unsupported is not pass.

`praxo.config/v1` is the definition format version; `0.4.0` is the execution
contract version. Neither is a package version. The MCP declaration is host-bound
configuration, not a replacement for MCP protocol conformance or live transport
verification. Configurable services, common HTTP APIs, UI, durable distributed
budgets, exactly-once effects and token/currency accounting are outside scope.

## Approval And Final Authorization

| ID | Requirement |
| --- | --- |
| GOV4-01 | The final tool target and arguments MUST be privately snapshotted, scope-checked and authorized after preparation; edits cannot reuse authorization for a different operation. |
| GOV4-02 | Approval callback mutation MUST either fail closed with `AGENT_APPROVAL_DENIED` and zero effects, or execute only the original approved snapshot once. Explicit HITL edit decisions remain a distinct, reauthorized path. |
| GOV4-03 | Unmodified approval executes once; rejection executes zero times. History, result IDs and observed execution MUST refer to the same final call. |

Use [governance/v1.json](../governance/v1.json). Its **11 common vectors** are
mandatory and pass on real Agent paths in Go, Python, TypeScript and Java (and from
packaged module zip, wheel, npm tarball and JAR), plus Rust, C#, C, PHP, Ruby and
Lua (native tests and packaged artifacts). The Go `on-tool-call` seam vector
runs only on Go, which declares that seam; other languages explicitly skip that
seam rather than counting it as a pass. Native coverage includes nested mutation,
tool-name changes, policy backend errors and final history/result consistency.

## Portable Configuration And MCP

| ID | Requirement |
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
bindings or `0.4.0` acceptance. `0.4.0` uses the version-isolated
[config-manifest.json](config-manifest.json) (40 cases drawn from the portable-config
manifests with `"contractVersion": "0.4.0"`, plus strict-numeric and MCP cases), which
Go and Python consume natively and from packaged artifacts (and the batch-2 six
consume natively and from packaged artifacts), alongside the eight shared
configuration scenarios.

Go replays all eight configuration cases and all 40 `0.4.0` manifest cases through
native assembly (`AssembleCandidateWithReport` in `internal/portableconfig`), and
Python does the same through `praxo._portable_candidate`. The legacy
`load_with_report` loaders in both languages still accept only `0.3.0` and reject
`0.4.0`, so no caller can silently downgrade. Candidate-owned leases open only
after dependency and extension-plan preflight; borrowed host resources are not
closed, and cleanup waiting is bounded without replacing the primary preparation
error. The isolated `language/go/tests/portable-config/lifecycle` module and Python
native tests run real MCP stdio and loopback HTTP fake servers for allow/deny,
process/session cleanup and rollback after later extension activation failure.

## Python Second-Implementation Cross-Check

Python provides private, underscore-prefixed candidate modules:
`_portable_candidate.py` (`load_candidate` over real `Agent`) and
`_delegation_candidate.py` (bounded worker queue and shared ledger over real
`Agent.run`). They are not exported in public API snapshots. Public
`portable_config.load_with_report` and `SubagentManager` remain unchanged.

Both Python candidates execute native replays of the shared scenarios: all eight
configuration cases, the strict-numeric manifest, the 40-case `0.4.0` config
manifest, and all 17 delegation traces, plus first-party composition through
`praxo/_candidate_host.py`. `python -m scripts.validation.run_spec04_crosscheck`
compares actual outputs from the specification model, Go native boundaries and
Python native boundaries; on 2026-12-24 local runs it reported `status: matched`
for all 17 delegation traces and all 8 configuration cases. CI runs each language's
native tests in its own workflow and `test_spec04` in `docs.yml`, preserving the
repository rule against single-SDK changes launching cross-SDK runtime jobs.

Cross-checking exposed and fixed the same MCP identifier grammar bug in Go and
Python loaders (both applied the stricter extension ID pattern instead of the
published schema pattern) with regression tests, while extension ID validation
stays unchanged.

These rules include intentional migration: experimental loaders that skip a
present optional MCP binding when its identity/capabilities mismatch, or omit
strict nested numeric checks, do not satisfy MCP4-02/CONFIG4-01. Their old evidence
stays version-scoped (`0.3.0`) and is never relabeled `0.4.0`.

## Governed Delegation

| ID | Requirement |
| --- | --- |
| DELEG4-01 | Child tools MUST be a subset of the parent's delegable frozen scope and host ceiling. Reject widening rather than silently granting it. Empty scope is valid; later registration cannot widen an existing child. |
| DELEG4-02 | Every inherited parent policy remains mandatory; child policy can add restrictions but cannot replace, disable or turn a parent denial/error into allow. Reauthorize final child operations after edits. |
| DELEG4-03 | A root-owned ledger atomically accounts for `childRuns`, `modelCalls` and `toolCalls` across every sibling and descendant. Limits are explicit non-negative integers; omitted, boolean, fractional, negative and overflow values reject. No child gets a copied or replenished ledger. |
| DELEG4-04 | Admit a child before queuing it and debit `childRuns` once. Reserve a model/tool call before dispatch and debit once when dispatch starts. A canceled pre-dispatch reservation may be released; a started operation, failed request or unknown-effect timeout MUST NOT refund its debit. |
| DELEG4-05 | Root depth is 0 and root `maxDepth` is immutable. Derive child depth as parent depth plus one from trusted context; reject depth overflow, unknown parent or any attempted depth/ledger/limit reset before child/model/tool effects. |
| DELEG4-06 | Queued cancellation prevents runner entry and effects. In-flight cancellation propagates without claiming remote rollback. Batch admission cannot oversubscribe the ledger, and one child's failure cannot reset sibling accounting. |

This specification selects budget units, charging boundaries and depth semantics.
Both Go (`internal/governeddelegation`) and Python (`praxo._delegation_candidate`)
implement it over real Agent runs with a concurrency-safe root ledger and trusted
parent context, verified by 17 native trace replays, real queued/concurrent Agent
tests, cancellation tests and packaged-artifact tests from module zip and wheel.
Native replay holds the worker queue paused; real queued Agent runs and concurrency
are exercised separately.

The internal Go candidate uses the existing `SubagentRunner` interface. Child
admission precedes queue publication, and a private parent handle pins the
inherited node rather than accepting a parent identity from JSON. Its internal
input envelope rejects duplicate keys, omitted limits, invalid portable integers
and child attempts to replace root controls. That envelope is not a new shared wire
contract or public Go API. The generic public `SubagentManager` remains unchanged.

`childRuns` is a cumulative admission limit, not a max-parallel setting. Each
successful admission stays charged even if canceled before execution, so repeated
launch/cancel cannot replenish capacity. Ancestor restrictions remain applicable
through the full descendant chain. No request-controlled `allowNoPolicy`, tool
registry, budget or depth field can replace trusted parent state.

## Compatibility And Activation Record

1. Observable behavior, validation and wire/error mappings were reviewed
   separately. Existing approval codes remain unchanged; no new wire error code or
   `operations` vocabulary entry was added.
2. Immutable tags and exact old release bindings are preserved. Every pre-existing
   `implementation-bindings.json` group is byte-for-byte unchanged: `0.3.0` tags
   (including `go/v2.23.0`, `python/v0.25.0`, `typescript/v0.25.0`, `java/v0.25.0`)
   remain bound to `0.3.0` and resolve to frozen `vectors-0.3.0`.
3. Runner inventories and capability declarations were coordinated at activation
   across 47 `(language, releaseTag)` bindings: the 43 pre-existing entries plus
   four new source tags (`go/v2.24.0`, `python/v0.26.0`, `typescript/v0.26.0`,
   `java/v0.26.0`) appended in a new `0.4.0` releaseGroup. The batch-2 expansion
   appends the six planned tags described above, for 53 bindings total. Local regression before activation
   passed 30/31 native `0.3.0` bindings (MATLAB native not installed) and 7/12
   `0.2.0` bindings (5 shared-runtime JVM/OpenCL samples not run locally).
4. API snapshots were regenerated for Go `2.24.0`, Python `0.26.0`, TypeScript
   `0.26.0` and Java `0.26.0` with `SPEC_VERSION` `0.4.0`. The activation change
   itself **does not create git release tags or publish packages**: creating and
   pushing `go/v2.24.0`, `python/v0.26.0`, `typescript/v0.26.0` and `java/v0.26.0`
   (which runs release verification and registry publication workflows) and tagging
   `spec/v0.4.0` on the activation merge commit are follow-up release steps.

### Version Isolation And Error Mapping (Applied)

`plan_catalog_activation` was applied to `contract-versions.json` together with
`spec/SPEC_VERSION` (`0.4.0`): `0.4.0` is `active` on `vectors`/`wire`/`execution`
and `0.3.0` is `supported` on `vectors-0.3.0`/`wire-0.3.0`/`execution-0.3.0`.
`scripts.checks.check_contract_isolation` enforces that a `supported` `0.3.0`
resolves only to those frozen directories and that active vector `specVersion`
fields match `0.4.0`.

The [error mapping decision](errors.json) is complete with **zero new wire codes
and zero `operations` vocabulary changes** (`activation.errorMappings` is
`complete`). Pre-run launch admission denials (`childRuns` budget exhaustion and
launch scope widening) map to `AGENT_INVALID_OPTIONS` (`run.validate`), because
they occur before run admission; runtime `tool.invoke` scope denial keeps
`AGENT_TOOL_NOT_ALLOWED` and runtime model/tool call limits keep
`AGENT_MODEL_CALL_LIMIT`/`AGENT_TOOL_CALL_LIMIT`. `reservation-denied` is an
internal-only precondition (`wireExposure: false`); `CONFIG_*` cleanup codes stay
non-wire assembly diagnostics. Every referenced code, category and operation is
machine-checked against active `spec/execution/errors.json`.

The [migration and capability claim review](migration.json) is complete
(`migrationReview` is `complete`). Its invariants forbid rebinding existing tags,
forbid changing existing `implementation-bindings.json` entries at activation, and
require rejecting unsupported mandatory capabilities while never forcing optional
capabilities on implementations that do not claim them. External public release
claims for all four `0.4.0` release tags are governance-only (supported public Agent
APIs); first-party `praxo-core` consumes governance in Go, Python, TypeScript and
Java, plus portable configuration and governed delegation in Go and Python through
`praxohost` / `_candidate_host.py`. TypeScript and Java do not claim config or
delegation and reject unsupported required capabilities rather than downgrading.
The batch-2 six (`rust/v0.26.0`, `csharp/v0.24.0`, `c/v0.29.0`, `php/v0.26.0`,
`ruby/v0.25.0`, `lua/v0.22.0`) claim governance, portable configuration and
governed delegation through supported public native entry points, verified
natively and from packaged artifacts; their tag bindings are planned in source
only and not created or published by this expansion.

Do not require an external consumer to approve a security fix or scoped contract
activation. Independent external adoption and hosted real-model acceptance remain
separate milestones (`externalAdoptionStatus: "pending"`), not implied by the
first-party `praxo-core` owner selection.
