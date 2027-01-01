# Current Maintenance Baseline Evidence

**Status:** version-scoped maintainer evidence for named releases (recorded 2026-12-24 through 2026-12-30); this page records maintenance and STAB evidence for specific versions and is not a `1.0.0` release or production certification.
Active contract: `0.5.0` (activated 2026-12-30; see [0.5.0](../../reference/contract-0-5.md)); `0.4.0`, `0.3.0` and `0.2.0` are supported on frozen snapshots.
Historical 2026-12-24 runs used the working tree based on `00812fc5d` plus the
status, specification and test-harness changes; they do not verify an immutable
new release tag. Source checks added on 2026-12-27 use working tree
`6dcc4bef7` after verifying that the selected runtime source paths match the
source tags current on 2026-12-27 (`go/v2.25.0`, `python/v0.27.0`, `typescript/v0.27.0`,
`java/v0.27.0`); they remain revision-scoped maintainer evidence for those
versions, not verification of current `0.28.0` / Go `2.26.0` tags, an immutable-tag CI run or new STAB approval.

**Binding reconciliation: 2026-12-30.** The current inventory contains 153
`(language, releaseTag)` pairs: 12 bound to `0.2.0`, 31 to `0.3.0`, 13 entries
bound to `0.4.0` (COBOL and 12 Bridge/Sample snapshots), 30 Core entries bound to
`0.5.0`, and 67 retained historical `0.4.0` Core bindings. The twelve Bridge/Sample
snapshot tags, COBOL, the prior Core tags and C `c/v0.30.1` patch tag exist on
origin; all 30 current Core source tags, including patch tags for C#, Dart,
Elixir, Lua, Perl and R, are pushed. Objective-C CocoaPods patch `objc/v0.22.1`
is also pushed. This
metadata/tag check does not refresh the historical runtime or STAB results below.

## Current-Source Checks (2026-12-27)

Working-tree revision `6dcc4bef7`; core runtime paths under `language/go/{pkg,internal,contract04}`,
`language/python/praxo`, `language/typescript/src` and `language/java/src/main`
had no runtime-source diff from their 2026-12-27 source tags (`language/go/contract04/README.md`
was the only path difference at that check). Local Windows toolchains: Go `go1.23.4`, Python
`3.14.6`, Node `24.18.0`, JDK `25.0.5` (Java compile target 21).

| Implementation | Command | Result | Limits |
| --- | --- | --- | --- |
| Go | `GOWORK=off go test ./...`; `GOWORK=off go vet ./...`; `GOWORK=off go build ./...` | full test suite passed; vet/build passed | source/tag runtime paths match at the 2026-12-27 check; examples/docs may differ from tag; not immutable-tag CI; race/fuzz not rerun in this refresh |
| Python | `python -m unittest discover -s tests -q`; `python conformance/run.py`; `python api-snapshot.py --check`; `python api-signatures.py --check` | 300 tests OK, 6 skipped; conformance/API snapshots current | skips are the existing optional KELIVELA dependency and Go-only governance seam; Windows local behavior only |
| TypeScript | `npm test`; `npm run build`; `npm run api:check`; `npm run conformance` | 275 tests: 274 pass, 1 skipped; build, API snapshots and conformance passed | existing Go-only governance seam skip; Windows local behavior only |
| Java | offline `mvn -q -o -DskipTests test-compile` (stdin redirected from NUL) | compile passed | offline compile passed; specific JVM launcher / Spring-Mockito tests hang on local Windows and require the documented launcher workaround (such as the recorded `jdiagtest.exe` launcher); local `service-desk` 8/8 tests and CI Java 21 test suites have passing records; this row itself is compile evidence, not new Java 21 runtime or Maven Central payload acceptance |

These checks refresh regression evidence for their recorded 2026-12-27 revisions
only. They neither grant nor revoke STAB gates: STAB status is version-scoped in
the STAB-01 through STAB-09 table below, where Python `0.27.0` and TypeScript
`0.27.0` passed review on 2026-12-27, the Go `v2` maintenance scope at that
revision passed, and Java STAB-07/08 remain `pending`.

