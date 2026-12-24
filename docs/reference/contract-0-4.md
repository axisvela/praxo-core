# Execution Contract 0.4.0 Candidate

**Status:** proposed, 2026-12-24. The active contract remains `0.3.0`.
No installed package or historical release binding is upgraded by this page.

The [candidate specification](https://github.com/axisvela/praxo-core/blob/main/spec/proposals/0.4.0/README.md)
and [scope manifest](https://github.com/axisvela/praxo-core/blob/main/spec/proposals/0.4.0/contract.json)
include all three areas below. Inclusion is not implementation acceptance.

| Area | Candidate scope | Current evidence boundary |
| --- | --- | --- |
| Approval and final authorization | GOV4-01 through GOV4-03: final target/arguments, approval snapshot integrity, explicit edit reauthorization and matching history | Native and artifact acceptance complete for claimants Go, Python, TypeScript, Java: 11 common vectors on real Agent paths plus edge coverage, verified from packaged module zip, wheel, npm tarball and JAR |
| Portable configuration and MCP | CONFIG4-01 through CONFIG4-04 and MCP4-01 through MCP4-03: strict JSON, exact artifact contract binding, frozen tool identities, preflight, revision ownership and host-bound declarations | Native and artifact acceptance complete for claimants Go and Python (40-case `0.4.0` isolated manifest, MCP/fake-server lifecycle, packaged wheel/module zip and omission controls). Not claimed by TypeScript/Java |
| Governed delegation | DELEG4-01 through DELEG4-06: inherited policy, tool-scope narrowing, shared count budgets, immutable depth and cancellation | Native and artifact acceptance complete for claimants Go and Python (17 native traces, concurrency/cancellation/budget tests, first-party host composition, packaged artifact checks). Not claimed by TypeScript/Java |

## Selected Semantics

- Child scope cannot exceed the parent's frozen delegable scope or host ceiling.
  Parent policy cannot be replaced or opted out by a child; child policy can only
  narrow permission.
- Root depth is 0. A child derives depth from its trusted parent; the root
  `maxDepth` cannot be reset by a child request.
- The complete tree shares explicit `childRuns`, `modelCalls` and `toolCalls`
  budgets. Child admission is charged once and is not refunded by canceling it.
  Model/tool reservations can be released only before dispatch starts. Started
  calls remain charged even on errors or unknown-effect timeouts.
- Portable configuration and governed delegation are declared capabilities.
  When claimed, the complete requirement set applies. Unsupported mandatory
  capabilities reject; implementations cannot silently downgrade to legacy.
- MCP declarations resolve trusted host bindings, not commands, URLs or inline
  credentials. Only absent optional bindings may be skipped. A present binding
  with mismatched identity or capabilities rejects even when marked optional.

These are contract decisions, not a new public Go API, distributed budget
service, currency/token accounting, exactly-once guarantee or hosted platform.

Migration is intentional: experimental loaders that skip a present but
mismatched optional MCP binding, or omit nested non-finite validation, do not
satisfy the candidate. They need new native regressions and versioned acceptance;
their old `0.3.0` evidence is not promoted.

## Activation Remains Gated

### Go Native Candidate Evidence

The internal `language/go/internal/governeddelegation` candidate now wraps real
governed Agent runs. Native tests cover inherited parent/child policies, private
policy arguments without numeric conversion, frozen and empty child scope,
root-owned depth, admission and call budgets, reservation release, cancellation
and non-refund of started failures. Concurrent tests use 64 admissions or child
runs and verify that only one available model/tool call reaches its implementation.
Both this package and `internal/portableconfig` pass Go's race detector locally.

The candidate's bounded worker queue now uses the existing `SubagentRunner`
interface. Admission precedes queuing; private parent handles prevent untrusted
JSON from choosing another parent. Tests cover queued cancellation with zero
runner entry, native concurrent queued runs, descendant cancellation and bounded
shutdown waiting without claiming that an uncooperative call has stopped.
Internal input tests reject omitted/invalid portable limits, duplicate keys and
attempted root-control resets. This development envelope adds no shared wire API.

All 17 delegation traces also replay against native admission, reservation and
dispatch boundaries, with the queue paused. Real queued Agent runs and native
concurrency are separate tests, not properties inferred from sequential replay.

`AssembleCandidateWithReport` in `internal/portableconfig` is an explicit
development-only entry point for `0.4.0`: it rejects nested numeric overflow and
present optional MCP mismatches before model resolution. Missing optional MCP
bindings require an explicit absence result. The ordinary loader still accepts
only `0.3.0`; neither entry point downgrades to the other version.

The candidate planner separates metadata preflight from transport opening.
All required bindings and extension plans resolve before any owned transport
opens. Borrowed host resources are never closed by the candidate; partial and
late owned opens still receive one cleanup attempt. Candidate extensions require
planning, verification and owned cleanup support before activation.
`ReleaseContext` bounds cleanup waiting, preserves primary preparation errors
and returns sanitized cleanup-failed/incomplete diagnostics. It does not claim
that an uncooperative callback stopped or that a remote effect was rolled back.
Repeated release observes the same attempt rather than retrying an uncertain close.

The report pins the exact definition-byte digest and private resource ownership.
It is not an installed-release binding; the host must drain in-flight runs before
release. Tests cover caller input mutation, independent assemblies, reverse-order
normal cleanup, partial installation and stalled cleanup.

All eight configuration cases now run through native assembly. This exposed and
fixed an existing Go validation bug: MCP IDs such as `catalog.v1` follow the
published schema, not the stricter extension-ID grammar. Extension IDs retain
their existing grammar. The isolated
`language/go/tests/portable-config/lifecycle` module uses real MCP stdio and
loopback HTTP transports against the shared fake servers. Six scenarios cover
allow/deny and cleanup after later extension failure, including stdio reaping
and HTTP DELETE. The dedicated `ci-mcp-candidate.yml` gate is configured but
has not run in hosted CI in this review.

### Python Cross-Implementation Evidence

Python now has private candidates in `praxo._portable_candidate` and
`praxo._delegation_candidate` (plus `praxo._candidate_resources` and
`praxo._delegation_candidate_input`). None appear in Python API snapshots or
change public `portable_config.load_with_report`, `SubagentManager` or `0.3.0`
bindings.

Both candidates replay the shared scenarios natively: all eight configuration
cases, strict-numeric fixtures, and all 17 delegation traces. Python delegation
tests also run real `Agent.run` instances with shared budgets, inherited parent
and child policies, frozen and empty scope, immutable depth, queued and in-flight
cancellation, and non-refund of started failed calls. Python configuration tests
additionally connect real stdio and loopback HTTP fake MCP servers through the
existing Python MCP client/transport, verifying allow/deny, idempotent concurrent
release, process/session cleanup and rollback after later extension failure.

`python -m scripts.validation.run_spec04_crosscheck` compares actual outputs from
the specification model, Go native boundaries and Python native boundaries. On
2026-12-24 local uncommitted working tree runs it reported `status: matched` for
all 17 delegation traces and all 8 configuration cases. Both Go and Python were
found and fixed on the same MCP ID regex deviation from `v1.schema.json`.

The cross-process script is run on demand locally, not as a CI job: repository CI
policy forbids a single-SDK change from launching cross-SDK runtime jobs. CI runs
Go native tests in `ci-core.yml`, Python native tests in `ci-python.yml` and
`scripts.validation.test_spec04` (model plus Python native boundaries) in
`docs.yml`.

This is partial source evidence, not a new public delegation API or an installed
release claim. The generic `SubagentManager` is not automatically governed by
this candidate. Complete capability coverage, error mapping, second-implementation checks and
installed-artifact acceptance remain pending.
No activation flag or historical release binding changes.

The contract catalog records `0.4.0` as proposed, with no release bindings.
Old-contract local regression also passed for 30 of 31 `0.3.0` bindings and seven
`0.2.0` bindings (MATLAB native not installed; five JVM/OpenCL samples not run),
recorded with exact exclusions in the [maintenance baseline](../project/evaluation/maintenance-baseline.md).
`check_contract_versions` now forbids active/supported vector, wire and execution
paths under `spec/proposals/`.

**Version isolation preparation (not activated):** `spec/vectors-0.3.0`,
`spec/wire-0.3.0` and `spec/execution-0.3.0` are staged as byte-identical snapshots
of the active `0.3.0` directories. `0.3.0` now declares `"execution": "execution"`.
While `0.3.0` is active, `scripts.checks.check_contract_isolation` verifies the
snapshots match the active directories in content (normalizing CRLF checkout line
endings to LF, apart from `PROVENANCE.md`)
and enforces that a `supported` `0.3.0` resolves only to those frozen directories.
The tested `plan_catalog_activation` helper prepares the atomic catalog flip, but
has not been applied to `contract-versions.json` or `SPEC_VERSION`. Go, Julia, Lua
and Elixir execution-error tests now resolve `execution` via the catalog.

**Error mapping decided (zero wire changes):** `spec/proposals/0.4.0/errors.json`
now reuses only existing active codes (`activation.errorMappings` is `complete`),
adding zero wire codes and changing zero `operations` vocabulary entries.
Pre-run launch admission rejections (`childRuns` budget exhaustion and launch
scope widening) map to `AGENT_INVALID_OPTIONS` (`run.validate`); runtime
`tool.invoke` scope denial keeps `AGENT_TOOL_NOT_ALLOWED`, and runtime model/tool
limits keep `AGENT_MODEL_CALL_LIMIT`/`AGENT_TOOL_CALL_LIMIT`. `reservation-denied`
stays internal-only (`wireExposure: false`); `CONFIG_*` cleanup codes remain
non-wire assembly diagnostics. All mappings are checked against active
`spec/execution/errors.json`.

`runners.json` accounts for all 43 release bindings (30 native `0.3.0` verified
locally, 1 MATLAB native not run, 7 `0.2.0` bridge/sample passed, 5 shared-runtime
samples not run locally), all `keep-bound-until-upgraded`.
`migration.json` records migration invariants (`noTagRebinding`, existing
release bindings unchanged at activation, unsupported required capabilities
must reject, optional capabilities not forced on non-claimants). Go and Python
target `0.4.0` governance plus their current partial private config/delegation
candidates; TypeScript and Java target `0.4.0` governance with optional
config/delegation `not-claimed`. `versionIsolation`, `runnerInventories`,
`migrationReview` and `releaseBindings` remain `pending`.

### Private Candidate Artifact Checks (Partial)

Two isolated package checks verify the Go and Python candidates as packaged
artifacts rather than source-tree imports:

- `python -m unittest scripts.consumers.python.test_python_candidate_artifact -v`
  builds the Python wheel from a temporary source copy, installs it with
  `pip install --no-index --no-deps` into three separate venvs and runs from an
  external working directory with a scrubbed environment. It verifies that
  `praxo` loads from the venv, `SPEC_VERSION` is `0.3.0`, all 17 delegation traces
  and eight configuration cases pass natively, and real Agent allow/deny holds.
  Deleting `_delegation_candidate.py` causes `ModuleNotFoundError`; deleting
  `_candidate_resources.py` prevents candidate import while the legacy
  `load_with_report` still rejects `contractVersion: "0.4.0"` (no silent fallback).
- `python -m unittest scripts.consumers.go.test_go_candidate_artifact -v` builds a
  local `file://` GOPROXY module zip and downloads it through Go's own
  `go mod download` into an isolated `GOMODCACHE`. The unpacked module runs both
  candidate suites offline (`GOPROXY=off`, `GOTOOLCHAIN=local`). Omitting
  `internal/governeddelegation/ledger.go` or `internal/portableconfig/candidate.go`
  from the zip causes compile-time `undefined:` failures, never a legacy pass.

Both run in owner CI (`ci-core.yml` `go/candidate-artifact` and `ci-python.yml`
`python-conformance`) and pass locally. Go packages are `internal/` and Python
modules are underscore-private, so an external consumer cannot import a new
public `0.4.0` API from them. TypeScript and Java have no native `0.4.0` candidate
package in this batch; their published-artifact upgrade evidence stays on
`0.3.0`/`0.20.0`. Component `artifactAcceptance` remains `pending`.

Activation still requires applying the catalog/execution-directory switch with
`SPEC_VERSION`, completing public capability surface and migration review,
and native positive/negative plus final-artifact consumer checks for each claimed
capability. Preserve existing immutable tags and install pins.

The development-time delegation and MCP models test specification decisions.
They are not SDK runtimes, concurrent ledgers, Agent loops, real transports or
external consumers. Native concurrency, final-operation reauthorization,
cleanup failures and package omission controls remain separate acceptance.

## First-Party Consumer Owner And Remaining Activation Gates

The named consumer owner is **`praxo-core`** itself as the first-party framework
runtime (`consumer.owner: "praxo-core"`, `consumer.kind: "first-party-framework-runtime"`),
selected by the project owner for the full three-component scope. First-party
host entry points `language/go/internal/praxohost` and
`language/python/praxo/_candidate_host.py` compose `0.4.0` candidate configuration
with governed delegation and pass native and packaged-artifact tests. Public Go
`pkg/...` APIs and public `SubagentManager` are not widened. This is not
independent external adoption: external adoption stays `pending` and is not
required to activate.

Native and packaged-artifact acceptance checks run in owner CI:

- Go module zip (`test_go_candidate_artifact.py`): 11 governance common vectors in
  `praxohost`, first-party host tests, 17 delegation traces and native concurrency,
  and the 40-case `0.4.0` config manifest plus 8 scenarios; omitted runtime files
  fail compilation.
- Python wheel (`test_python_candidate_artifact.py` with
  `candidate_artifact_consumer.py`): same native coverage from installed
  `site-packages` in offline venvs; three omission cases fail closed without
  legacy fallback.
- TypeScript npm tarball (`test_typescript_governance_artifact.py`): 11 common
  governance vectors from a tarball installed offline into an isolated consumer,
  asserting module origin from that consumer's `node_modules`.
- Java JAR (`test_java_governance_artifact.py`): 11 common governance vectors on an
  isolated classpath, asserting `Agent` code source is the exact JAR.

`errorMappings` and `runnerInventories` are now `complete`. Only `versionIsolation`
(applying `plan_catalog_activation` and `SPEC_VERSION`), `releaseBindings`
(binding only new release tags without rebinding old tags) and `migrationReview`
(reviewing that final atomic diff) remain `pending`. `0.4.0` stays `proposed` until
that activation change is applied.

## Maintenance And Adoption

Go, Python and TypeScript are the first maintenance-baseline scope; Java also
participates in shared-contract and Spring Boot service-desk acceptance. See
[the current evidence](../project/evaluation/maintenance-baseline.md).

External consumer validation remains pending and must record independent
installation, allow/deny, failures and assistance, followed by a later upgrade
or continued use. Maintainer-created temporary projects are not external
adoption. This does not block security fixes or a scoped stable release.
