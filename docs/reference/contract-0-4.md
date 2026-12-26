# Execution Contract 0.4.0

**Status:** active, 2026-12-25. `spec/SPEC_VERSION` is `0.4.0`; `0.3.0` is
`supported` on its frozen `vectors-0.3.0`, `wire-0.3.0` and `execution-0.3.0`
directories. Activation of a specification does not by itself publish a package or
upgrade an installed release.

The [0.4.0 specification record](https://github.com/axisvela/praxo-core/blob/main/spec/proposals/0.4.0/README.md)
and [scope manifest](https://github.com/axisvela/praxo-core/blob/main/spec/proposals/0.4.0/contract.json)
activate all three areas below for their declared scopes.

| Area | Activated scope | Verified evidence boundary |
| --- | --- | --- |
| Approval and final authorization | GOV4-01 through GOV4-03: final target/arguments, approval snapshot integrity, explicit edit reauthorization and matching history | Active and bound for all 31 Core implementations in the `0.4.0` release group through supported public Agent entry points. Each has 11 common vectors on real Agent paths plus edge coverage (the Go-only `on-tool-call` seam is not claimed by other implementations); newly bound waves were gated on live GitHub CI native suites and isolated packaged-artifact consumers with omission negative controls and restoration. MATLAB shares core code exercised under GNU Octave 11.3.0; native MATLAB is unverified. Only original activation/published tags exist on remotes; staged source tag bindings create no git tags |
| Portable configuration and MCP | CONFIG4-01 through CONFIG4-04 and MCP4-01 through MCP4-03: strict JSON, exact artifact contract binding, frozen tool identities, preflight, revision ownership and host-bound declarations | Active for 29 claimed implementations, of which 27 make a public release claim: first-party internal host in Go and Python (first-party claim true, public release claim false), and public native entry points in the other 27 public release claimants. Not claimed by TypeScript/Java (`notClaimedBy`). Claimants have 40-case manifest, 8 scenarios, MCP/lifecycle, native and isolated artifact checks; the legacy `0.3.0` loader accepts only `0.3.0` documents and rejects `0.4.0` documents |
| Governed delegation | DELEG4-01 through DELEG4-06: inherited policy, tool-scope narrowing, shared count budgets, immutable depth and cancellation | Active for 29 claimed implementations, of which 27 make a public release claim, with the same Go/Python internal first-party host and TypeScript/Java `notClaimedBy` boundary as configuration. Claimants have 17 native traces, real-Agent policy/budget inheritance, thread concurrency or documented native serial admission/task execution (for example MATLAB/Octave, Fortran and COBOL), native/artifact checks and omission evidence. Declared governed delegation is separate from the generic `SubagentManager` |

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
`spec/contract-0.4.0/config-manifest.json` pass native assembly in Go. The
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

### Batch-2 Public Native Implementations (Rust, C#, C, PHP, Ruby, Lua)

The six batch-2 implementations now target `SPEC_VERSION` `0.4.0` with public
native entry points for all three components, verified natively and from
packaged artifacts:

- Rust (`rust/v0.26.0`, `praxo-core` 0.26.0): `contract04::governance` runs all
  11 common vectors on real `Agent` paths; `contract04::config` and public
  `portableconfig` cover the 40-case manifest, 8 MCP scenarios and preflight/
  owned/borrowed lifecycle; `contract04::delegation` covers 17 traces, real
  Agent shared budgets and thread-based concurrency/cancellation. Packaged
  acceptance uses the `.crate` isolated consumer.
- C# (`csharp/v0.24.0`, `Praxo.Core` 0.24.0): `Praxo.Core.Config04`,
  `Praxo.Core.Delegation` and the public Agent path cover the 11 common
  governance vectors, 40-case config manifest, 8 MCP scenarios, lifecycle,
  concurrency/cancellation tests and packaged `.nupkg` consumer checks.
- C (`c/v0.29.0`, source 0.29.0): `include/praxo_config04.h` and
  `include/praxo_delegation04.h` provide public native config/MCP lifecycle and
  governed delegation, with 40 manifest cases, 8 scenarios, 17 traces, 11
  governance vectors, real Agent budget/cancellation tests and an installed
  package consumer compiled against installed headers and static library.
- PHP (`php/v0.26.0`, 0.26.0): `Praxo\Core\Contract04` provides public native
  governance, configuration/MCP preflight/lifecycle and Fiber-based delegation
  with 11/40/8/17 native coverage and packaged consumer checks.
- Ruby (`ruby/v0.25.0`, 0.25.0): `Praxo::Contract04` provides public native
  governance, config/MCP lifecycle and governed delegation with 11/40/8/17
  native coverage and installed-gem and standalone-package checks.
- Lua (`lua/v0.22.0`, rock 0.22.0-1): `praxo.contract04` provides public native
  governance, config/MCP lifecycle and governed delegation with 11/40/8/17
  native coverage and staged-package test execution.

Legacy `0.3.0` loaders and candidate bindings in these implementations remain
version-scoped to `0.3.0` and reject `0.4.0` documents.

### Expansion Waves Bound After Live CI Acceptance

The 12 remaining Core languages were bound into the `0.4.0` group only after live
GitHub CI native suites and isolated packaged-artifact consumers (including
omission negative controls and restoration) passed on each bound source tree:

- Wave A (`ba18a20be` native CI run): C++ (`cpp/v0.24.0`), D (`d/v0.21.0`), Nim
  (`nim/v0.21.0`), Objective-C (`objc/v0.21.0`), Zig (`zig/v0.22.0`),
  OCaml (`ocaml/v0.23.0`), Haskell (`haskell/v0.22.1`), V (`v/v0.21.0`).
- Wave B: Delphi / Free Pascal (`delphi/v0.22.0`).
- Wave C: Swift (`swift/v0.23.0`).
- Wave F1: Fortran (`fortran/v0.23.0`).
- COBOL wave: COBOL (`cobol/v0.20.0`, package `0.20.0`, GnuCOBOL native CI
  `cobol-conformance` with 11 governance common vectors, 40 manifest cases, 8
  scenarios, 17 delegation traces and 11 real-Agent delegation groups, plus
  `language/cobol/tests/run_spec04_artifact_consumer.py` native artifact and
  omission checks). COBOL and Fortran document native serial admission and
  serial task execution.

Exact per-language `nativeTests` and `artifactTests` are recorded in
`spec/proposals/0.4.0/contract.json` `components[].sourceEvidence` and bound tags
in `spec/implementation-bindings.json` `0.4.0`. All staged tags above are not
created by this integration and nothing is published to registries.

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
- `0.2.0` remains `supported` on `vectors-0.2.0` and `wire-0.2.0`. Only the 12
  bridge implementations in the `0.2.0` release group remain outside the `0.4.0`
  release group; they keep `SPEC_VERSION` `0.2.0` and select their own catalog
  entry and frozen directories. All 31 Core implementations are bound in the
  `0.4.0` release group (`SPEC_VERSION` `0.4.0`); the `0.3.0` group keeps its 31
  frozen tags resolving to `vectors-0.3.0`, and staged `0.4.0` source tags are
  recorded without creating git tags.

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
  the original four `0.4.0` activation tags keep governance-only public release
  claims (`governance: true`, `portable-configuration: false`,
  `governed-delegation: false`), because Go/Python config and delegation remain
  private first-party host modules (`internal/`, underscore-prefixed modules)
  and TypeScript/Java do not implement them. 27 source release tags claim all
  three capabilities as public native entry points (the six batch-2 tags, the
  nine earlier expansion tags, and the 12 latest CI-verified expansion tags);
  the 12 latest and other staged wave tags are bound in source without creating
  git tags or publishing to registries.
- **First-party `praxo-core` claims (`firstPartyPraxoCoreClaims`)**: Go and Python
  claim governance, portable configuration and governed delegation (composed in
  `praxohost` / `_candidate_host.py`, internal host rather than public release
  claim); TypeScript and Java claim governance only; the other 27 bound
  implementations claim all three through their public native entry points.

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
- Rust `.crate` (`scripts.release.rust_artifact_consumer`, `release-rust.yml`):
  verifies the packed crate in an isolated consumer, including the `0.4.0`
  config/delegation public entry points and governed allow/deny.
- C# `.nupkg` (`scripts.release.csharp_artifact_consumer`, `release-csharp.yml`):
  verifies the packed package in an isolated NuGet consumer, including `0.4.0`
  config assembly, governance and governed delegation smoke checks.
- C installed package (`tests/install_consumer.c`, `ci-native.yml`): compiles and
  runs against installed headers and `libpraxo_core.a`, exercising installed
  `Config04` and `Delegation04` entry points.
- PHP/Ruby/Lua standalone packages (`ci-php.yml`, `ci-ruby.yml`, `ci-lua.yml`):
  stage the split package and run its full native test suites (`tests/run.php`,
  `tests/run.rb`, `tests/run.lua`) inside the staged package, including all
  `0.4.0` fixtures and packaged consumer tests.

### Release Tags And Registry Publication (Not Created By Activation)

`implementation-bindings.json` keeps **every pre-existing release group unchanged**
(verified literally, `existingReleaseBindingsUnchanged: true` and
`noTagRebinding: true`). Go `go/v2.23.0`, Python `python/v0.25.0`, TypeScript
`typescript/v0.25.0` and Java `java/v0.25.0` remain in the `0.3.0` group and
resolve to `vectors-0.3.0`.

The `0.4.0` group contains all 31 Core implementation source tag bindings (the four
activation tags, the six batch-2 tags, and 21 additional verified source tags):

| Language | Source version | Source tag (bound to `0.4.0`) | `SPEC_VERSION` | Recorded published registry version |
| --- | --- | --- | --- | --- |
| Go | `v2.24.0` | `go/v2.24.0` | `0.4.0` | Go module proxy `v2.23.0` |
| Python | `0.26.0` | `python/v0.26.0` | `0.4.0` | PyPI `0.25.0` |
| TypeScript | `0.26.0` | `typescript/v0.26.0` | `0.4.0` | npm `0.25.0` |
| Java | `0.26.0` | `java/v0.26.0` | `0.4.0` | Maven Central `0.20.0` |
| Rust | `0.26.0` | `rust/v0.26.0` | `0.4.0` | crates.io `0.25.0` |
| C# | `0.24.0` | `csharp/v0.24.0` | `0.4.0` | NuGet `0.23.0` |
| C | `0.29.0` | `c/v0.29.0` | `0.4.0` | source `0.16.0` |
| PHP | `0.26.0` | `php/v0.26.0` | `0.4.0` | Packagist `0.24.0` |
| Ruby | `0.25.0` | `ruby/v0.25.0` | `0.4.0` | RubyGems `0.24.0` |
| Lua | `0.22.0-1` | `lua/v0.22.0` | `0.4.0` | LuaRocks `0.21.0-1` |
| C++ | `0.24.0` | `cpp/v0.24.0` | `0.4.0` | xmake `0.12.0` |
| COBOL | `0.20.0` | `cobol/v0.20.0` | `0.4.0` | not published to a package registry |
| D | `0.21.0` | `d/v0.21.0` | `0.4.0` | DUB `0.11.0` |
| Dart | `0.21.0` | `dart/v0.21.0` | `0.4.0` | pub.dev `0.20.0` |
| Delphi | `0.22.0` | `delphi/v0.22.0` | `0.4.0` | GitHub release (OPM listing unverified) `0.12.2` |
| Elixir | `0.25.0` | `elixir/v0.25.0` | `0.4.0` | Hex `0.24.0` |
| Erlang | `0.24.0` | `erlang/v0.24.0` | `0.4.0` | Hex `0.23.0` |
| Fortran | `0.23.0` | `fortran/v0.23.0` | `0.4.0` | not published to a package registry |
| Haskell | `0.22.1` | `haskell/v0.22.1` | `0.4.0` | Hackage `0.21.0` |
| Julia | `0.23.0` | `julia/v0.23.0` | `0.4.0` | not published to a package registry |
| MATLAB | `0.22.0` | `matlab/v0.22.0` | `0.4.0` | MATLAB File Exchange `0.10.0` |
| Nim | `0.21.0` | `nim/v0.21.0` | `0.4.0` | not published to a package registry |
| OCaml / Caml | `0.23.0` | `ocaml/v0.23.0` | `0.4.0` | not published to a package registry |
| Objective-C | `0.21.0` | `objc/v0.21.0` | `0.4.0` | not published to a package registry |
| Octave | `0.22.0` | `octave/v0.22.0` | `0.4.0` | Octave Packages `0.15.0` |
| Perl | `0.21.0` | `perl/v0.21.0` | `0.4.0` | CPAN (MetaCPAN index) `0.20.0` |
| PowerShell | `0.20.0` | `powershell/v0.20.0` | `0.4.0` | PowerShell Gallery `0.19.0` |
| R | `0.26.1` | `r/v0.26.1` | `0.4.0` | r-universe `0.25.0` |
| Swift | `0.23.0` | `swift/v0.23.0` | `0.4.0` | Swift Package Index `0.13.0` |
| V | `0.21.0` | `v/v0.21.0` | `0.4.0` | VPM `0.11.0` |
| Zig | `0.22.0` | `zig/v0.22.0` | `0.4.0` | not published to a package registry |

SDK manifests, `SPEC_VERSION` constants, API snapshots, `spec/languages.md`,
`registry-metadata.json` and `runners.json` reference these source tags. The
original activation tags and earlier published tags were created and released
separately; staged wave source tag bindings are recorded in source only. This
change creates no git tags for staged bindings and publishes nothing to
registries. Their `published_version` records remain at the previously published
versions above (`not published to a package registry` where never published).
The `0.3.0` group (31 tags, including the prior `0.3.0` tags of every Core
implementation) and the `0.2.0` group (12 bridge tags) remain unchanged.

All five `activation` gates in `contract.json` (`versionIsolation`,
`runnerInventories`, `errorMappings`, `releaseBindings`, `migrationReview`) are
`complete`. What remains outside contract activation is independent external
adoption, hosted real-model acceptance, and registry publication / git tag
creation for the staged source tag bindings recorded above.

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