## Published-Package Upgrades

Each driver creates an isolated consumer, resolves the documented published
versions, checks allow/deny and preserves consumer source bytes across upgrade.
Go has no module replacements. Python and TypeScript do not import checkout
runtime source. These are maintainer consumers, not independent adoption.

| Implementation | Versions | Command, with `PRAXO_UPGRADE_BASELINE` set to the old version | Result |
| --- | --- | --- | --- |
| Go | `v2.22.0` -> `v2.23.0` | `python -m unittest scripts.consumers.go.test_go_upgrade -v` | pass; allow/deny, governed negatives, dependency graph, vet/build/run |
| Python | `0.24.0` -> `0.25.0` | `python -m unittest scripts.consumers.python.test_python_upgrade -v` | pass; published wheel installation, allow/deny, compatibility and governed checks |
| TypeScript | `0.24.0` -> `0.25.0` | `python -m unittest scripts.consumers.typescript.test_typescript_upgrade -v` | pass; npm installation, dependency identity, allow/deny and governed checks |
| Java | `0.19.0` -> `0.20.0` | `python -m unittest scripts.consumers.java.test_java_upgrade -v` | pass; Maven artifacts, unchanged starter, allow/deny and governed checks |

Windows toolchains: Go `1.25.0` selected automatically by the `1.23.4` bootstrap
with `GOTOOLCHAIN=auto`, Python `3.14.6`, Node `24.18.0`, JDK `25.0.5`
and Maven `3.9.10`. The Java compilation target is 21, not a Java 21 runtime test.
Minimum-runtime and other-platform acceptance is not inferred from these runs.
The baseline override selects an exact published version; omitting it preserves
the existing historical test baseline.

### Current Published-Package Upgrades (2026-12-27)

Each run uses an isolated consumer, an exact previous published version, no
source/checkout replacement, and the current published version from the registry.

| Implementation | Versions | Command | Result |
| --- | --- | --- | --- |
| Go | `v2.24.0` -> `v2.25.0` (new module path) | `PRAXO_UPGRADE_BASELINE=v2.24.0 python -m unittest scripts.consumers.go.test_go_upgrade -v` | pass; unchanged consumer, no replacements, governed checks. Fixed stale `consumer-go/main_test.go` and `go.sum` pins from `v2.24.0` to `v2.25.0`; `check_consumer_pins` now checks both statically |
| Python | `0.26.0` -> `0.27.0` | `PRAXO_UPGRADE_BASELINE=0.26.0 python -m unittest scripts.consumers.python.test_python_upgrade -v` | pass; published wheel install, allow/deny, compatibility and governed checks |
| TypeScript | `0.26.0` -> `0.27.0` | `PRAXO_UPGRADE_BASELINE=0.26.0 python -m unittest scripts.consumers.typescript.test_typescript_upgrade -v` | pass; npm install, dependency identity, allow/deny and governed checks |
| Java | Maven Central `0.20.0` -> release-window-selected stable Java source version (minimum `0.28.0` or a later reviewed candidate; early-2027 window) | not rerun for a new Central version; historical `0.19.0` -> `0.20.0` evidence remains | the earlier `0.27.0` Central pin is superseded by `java/v0.28.0`; Maven Central distribution remains `0.20.0` by owner decision, and the exact target version is chosen at the release window (acceptance: upgrade from Central `0.20.0` to that exact version plus STAB-07/08 payload re-verification) |

These are maintainer consumer checks for the named version pairs, not independent
adoption or a general upgrade guarantee.

**Historical pre-activation candidate context (2026-12-24):**

At the pre-activation checkpoint on 2026-12-24 (uncommitted working tree on
`00812fc5d`, when `SPEC_VERSION` was still `0.3.0` and `0.4.0` was a proposal),
source checks also passed Go `internal/spec`, Python and TypeScript
conformance/parity, and Java conformance/parity, together with shared governance
proposal tests. Go ran its declared hook seam; Python, TypeScript and Java
explicitly skipped the unsupported Go-only seam, not a common approval-integrity
vector. These were active `0.3.0` and proposal checks at that date, not `0.4.0`
activation; `0.4.0` was activated later on 2026-12-24 with `2.24.0`.

