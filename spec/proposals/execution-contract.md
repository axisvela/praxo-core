# Candidate Execution Contract

**Status:** proposed; not part of active `SPEC_VERSION 0.2.0`. Requirement IDs
below identify target acceptance, not current conformance. No existing runner
may claim these requirements merely by passing the current eleven groups.

Design: [architecture](../../docs/reference/contract-evolution.md),
[errors](../../docs/reference/execution-errors.md),
[stability acceptance](../../docs/contributing/sdk-stability.md).

## Candidate Requirements

MUST and MUST NOT in this section describe the candidate contract only.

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

## Activation Requirements

Before promoting a requirement, resolve exact semantics, implement reference and
affected SDK paths, add positive/negative vectors or a deterministic native
test protocol, update parity and API declarations, classify compatibility,
publish migration guidance, and run final-artifact consumers. A test path alone
is not a passing evidence record.

Do not add candidate fixture groups to current runners without coordinated
inventory changes. Code fixes that restore an already documented behavior may
land independently with regression tests; that does not activate this entire
proposal. Go v2 permissive defaults remain unchanged until explicit migration
activation; the owner chose to keep the v2 module line for that migration.

## Candidate Error Catalog

[execution-errors.json](execution-errors.json) is the proposed catalog against
base spec `0.2.0`. It enumerates every active sentinel unchanged, explicitly
preserves inventoried SDK-specific identities, and assigns finite categories,
operations and minimal boundary classifications. It is not an active wire schema
or evidence that any SDK implements the proposed mapping.

[execution-error-vectors.json](execution-error-vectors.json) adds language-neutral
classification vectors for cancellation, cause preservation, privacy projection,
deadline, precedence and unknown-remote fallback, exercised by the reference
classifier in `scripts/validation/execution_error_classify.py`. Vector
consistency is design evidence, not SDK conformance.

ERR-01 uses the catalog's `codes`, `sdkMappings` and `boundaries`. Distinct reasons
MUST NOT become aliases: Policy denial is not approval denial, selector exclusion
is not scope denial, missing scope is not explicit empty scope, and unsupported
streaming is not stream delivery failure. Existing `AGENT_ABORTED` in Rust,
TypeScript and Java MUST retain its identity; it is not a new code or an alias for
`AGENT_CANCELLED`. Ambiguous legacy codes such as Rust `AGENT_STREAM` and
`AGENT_INVALID_OPTIONS` MUST NOT be split by parsing messages.

ERR-02 uses `causeRules` and the candidate `projection` allowlist. Preserve known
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

Catalog origin is provenance, not trust. Trusted classified candidate errors
retain their original code and owning operation through wrapping; arbitrary user
code properties do not establish identity. Multi-operation codes require explicit
operation context. Generic boundary fallback cannot establish cancellation,
deadline or legacy abort identity without execution evidence or trusted identity.

The vector runners test classification propagation and primary selection, not
native cause-chain retention, secondary-error storage or real exporter privacy.
Those require native runtime tests before acceptance.

The catalog unit test checks design consistency, not runtime conformance. New
constants, native cause support, event fields, mapping vectors and SDK acceptance
remain activation work.

## Open Compatibility Work

The candidate catalog and projections still require review before activation.
Existing codes remain stable. Event delivery and terminal-state semantics require explicit
compatibility review across SDKs. The next spec version is assigned at activation,
not preselected as a promise that every implementation is ready.
