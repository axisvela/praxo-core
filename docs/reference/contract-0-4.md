# Execution Contract 0.4.0

**Status:** active, 2026-12-24. `spec/SPEC_VERSION` is `0.4.0`; `0.3.0` is
`supported` on its frozen `vectors-0.3.0`, `wire-0.3.0` and `execution-0.3.0`
directories. Activation of a specification does not by itself publish a package or
upgrade an installed release.

The [0.4.0 specification record](https://github.com/axisvela/praxo-core/blob/main/spec/proposals/0.4.0/README.md)
and [scope manifest](https://github.com/axisvela/praxo-core/blob/main/spec/proposals/0.4.0/contract.json)
activate all three areas below for their declared scopes.

| Area | Activated scope | Verified evidence boundary |
| --- | --- | --- |
| Approval and final authorization | GOV4-01 through GOV4-03: final target/arguments, approval snapshot integrity, explicit edit reauthorization and matching history | Native and artifact acceptance complete for Go, Python, TypeScript and Java through supported public Agent entry points: 11 common vectors on real Agent paths plus edge coverage, verified from packaged module zip, wheel, npm tarball and JAR |
| Portable configuration and MCP | CONFIG4-01 through CONFIG4-04 and MCP4-01 through MCP4-03: strict JSON, exact artifact contract binding, frozen tool identities, preflight, revision ownership and host-bound declarations | Native and artifact acceptance complete for first-party `praxo-core` composition in Go and Python (40-case `0.4.0` isolated manifest, 8 scenarios, MCP/fake-server lifecycle, packaged wheel/module zip and omission controls). Not claimed by TypeScript/Java and not claimed as a public external SDK release API |
| Governed delegation | DELEG4-01 through DELEG4-06: inherited policy, tool-scope narrowing, shared count budgets, immutable depth and cancellation | Native and artifact acceptance complete for first-party `praxo-core` composition in Go and Python (17 native traces, concurrency/cancellation/budget tests, first-party host composition, packaged artifact checks). Not claimed by TypeScript/Java and not claimed as a public external SDK release API |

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
satisfy `0.4.0`. Their old `0.3.0` evidence stays bound to `0.3.0` and is never
promoted.

## Native Implementation Evidence

### Go

The internal `language/go/internal/governeddelegation` package wraps real governed
Agent runs. Native tests cover inherited parent/child policies, private policy
arguments without numeric conversion, frozen and empty child scope, root-owned
depth, admission and call budgets, reservation release, cancellation and
non-refund of started failures. Concurrent tests use 64 admissions or child runs
and verify that only one available model/tool call reaches its implementation.
Both this package and `internal/portableconfig` pass Go's race detector locally.

The bounded worker queue uses the existing `SubagentRunner` interface. Admission
precedes queuing; private parent handles prevent untrusted JSON from choosing
another parent. Tests cover queued cancellation with zero runner entry, native
concurrent queued runs, descendant cancellation and bounded shutdown waiting
without claiming that an uncooperative call has stopped. Internal input tests
reject omitted/invalid portable limits, duplicate keys and attempted root-control
resets. This internal envelope adds no shared wire API.

All 17 delegation traces also replay against native admission, reservation and
dispatch boundaries with the queue paused. Real queued Agent runs and native
concurrency are separate tests, not properties inferred from sequential replay.

`AssembleCandidateWithReport` in `internal/portableconfig` is the explicit
`0.4.0` entry point: it rejects nested numeric overflow and present optional MCP
mismatches before model resolution, and missing optional MCP bindings require an
explicit absence result. The ordinary public `load_with_report` loader still
accepts only `0.3.0`; neither entry point downgrades to the other version.

The candidate planner separates metadata preflight from transport opening. All
required bindings and extension plans resolve before any owned transport opens.
Borrowed host resources are never closed by the candidate; partial and late owned
opens still receive one cleanup attempt. `ReleaseContext` bounds cleanup waiting,
preserves primary preparation errors and returns sanitized cleanup-failed or
incomplete diagnostics. It does not claim that an uncooperative callback stopped
or that a remote effect was rolled back.

All eight shared configuration cases and all 40 cases of the version-isolated
`spec/proposals/0.4.0/config-manifest.json` pass native assembly in Go. The
isolated `language/go/tests/portable-config/lifecycle` module uses real MCP stdio
and loopback HTTP transports against the shared fake servers (six scenarios
covering allow/deny, stdio reaping, HTTP DELETE and cleanup after later extension
failure). The dedicated `ci-mcp-candidate.yml` workflow remains an on-demand gate.

### Python Second Implementation

Python provides private candidates in `praxo._portable_candidate` and
`praxo._delegation_candidate` (plus `praxo._candidate_resources` and
`praxo._delegation_candidate_input`). None appear in Python API snapshots or
change public `portable_config.load_with_report`, `SubagentManager` or `0.3.0`
bindings. The legacy loader still accepts only `0.3.0` and rejects `0.4.0`.

Both candidates replay all eight configuration cases, the strict-numeric
fixtures, all 40 cases of `config-manifest.json`, and all 17 delegation traces
natively. Python delegation tests also run real `Agent.run` instances with shared
budgets, inherited parent and child policies, frozen and empty scope, immutable
depth, queued and in-flight cancellation, and non-refund of started failed calls.
Python configuration tests connect real stdio and loopback HTTP fake MCP servers
through the existing Python MCP client/transport.

`python -m scripts.validation.run_spec04_crosscheck` compares actual outputs from
the specification model, Go native boundaries and Python native boundaries and
reported `status: matched` for all 17 delegation traces and all 8 configuration
cases. CI runs Go and Python native tests and artifact checks in their own owner
jobs and `scripts.validation.test_spec04` in `docs.yml`, preserving CI resource
discipline.

The generic `SubagentManager` is not automatically governed by this candidate;
hosts opt into governed delegation through explicit composition.

## Version Isolation And Error Mapping (Applied)

Activation applied the tested `plan_catalog_activation` transition together with
`spec/SPEC_VERSION` (`0.4.0`):

- `0.4.0` is `active` with `"vectors": "vectors"`, `"wire": "wire"` and
  `"execution": "execution"`. Active vector and wire files declare
  `"specVersion": "0.4.0"`, and `spec/execution` declares
  `"baseSpecVersion": "0.4.0"`.
- `0.3.0` is `supported` with `"vectors": "vectors-0.3.0"`, `"wire": "wire-0.3.0"`
  and `"execution": "execution-0.3.0"`. These three frozen snapshots keep the exact
  pre-activation `0.3.0` bytes (apart from `PROVENANCE.md` and CRLF normalization),
  and `scripts.checks.check_contract_isolation` enforces that `0.3.0` never points
  at mutable active directories.
- `0.2.0` remains `supported` on `vectors-0.2.0` and `wire-0.2.0`. Unmigrated
  implementations (such as Rust, C#, C and the `0.2.0` bridges) keep their declared
  `SPEC_VERSION` and select their own catalog entry and frozen directories.

**Error mapping (zero wire changes):** `spec/proposals/0.4.0/errors.json` reuses
only existing active codes (`activation.errorMappings` is `complete`), adding zero
wire codes and changing zero `operations` vocabulary entries. Pre-run launch
admission rejections (`childRuns` budget exhaustion and launch scope widening) map
to `AGENT_INVALID_OPTIONS` (`run.validate`); runtime `tool.invoke` scope denial
keeps `AGENT_TOOL_NOT_ALLOWED`, and runtime model/tool limits keep
`AGENT_MODEL_CALL_LIMIT`/`AGENT_TOOL_CALL_LIMIT`. `reservation-denied` stays
internal-only (`wireExposure: false`); `CONFIG_*` cleanup codes remain non-wire
assembly diagnostics.

## First-Party Consumer Owner, Public Surface And Release Bindings

The named consumer owner is **`praxo-core`** itself as the first-party framework
runtime (`consumer.owner: "praxo-core"`, `consumer.kind: "first-party-framework-runtime"`).
First-party host entry points `language/go/internal/praxohost` and
`language/python/praxo/_candidate_host.py` compose `0.4.0` configuration with
governed delegation and pass native and packaged-artifact tests. Public Go
`pkg/...` APIs and public `SubagentManager` are not widened. This is not
independent external adoption: external adoption stays `pending` and is not
required for activation.

To satisfy `migration.json` `publicSurfaceGate` honestly, capability claims are
separated into two explicit sets in `runners.json` and `migration.json`:

- **External public release claims (`spec04Claims` / `publicReleaseClaims`)**:
  for all four `0.4.0` release tags, governance only (`governance: true`,
  `portable-configuration: false`, `governed-delegation: false`), because
  governance is exposed through supported public Agent APIs while Go/Python
  config and delegation remain private (`internal/`, underscore-prefixed modules)
  and TypeScript/Java do not implement them.
- **First-party `praxo-core` claims (`firstPartyPraxoCoreClaims`)**: Go and Python
  claim governance, portable configuration and governed delegation (composed in
  `praxohost` / `_candidate_host.py`); TypeScript and Java claim governance only.

Packaged-artifact acceptance runs in owner CI:

- Go module zip (`scripts.consumers.go.test_go_candidate_artifact`, job
  `go/candidate-artifact` in `ci-core.yml`): downloads a local `file://` GOPROXY
  module zip through `go mod download` into an isolated `GOMODCACHE`, runs
  `praxohost` governance and host tests, 17 delegation traces and native
  concurrency, and the 40-case config manifest plus 8 scenarios offline.
  Omitting runtime files (`ledger.go`, `candidate.go`) fails compilation.
- Python wheel (`scripts.consumers.python.test_python_candidate_artifact`, job
  `python-conformance` in `ci-python.yml`): builds a wheel, installs it offline
  into isolated venvs and verifies `praxo.SPEC_VERSION == "0.4.0"`, 17 delegation
  traces, 8 configuration cases, the 40-case manifest and 11 governance vectors
  from `site-packages`. Deleting `_delegation_candidate.py`,
  `_candidate_resources.py` or the candidate loader module fails closed with
  `ModuleNotFoundError` / candidate rejection while legacy `load_with_report`
  still rejects `contractVersion: "0.4.0"`.
- TypeScript npm tarball (`scripts.consumers.typescript.test_typescript_governance_artifact`,
  job `typescript-conformance` in `ci-typescript.yml`): installs an `npm pack`
  tarball offline into an isolated consumer, runs 11 common governance vectors
  from that tarball and asserts module origin from the consumer's `node_modules`.
- Java JAR (`scripts.consumers.java.test_java_governance_artifact`, job
  `java-conformance` in `ci-java.yml`): runs 11 common governance vectors on an
  isolated classpath and asserts `ProtectionDomain` code source is the exact JAR.

### Release Tags And Registry Publication (Not Created By Activation)

`implementation-bindings.json` keeps **every pre-existing release group unchanged**
(verified literally, `existingReleaseBindingsUnchanged: true` and
`noTagRebinding: true`). Go `go/v2.23.0`, Python `python/v0.25.0`, TypeScript
`typescript/v0.25.0` and Java `java/v0.25.0` remain in the `0.3.0` group and
resolve to `vectors-0.3.0`.

A new `0.4.0` group appends the four bumped source release tags:

| Language | Source version | Source tag (bound to `0.4.0`) | `SPEC_VERSION` | Recorded published registry version |
| --- | --- | --- | --- | --- |
| Go | `v2.24.0` | `go/v2.24.0` | `0.4.0` | Go module proxy `v2.23.0` |
| Python | `0.26.0` | `python/v0.26.0` | `0.4.0` | PyPI `0.25.0` |
| TypeScript | `0.26.0` | `typescript/v0.26.0` | `0.4.0` | npm `0.25.0` |
| Java | `0.26.0` | `java/v0.26.0` | `0.4.0` | Maven Central `0.20.0` |

SDK manifests, `SPEC_VERSION` constants, API snapshots (`2.24.0`, `0.26.0`),
`spec/languages.md`, `registry-metadata.json` and `runners.json` all reference
these new source tags. **The activation commit itself creates no git tags and
publishes nothing to registries.** Follow-up steps on the activation merge commit
are: create annotated tag `spec/v0.4.0` (contract tag), and create/push
`go/v2.24.0`, `python/v0.26.0`, `typescript/v0.26.0` and `java/v0.26.0` only when
release publication is intended (`python/v*` publishes to PyPI, `typescript/v*`
stages to npm, `go/v*` creates a GitHub release, and `java/v*` runs release
verification with Maven Central upload requiring a separate protected manual
dispatch). Because `python/v0.26.0` and `typescript/v0.26.0` push workflows require
same-commit `main` CI to be green and run `check_language_releases`, tags must be
pushed only after the activation merge's `main` push checks pass. Contract tags
`spec/v*` also trigger `release-language-audit.yml` (`check_language_releases`
without `--no-tags`), which checks that bound tags exist in the repository, so
`spec/v0.4.0` is safest pushed together with (or after) the four SDK source tags.

All five `activation` gates in `contract.json` (`versionIsolation`,
`runnerInventories`, `errorMappings`, `releaseBindings`, `migrationReview`) are
`complete`. What remains outside contract activation is independent external
adoption, hosted real-model acceptance, and registry publication of the four new
SDK versions.

## Maintenance And Adoption

Go, Python and TypeScript are the first maintenance-baseline scope; Java also
participates in shared-contract and Spring Boot service-desk acceptance. See
[the current evidence](../project/evaluation/maintenance-baseline.md). Pre-activation
old-contract local regression passed 30 of 31 `0.3.0` native bindings (MATLAB
native not installed; Octave shared suite passed) and 7 of 12 `0.2.0` bindings
(five shared-runtime JVM/OpenCL samples not run locally because their toolchains
were absent; their Java/C hosts pass).

External consumer validation remains pending and must record independent
installation, allow/deny, failures and assistance, followed by a later upgrade
or continued use. Maintainer-created temporary projects and first-party host
composition are not independent external adoption. This does not block security
fixes or contract activation.