At that pre-activation checkpoint, the internal Go candidate also had shared
configuration/delegation replay, bounded resource-ownership tests and isolated
real-transport MCP tests against fake stdio/HTTP servers. Private Python
candidates also passed the 17 delegation traces and eight configuration cases
natively, and a local three-way cross-check reported `matched`. See the
[candidate evidence](../../reference/contract-0-4.md). These are historical
pre-activation source checks, not a new published Go payload or an additional
completed STAB gate; the release-upgrade evidence above remains version-scoped.

## Old-Contract Regression Across Local Runtimes

On 2026-12-24 (uncommitted working tree on `00812fc5d`), `SPEC_VERSION` remained
`0.3.0` and `implementation-bindings.json` had no uncommitted changes: 31 releases
bound to `0.3.0`, 12 to `0.2.0` and zero to `0.4.0`. `git diff` on `spec/vectors`,
`spec/wire`, `spec/execution`, `spec/vectors-0.2.0` and `spec/wire-0.2.0` is empty
relative to HEAD. Python and TypeScript `select_vectors` reject `proposed`
contracts, and `check_implementation_bindings` rejects release bindings to
`proposed` versions. `check_contract_versions` now also rejects `active` or
`supported` `vectors` or `wire` directories under `spec/release-records/`, with tests.

Local native conformance and API/self-test suites passed for **30 of the 31**
`0.3.0` release bindings: C (`ctest` 39/39 plus `api-snapshot.py --check`), C#
(conformance `--check-api`, `Praxo.Conformance`, `Praxo.Tests`), C++ (`ctest` and
`api-snapshot.py --check`), COBOL, D (conformance binary, native tests, API
snapshot), Dart (conformance, API snapshot, tests), Delphi (`fpc` build,
`run-tests.py`, API snapshot), Elixir (conformance, tests, API snapshot), Erlang,
Fortran (`run-tests.py` including 63 vectors in 11/11 groups, API snapshot), Go
(`internal/spec` and `pkg/...`), Haskell, Java (offline Maven compile, API
snapshot/signature checks, `conformance.Run` via `jdiagtest.exe`), Julia (`--compile=min`
conformance, API snapshot, `test/runtests.jl`), Lua, Nim (compiled and executed
`all spec vectors passed` locally), OCaml (MSVC plus DkML `run-tests.py` and API
snapshot), Objective-C (MSYS2 clang, 1367 checks, 0 failures), Octave, PHP, Perl,
PowerShell (`run.ps1` under `pwsh` 7.7.1), Python (conformance, parity, API
snapshot/signature, 295 unit tests), R, Ruby, Rust (`cargo test --offline`,
conformance binary, API snapshot), Swift (`run-windows-contract-tests.ps1` real
Windows XCTest runner and API snapshot), TypeScript (build, conformance, API
check, five test files), V (conformance and API snapshot), and Zig (conformance,
four `zig test` suites and API snapshot).

- **MATLAB native was not run**: MATLAB is not installed on this workstation. The
  Octave runtime passed the shared `matlab-octave-core` suites; this is not claimed
  as MATLAB verification.
- Swift verification used the repository's targeted Windows XCTest script, not a
  macOS `swift test` or full SwiftPM build. Octave's CMake/MinGW and FPC were local
  toolchains; these are Windows source runs, not cross-platform artifact acceptance.

Of the 12 `0.2.0` release bindings, **7 passed locally**: Lisp (`SBCL` bridge tests
via Go `praxo-bridge` reporting `specVersion=0.2.0`), TCL and Prolog bridges,
Shell (`praxo-bridge.sh` against Go `praxo-bridge`), JavaScript
(`node examples/sample.mjs`), F# and Visual Basic (.NET samples). The remaining
**5 were not executed**: Kotlin, Scala, Groovy, Clojure and OpenCL. Their READMEs
state they are samples consuming Java Core or C Core, not independent contract
implementations; Java Core and C Core conformance above passed, but the sample
compilers (`kotlinc`, `scalac`, `groovyc`, `clojure`) and OpenCL headers/libraries
are not installed on this workstation.

