# Execution Contract Requirements

**Status:** active in `SPEC_VERSION 0.5.0`. Requirement IDs define contract
acceptance; an SDK claims them only through its own conformance and evidence.

Design: [architecture](../../docs/reference/contract-evolution.md),
[errors](../../docs/reference/execution-errors.md),
[stability acceptance](../../docs/contributing/sdk-stability.md).

## Normative Requirements

MUST and MUST NOT in this section describe the active execution contract.

| ID | Requirement | Negative acceptance |
| --- | --- | --- |
| GOV-01 | Missing Policy MUST reject unless independently and explicitly opted out | No model/tool access on missing Policy |
| GOV-02 | Omitted scope MUST reject; explicit empty scope MUST allow zero tools | A requested tool cannot run in empty scope |
| GOV-03 | All-registered scope MUST snapshot names at assembly | Later registration does not add permission |
| GOV-04 | Direct run entry MUST enforce required controls and freeze effective configuration | Bypassing a factory cannot bypass governance |
| GOV-05 | Policy/tool-scope opt-outs MUST NOT disable each other or other safety checks | Policy denial still blocks all-tools mode |
| EXEC-01 | Final authorized tool calls MUST match subsequent conversation history and result IDs | HITL/middleware edits cannot leave stale proposal history |
| EXEC-02 | Streaming MUST use the same declared model middleware ordering | A wrapper cannot silently disappear in stream mode |
| EXEC-03 | Started batch outcomes MUST all receive declared result observation despite an earlier failure | Later outcomes are observed after first failure |
| EXEC-04 | Cancellation and terminal commit MUST have a defined atomic ordering | Accepted pre-commit cancellation cannot be lost |
| EXEC-05 | First primary error MUST survive secondary cleanup/reporting failures | Cleanup cannot replace tool failure |
| EXEC-06 | Completion delivery failure MUST NOT imply rollback or an opposite unqualified terminal event | Partial sink acceptance does not create contradictory outcome claims |
| ERR-01 | Covered boundaries MUST expose a stable code without parsing messages | Different message text preserves classification |
| ERR-02 | Native causes MUST be retained locally and excluded from default wire/metrics projection | Credential-bearing causes are not exported |
| ERR-03 | Execution state, reason and effect certainty MUST remain distinct | Timeout is not proof of zero effects or safe replay |
| OBS-01 | Metrics MUST use bounded classifications, not raw messages or correlation IDs | Unique run IDs do not create metric series |
| SPEC-01 | Claimed optional capabilities MUST satisfy their complete declared behavior | Unsupported is not reported as pass |

## Supported 0.4.0 Component Requirements

These 16 requirement IDs belong to the supported `0.4.0` component specifications bound by
`contract-versions.json` (`"components": "contract-0.4.0"`). Active `0.5.0` adds the
execution-correlation profile in `spec/contract-0.5.0/` while retaining these requirements
for `0.4.0` bindings. `GOV4-01..03` apply to every `0.4.0`
governance claimant; `CONFIG4`/`MCP4` and `DELEG4` apply in full when those capabilities are claimed.

