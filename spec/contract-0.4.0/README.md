# Execution Contract 0.4.0 Component Requirements (Active)

**Status:** active, 2026-12-24 (activated); component fixture directory promoted from
the former `spec/proposals/` directory on 2026-12-25. `spec/SPEC_VERSION` is `0.4.0`. The previous
`0.3.0` contract is `supported` and resolves only to frozen `vectors-0.3.0`,
`wire-0.3.0` and `execution-0.3.0`.

This directory holds the active, machine-bound normative component specifications
and fixtures for `0.4.0`, referenced by `spec/contract-versions.json` under the
`0.4.0` entry's `"components": "contract-0.4.0"` field:

- [governance.json](governance.json): active approval-integrity fixture. The 11
  `scope: common` vectors are mandatory on supported public Agent paths for every
  `0.4.0` claimant. The single `scope: seam` `on-tool-call` vector applies only
  to Go, which declares that seam; other implementations explicitly skip it with a
  reason and never count it as a pass. `negativeCases` records reference trust
  negatives and delegation cases covered by the governed-delegation component.
- [configuration.json](configuration.json) and [config-manifest.json](config-manifest.json):
  active configuration and MCP fixtures (8 scenarios and 40 isolated manifest cases).
  Schema and parser inputs are in [../portable-config/](../portable-config/README.md).
- [delegation.json](delegation.json): active governed-delegation fixture (17 traces
  plus root budget and parent settings).

Machine scope, migration review, activation gates and expansion records remain in
[`spec/release-records/0.4.0/`](../../spec/release-records/0.4.0/README.md) as historical
governance and activation records; those files are not runtime vector directories.

## Applicability And Scope

Approval integrity and final reauthorization apply to every implementation
claiming `0.4.0` governed tool execution. Portable configuration and governed
delegation are declared capabilities: when claimed, all their requirements apply.
An unavailable required capability MUST reject before activation, model access or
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

Use [governance.json](governance.json). Common vectors run on real Agent paths and
from packaged artifacts for each public release claimant. Go's first-party host
and Python's underscore-prefixed host are first-party composition entry points and
are not exported in external public API snapshots. Public `SubagentManager` and
legacy `0.3.0` `load_with_report` loaders remain unchanged: legacy loaders accept
only `0.3.0` documents and reject `0.4.0` documents. Approval callback mutation
follows the documented `fail-closed` / `approved-original-once` adjudication
(`approved-original-once` executes only the original approved snapshot once).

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

The `0.4.0` version-isolated [config-manifest.json](config-manifest.json) (40 cases)
is applied by byte replacement of `"contractVersion": "0.3.0"` to
`"contractVersion": "0.4.0"` on each source file under `spec/portable-config/`
as recorded in the manifest `protocol` field. Legacy `0.3.0` fixtures in
`spec/portable-config/` retain their historical `0.3.0` evidence and are not
promoted to `0.4.0` evidence. Legacy `load_with_report` loaders accept only
`0.3.0` and reject `0.4.0` documents.

## Governed Delegation

| ID | Requirement |
| --- | --- |
| DELEG4-01 | Child tools MUST be a subset of the parent's delegable frozen scope and host ceiling. Reject widening rather than silently granting it. Empty scope is valid; later registration cannot widen an existing child. |
| DELEG4-02 | Every inherited parent policy remains mandatory; child policy can add restrictions but cannot replace, disable or turn a parent denial/error into allow. Reauthorize final child operations after edits. |
| DELEG4-03 | A root-owned ledger atomically accounts for `childRuns`, `modelCalls` and `toolCalls` across every sibling and descendant. Limits are explicit non-negative integers; omitted, boolean, fractional, negative and overflow values reject. No child gets a copied or replenished ledger. |
| DELEG4-04 | Admit a child before queuing it and debit `childRuns` once. Reserve a model/tool call before dispatch and debit once when dispatch starts. A canceled pre-dispatch reservation may be released; a started operation, failed request or unknown-effect timeout MUST NOT refund its debit. |
| DELEG4-05 | Root depth is 0 and root `maxDepth` is immutable. Derive child depth as parent depth plus one from trusted context; reject depth overflow, unknown parent or any attempted depth/ledger/limit reset before child/model/tool effects. |
| DELEG4-06 | Queued cancellation prevents runner entry and effects. In-flight cancellation propagates without claiming remote rollback. Batch admission cannot oversubscribe the ledger, and one child's failure cannot reset sibling accounting. |

Root depth is 0 and root `maxDepth` is immutable. `childRuns` is a cumulative
admission limit, not a max-parallel setting: admission is charged once and stays
charged even if canceled before execution. A pre-dispatch reservation may be
released on cancellation; a started operation, failed request or unknown-effect
timeout never refunds its debit. Parent policy remains mandatory and child policy
can only narrow permission. Private parent handles prevent untrusted JSON from
choosing another parent. The generic public `SubagentManager` remains unchanged
and is not governed delegation unless explicitly composed through these entry
points. Implementation onboarding batches (including batch-2 and subsequent
batches) run these suites on real Agent paths and from packaged artifacts in their
owner CI workflows.

## Error Mapping And Compatibility

Zero new wire error codes and zero `operations` vocabulary entries were added for
`0.4.0`. Pre-run launch admission rejections (`childRuns` budget exhaustion and
launch scope widening) map to `AGENT_INVALID_OPTIONS` (`run.validate`); runtime
`tool.invoke` scope denial keeps `AGENT_TOOL_NOT_ALLOWED`; runtime model/tool
limits keep `AGENT_MODEL_CALL_LIMIT` / `AGENT_TOOL_CALL_LIMIT`. `reservation-denied`
is internal-only (`wireExposure: false`); `CONFIG_*` cleanup codes remain non-wire
assembly diagnostics. The reviewed error mapping record is
[`spec/release-records/0.4.0/errors.json`](../../spec/release-records/0.4.0/errors.json).