An initial parallel batch had 12 failing suites, all traced to local execution
conditions rather than contract assertions: concurrent .NET jobs locking
`Praxo.Core.dll` or writing overlapping `obj/` files, C/C++ single-threaded example
builds exceeding 300s, Windows relative executable resolution against the parent
cwd, Windows PowerShell 5.1 versus required `pwsh` 7.4, missing `cmake` on PATH for
Fortran's RE2 bridge, and `cmd`/MSVC environment quoting and `Path` casing for OCaml.
After serializing .NET builds, using absolute executable paths and passing the
proper environments, all 12 reruns passed in full.

That historical regression alone did not complete `0.4.0` activation isolation.
Since then, the `0.4.0` activation change froze `0.3.0` on `vectors-0.3.0`,
`wire-0.3.0` and `execution-0.3.0`, updated `spec/SPEC_VERSION` to `0.4.0`,
completed error mapping review, `runnerInventories` (the historical pre-activation snapshot
recorded 47 `(language, releaseTag)` pairs; later expansion snapshots recorded 53
and 62 pairs, before the current 153-pair inventory above), additive `0.4.0`
release bindings for new source tags (leaving all prior
bindings unchanged), migration review and declared-scope native/artifact checks
(`spec/release-records/0.4.0/contract.json` `activation` gates are all `complete`). This
specification activation is distinct from framework/SDK `1.0` readiness decisions,
which are reviewed independently per implementation and per version as recorded
in the version-scoped STAB-01 through STAB-09 table below; contract activation
neither grants nor revokes those STAB results.

## STAB-01 Through STAB-09

**Readiness review: 2026-12-27 (historical, version-scoped to `0.27.0`).** At that
dated review, Python `0.27.0` and TypeScript `0.27.0` passed STAB-01 through
STAB-09 for their declared `0.4.0` scope and were recorded as ready for a
separate `1.0` release decision. That review did not bump versions, publish
packages (`1.0.0` was not released) or create a response-time SLA. Go remained
on its `v2` line without a new `1.0` designation; its maintenance-scope evidence
at that revision passed. Java `0.27.0` source scope passed STAB-01 through
STAB-06 and STAB-09; artifact and delivery gates (STAB-07/08) remained pending
because Maven Central serves `0.20.0` and `0.27.0` Central distribution was
deferred (that `0.27.0` pin has since been superseded by `java/v0.28.0`). No
historical matrix is relabelled.

Maintainer acceptance (2026-12-27 record): `MAINTAINERS.md` names AxisVela as
maintenance owner; project-owner direction on 2026-12-27 selected Python and
TypeScript `0.27.0` for the `1.0` readiness review, kept Go on its `v2` line and
deferred Java Maven Central distribution. This accepted the selected scope for
that version-scoped readiness review, not production certification, a
`1.0.0` release or a response-time SLA.

**1.0 baseline decision (2026-12-30, owner ruling):**

Python `0.27.0` and TypeScript `0.27.0` keep their 2026-12-27 all-pass STAB result
as their version-scoped historical "ready for a separate 1.0 release decision"
review record; no `1.0.0` was published. Current `0.28.0` is **not an approved
`1.0` candidate**: after the `0.27.0` review it added read-only execution
correlation and tightened policy/delegation lifecycle, and the project is next
going to activate contract `0.5.0` (Execution Correlation Profile), introduce
cross-process propagation and remove the legacy `SubagentManager`, converging on
a unified governed delegation engine. Releasing `1.0.0` now would immediately
force a breaking `2.0.0` upgrade when those public APIs are removed. Therefore
the formal decision is: **the next `1.0` readiness review is placed on the
stable API baseline after `0.5.0` and the unified delegation engine land**,
reviewed independently for each implementation. Current `0.28.0` is handled
only under the maintenance baseline for regression and published-package
consumer verification. The `0.28.0` STAB status **cannot be inherited directly**
from `0.27.0`; the columns in the table below stay version-scoped labels
(`Python 0.27.0`, `TypeScript 0.27.0`, `Java 0.27.0 source scope`, and
`Go v2 maintenance scope`).