| ID | Scope | Normative text |
| --- | --- | --- |
| GOV4-01 | Active in `0.4.0` declared scope | [0.4.0 component spec](../contract-0.4.0/README.md#approval-and-final-authorization) |
| GOV4-02 | Active in `0.4.0` declared scope | [0.4.0 component spec](../contract-0.4.0/README.md#approval-and-final-authorization) |
| GOV4-03 | Active in `0.4.0` declared scope | [0.4.0 component spec](../contract-0.4.0/README.md#approval-and-final-authorization) |
| CONFIG4-01 | Active in `0.4.0` declared scope | [0.4.0 component spec](../contract-0.4.0/README.md#portable-configuration-and-mcp) |
| CONFIG4-02 | Active in `0.4.0` declared scope | [0.4.0 component spec](../contract-0.4.0/README.md#portable-configuration-and-mcp) |
| CONFIG4-03 | Active in `0.4.0` declared scope | [0.4.0 component spec](../contract-0.4.0/README.md#portable-configuration-and-mcp) |
| CONFIG4-04 | Active in `0.4.0` declared scope | [0.4.0 component spec](../contract-0.4.0/README.md#portable-configuration-and-mcp) |
| MCP4-01 | Active in `0.4.0` declared scope | [0.4.0 component spec](../contract-0.4.0/README.md#portable-configuration-and-mcp) |
| MCP4-02 | Active in `0.4.0` declared scope | [0.4.0 component spec](../contract-0.4.0/README.md#portable-configuration-and-mcp) |
| MCP4-03 | Active in `0.4.0` declared scope | [0.4.0 component spec](../contract-0.4.0/README.md#portable-configuration-and-mcp) |
| DELEG4-01 | Active in `0.4.0` declared scope | [0.4.0 component spec](../contract-0.4.0/README.md#governed-delegation) |
| DELEG4-02 | Active in `0.4.0` declared scope | [0.4.0 component spec](../contract-0.4.0/README.md#governed-delegation) |
| DELEG4-03 | Active in `0.4.0` declared scope | [0.4.0 component spec](../contract-0.4.0/README.md#governed-delegation) |
| DELEG4-04 | Active in `0.4.0` declared scope | [0.4.0 component spec](../contract-0.4.0/README.md#governed-delegation) |
| DELEG4-05 | Active in `0.4.0` declared scope | [0.4.0 component spec](../contract-0.4.0/README.md#governed-delegation) |
| DELEG4-06 | Active in `0.4.0` declared scope | [0.4.0 component spec](../contract-0.4.0/README.md#governed-delegation) |

## Acceptance Requirements

Accepting a requirement requires exact semantics, reference and affected SDK
paths, positive/negative vectors or a deterministic native test protocol,
parity and API updates, compatibility classification, migration guidance, and
final-artifact consumers. A test path alone is not a passing evidence record.

Do not add fixture groups to runners without coordinated inventory changes. Code
fixes that restore already documented behavior may land independently with
regression tests; that alone does not establish an SDK acceptance claim. Go v2
permissive defaults follow the migration guidance and are not implied by the
contract alone.

## Error Catalog

[errors.json](errors.json) is the active catalog for `0.4.0`. It enumerates
every active sentinel unchanged, explicitly preserves inventoried SDK-specific
identities, and assigns finite categories, operations and minimal boundary
classifications. It defines classification, not a wire schema, and is not by
itself SDK implementation evidence.

[error-vectors.json](error-vectors.json) provides language-neutral classification
vectors for cancellation, cause preservation, privacy projection, deadline,
effects, metrics, precedence and unknown-remote fallback, exercised by the
reference classifier in `scripts/validation/execution_error_classify.py`.
`effects` vectors assert that cancellation, deadline and generic timeout leave
effect certainty `unknown` and never authorize retry without explicit evidence.
`metrics` vectors assert that only `code`, `category` and `operation` are valid
metric labels; run/session IDs, messages, tool names, URLs, arguments and causes
are rejected. Vector consistency is design evidence, not SDK conformance.

ERR-01 uses the catalog's `codes`, `sdkMappings` and `boundaries`. Distinct reasons
MUST NOT become aliases: Policy denial is not approval denial, selector exclusion
is not scope denial, missing scope is not explicit empty scope, and unsupported
streaming is not stream delivery failure. Existing `AGENT_ABORTED` in Rust,
TypeScript and Java MUST retain its identity; it is not a new code or an alias for
`AGENT_CANCELLED`. Ambiguous legacy codes such as Rust `AGENT_STREAM` and
`AGENT_INVALID_OPTIONS` MUST NOT be split by parsing messages.

ERR-02 uses `causeRules` and the active `projection` allowlist. Preserve known
framework classifications through wrapping; classify unknown failures at their
owning boundary. Native cancellation/deadline mapping requires execution-context
evidence, not arbitrary nested timeout/cancellation causes. Retain native causes
locally where supported; current Rust code/message errors do not establish cause
chain support. Default projection includes only code/category/operation, not raw
messages, causes, credentials, arguments or provider bodies.

ERR-03 and EXEC-05/06 require first-primary-failure preservation, secondary
cleanup/reporting failures, and independent execution outcome, delivery outcome
and effect certainty. No code alone authorizes retries or proves zero effects.
Unknown remote framework codes fall back to `EXECUTION_INTERNAL` without turning
failure into success. Active plugin call-envelope codes remain a separate
namespace; `NOT_ACTIVE` is not silently renamed `PLUGIN_NOT_ACTIVE`.

Catalog origin is provenance, not trust. Trusted classified errors retain their
original code and owning operation through wrapping; arbitrary user code
properties do not establish identity. Multi-operation codes require explicit
operation context. Generic boundary fallback cannot establish cancellation,
deadline or legacy abort identity without execution evidence or trusted identity.

The vector runners test classification propagation, primary selection, effect
certainty from explicit evidence, and bounded metric-label allowlisting. They do
not cover native cause-chain retention, secondary-error storage, real exporter
privacy or per-SDK metrics emission. Those require native runtime tests before
acceptance.

Packaged artifact consumer evidence for governance allow/deny is exercised by
`scripts/consumers/go/test_go_sandbox_candidate.py`, which stages the Core module
in an isolated module proxy and runs allow, Policy-deny, missing-Policy,
omitted-scope and final-argument-reauthorization scenarios without a checkout
fallback. This is Go reference evidence; other SDKs remain per-SDK.

EXEC-01 through EXEC-06 have deterministic reference tests under `pkg/agent`
(`effective_call_history_test.go`, `stream_test.go`, `parallel_outcome_test.go`,
`completion_cancel_test.go`, `cleanup_test.go`, `completion_test.go`). Those tests
establish reference behavior only; they are not per-SDK acceptance.

The catalog unit test checks design consistency, not runtime conformance. Native
cause support, event fields, mapping vectors, and per-SDK acceptance remain
separate evidence.

## Open Compatibility Work

Existing codes remain stable. Event delivery and terminal-state semantics require
explicit compatibility review across SDKs. Future wire changes require a new
contract version; they are not implied by this activation.

Reference coverage is not SDK acceptance. The opt-in 0.3.0 candidates in each
language carry GOV-01 through GOV-05 and ERR-01/02 classification; ERR-03 effect
certainty and OBS-01 bounded metric labels currently have reference vectors and a
reference classifier, not per-SDK native emission evidence. EXEC-01 through
EXEC-06 remain per-SDK behavioral evidence beyond the Go reference tests and the
Go packaged governance consumer.