**Java early-2027 Maven Central ruling (2026-12-30):** the fixed `0.20.0 -> 0.27.0`
target pin is superseded by `java/v0.28.0`. The early-2027 Maven Central
publication target is **the stable Java source version selected at the release
window (minimum `0.28.0` or a later reviewed candidate)**. Its acceptance
baseline is uniformly the upgrade from Maven Central `0.20.0` to that exact
published release version plus STAB-07/08 retrieval payload re-verification.
STAB-07 and STAB-08 remain `pending` until an immutable new version has been
retrieved from Maven Central and its payload verified.

Version-scoped STAB columns (2026-12-27 review evidence; **not** inherited by `0.28.0`):

| Gate | Go v2 maintenance scope | Python 0.27.0 | TypeScript 0.27.0 | Java 0.27.0 source scope | Evidence and remaining limits |
| --- | --- | --- | --- | --- | --- |
| STAB-01 Contract/scope | pass | pass | pass | pass | Sources bind `SPEC_VERSION` `0.4.0` with 11 vectors and declared public configuration/MCP and delegation scope; limitations are in the language matrix/support pages. Java source tag is `java/v0.27.0`; registry distribution is separate |
| STAB-02 Governance | pass | pass | pass | pass | `0.4.0` common vectors on real Agent paths; explicit Policy/scope, empty None scope and approval-integrity negatives pass in the current-source suites and isolated artifacts (Python wheel, TypeScript tarball, Go module zip, Java CI self-tests) |
| STAB-03 Errors | pass | pass | pass | pass | Error classification and safe-default suites include native causes, deadline/cancellation mapping, fail-closed policy errors and disclosure boundaries; full current-source suites pass (Go full test, Python 300 tests/6 skipped, TypeScript 275/1 skipped, Java CI self-tests) |
| STAB-04 Lifecycle | pass | pass | pass | pass | Streaming middleware, final-call/history consistency, batch failure, cancellation, terminal ordering and cleanup suites pass in current-source tests and owner CI |
| STAB-05 API | pass | pass | pass | pass | `0.26.0 -> 0.27.0` main API snapshots differ only in the version header; the separate public `contract04` snapshot is current; Go `2.24.0 -> 2.25.0` `pkg/...` snapshot is unchanged; Java `0.26.0 -> 0.27.0` snapshot differs only in the header. API snapshot/signature checks pass |
| STAB-06 Runtime | pass | pass | pass | pass | Python CI run `52120818085` passed Ubuntu/Windows/macOS on Python 3.11/3.12; Java run `52120818191` passed Ubuntu/Windows/macOS on Java 21 plus Ubuntu 23; Go run `52120818223` passed Ubuntu/Windows/macOS plus race/fuzz/quality; TypeScript run `52120818039` failed one macOS source-runtime fixture-startup timeout, fixed in the test, local post-fix suite passed 274/1 skipped, and current-run Ubuntu/Windows source-runtime plus macOS Node 20/22 consumer jobs passed. Replacement macOS source-runtime jobs remained queued/cancelled by hosted-runner allocation (not a test failure); this is recorded as an external CI-runner limitation, not a code failure |
| STAB-07 Artifact | pass | pass | pass | pending | Go module zip omission/consumer check passed and published module upgrade `v2.24.0 -> v2.25.0` passed; Python candidate wheel isolation/omission check passed and published `0.26.0 -> 0.27.0` upgrade passed; TypeScript npm tarball governance check passed and published `0.26.0 -> 0.27.0` upgrade passed; Java retrieval of a new immutable Maven Central payload (release-window-selected version, minimum `0.28.0`) remains unavailable pending publication, and STAB-07 stays `pending` until that payload is retrieved and re-verified |
| STAB-08 Delivery | pass | pass | pass | pending | Release workflows for the reviewed 2026-12-27 source passed (Go module/`go/v2.25.0`, Python `0.27.0` PyPI, TypeScript `0.27.0` npm); PyPI 0.27.0 is MIT with no runtime dependencies and wheel/sdist hashes `2777f8ff...`/`4505c78c...`; npm 0.27.0 is MIT with Node `>=20` and shasum `176a0fe6...`; release notes, pins, generated docs and license checks pass. Java Maven Central remains at `0.20.0`; the `0.27.0` target pin is superseded by `java/v0.28.0`, and Central delivery targets the release-window-selected version (minimum `0.28.0` or a later reviewed candidate) |
| STAB-09 Maintenance | pass | pass | pass | pass | `MAINTAINERS.md` names AxisVela; support scope and migration policy are documented; selected Python/TypeScript readiness scope accepted by owner direction on 2026-12-27; Java distribution remains deferred without changing maintenance ownership |

STAB status remains implementation-specific and version-specific. The passes
above belong to the named 2026-12-27 review scopes (`Python 0.27.0`,
`TypeScript 0.27.0`, `Java 0.27.0 source scope` for STAB-01..06/09, and `Go v2
maintenance scope` at that revision). Under the 2026-12-30 baseline decision,
`0.28.0` is not an approved `1.0` candidate and does not inherit the `0.27.0`
Python/TypeScript STAB pass; Go stays on its `v2.x.y` line; Java completes the
early-2027 Central step only when upgrade from Central `0.20.0` to the exact
release-window-selected version and STAB-07/08 retrieved-payload re-verification
pass.

## Spring Boot And Candidate JAR

`scripts.consumers.java.test_java_service_desk_upgrade` copies the actual Spring
Boot service-desk source into a temporary project. Published `0.14.0` and
`0.20.0` both pass eight host/provider tests plus a ninth exact runtime JAR
identity check. Source bytes are unchanged; each phase uses `clean test`.
Provider tests use loopback stubs, not a hosted model. No remediation effects,
SSO, real ticket system or production database are claimed.

A separately built final Java candidate `0.25.0` passed
`scripts.release.java_artifact_consumer` outside checkout, including required
payload entries, governed construction, allow/deny and an unchanged starter
binary compiled against published `0.20.0`. This local `0.25.0` digest is a
historical record; it is not rewritten as the `0.26.0` candidate digest.

| Artifact | SHA-256 |
| --- | --- |
| Published baseline `praxo-core-0.20.0.jar` | `84fa9942860acb8b44903904a2fa3536468df8d850b4faa99c609a748a6633bd` |
| Historical local candidate `praxo-core-0.25.0.jar` | `9c6644d6b25051eb0524cc2833df91072714c47fdd56a75d2deb6aaf2e712c44` |

The historical `0.25.0` candidate passed nine Spring Boot host checks through
`scripts.release.java_service_desk_candidate`. It used an isolated candidate
repository and a separate Maven cache; the runtime identity test checked the
loaded JAR version, filename and SHA-256. The existing cache is read only as a
dependency source, not a source-checkout fallback.

For the current `java/v0.26.0` source candidate, GitHub Actions run
`51606184975` (`release-java`) completed its `build` job, including the sealed
final payload step that runs `java_artifact_consumer` and
`java_service_desk_candidate`; the `publish` job was skipped because the
dispatch used `target=build-only`. Maven Central still publishes `0.20.0`, and
hosted-provider acceptance plus retrieval of a newly published immutable payload
remain pending.

## Independent Consumer

Not run. Existing issues #30 through #33 remain the tracking surface. Use the
[consumer validation template](../../guides/consumer-test-template.md)
to record the independently selected task, exact installed artifact, allow/deny,
failures, assistance and a later upgrade or continued use. Do not count the
temporary projects above as an external consumer.
