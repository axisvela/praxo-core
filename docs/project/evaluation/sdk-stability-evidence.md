# SDK Stability Evidence

**Status:** public evidence summary; historical baseline 2026-12-05, Java/Python
candidate follow-ups 2026-12-08. Contract `0.3.0` was active at that historical
baseline; the current active contract is `0.4.0`. Historical `0.2.0` evidence and
the dated local `0.3.0` candidate checks remain separate.
This page does not publish a new SDK version or claim release acceptance.
Gate definitions are in [SDK Stability Acceptance](../../contributing/sdk-stability.md).

For the 2026-12-27 STAB-01..09 readiness review (Python and TypeScript ready
for a 1.0 release decision; Go remains on v2; Java source gates complete with
Maven Central distribution pending) and current upgrade/artifact evidence, see
[Current Maintenance Baseline](maintenance-baseline.md).

Historical baseline revision: `1ed0f3079c5374034ef9faf7719346b8f769ef7f`. All CI workflows passed
for that revision. Its evidence below is repository and packaged-artifact evidence,
not independent production verification.

## Java Candidate Follow-up (2026-12-08) {#java-candidate-review-2026-12-08}

Local working-tree review based on `c0991cd1861cdb0599641aef1b2f3895f1d9cf77`,
including the proposed conformance-checker and release-tooling changes. This is
not verification of the immutable `java/v0.15.2` tag or a Maven Central artifact.
The historical matrices below retain their original scope and are not promoted.

| Area | Result | Scope and remaining limits |
| --- | --- | --- |
| Source contract/API | pass at local scope | Conformance vectors, parity, inventory negative controls, API snapshot and signatures pass. Windows CRLF snapshots previously produced false stale reports; normalizing CRLF resolves this without changing the snapshots or public API. Signature-drift and newline negative controls pass. |
| Governance/error/lifecycle | pass at tested scope | Governance, safe-default flags, error classifier, lifecycle contract, cancellation, final authorization, HITL and streaming self-tests pass. A parallel failure cancels outstanding work but projects a cancellation outcome for every started sibling; the lifecycle contract test now forces this path and passed 20 consecutive local runs. The separate governance-candidate fixture reports four passes and one unsupported post-approval hook seam, not five passes. |
| Candidate artifact | pass at local scope | `praxo-core-0.15.2.jar`, SHA-256 `a5c5f29e5e3e58b5917b968238e37cb076e7a5b2a2897767c86f89d9572a950b`, compiles/runs an isolated consumer against only the copied JAR. It checks exact SDK version, allow/deny effects, missing policy/scope rejection and explicit None advertisement/invocation denial. Removing LICENSE or ToolScope, providing a wrong version, and substituting blanket model denial all fail as expected. |
| Published upgrade/service desk | pass for recorded versions | Existing cached Maven artifacts `0.3.0` -> `0.14.0` pass unchanged-consumer upgrade checks; the `0.14.0` service-desk consumer passes review/deny with zero execution effects. No new registry fetch is established. |
| Candidate binary upgrade | pass for the named-scope starter | The unchanged published-package starter is compiled once against cached `0.14.0`, SHA-256 `035b0c34e0340345b0da9f2692c03167f709ee446342d74bc297bfbf3f7dda67`, then the same compiled consumer runs against baseline and candidate JARs separately. Both verify one allowed effect and denied zero effects. This covers explicit policy/named AllowedTools usage, not all API compatibility or intentional default migrations. |
| Runtime/release acceptance | pending beyond local scope | Windows JDK 25.0.5, Maven 3.9.10, Java 21 compilation target and an existing local launcher workaround. This is not Java 21 runtime, other-platform, hosted-provider or production evidence. The initial hosted run executed the new checks and exposed the parallel batch outcome gap above. Hosted `java-conformance` passed on the fix at `ba20b366` (run `47960760101`); broader portfolio checks may still be pending. |

The candidate was rebuilt after the conformance and batch-outcome fixes; earlier local
artifacts had different digests and are not the artifact named above. Full
STAB-01 through STAB-09 acceptance still requires a selected stable API/legacy
retention decision, migration review beyond the scoped starter, declared minimum
runtime/platform evidence and retrieved published-payload acceptance. No SDK
version, support scope or maturity label changes here.

## Python Candidate Follow-up (2026-12-08) {#python-candidate-review-2026-12-08}

Local working-tree review based on `c0991cd1861cdb0599641aef1b2f3895f1d9cf77`,
including the proposed Python packaging and test-harness changes. Source is
`0.15.0`, contract `0.3.0`; these locally built artifacts are not verification
of the immutable `python/v0.15.0` tag or a published PyPI `0.15.0` artifact.

| Area | Result | Scope and remaining limits |
| --- | --- | --- |
| Source contract/API | pass at local scope | Python 3.12.8 conformance, parity, symbol snapshot and signature snapshot pass without regenerating API baselines. Native suite: 154 tests, six explicit skips (one unsupported approval-hook seam and five unavailable optional KELIVELA tests), no failures. |
| Redirect evidence | pass at fixture scope | Initial Windows connection-abort failures exposed a fixture that closed unread POST bodies. Fixtures now consume bodies, count original provider requests and capture redirected GET as well as POST. Each provider must specifically report cross-origin rejection; an unrestricted redirect reaches the capture server as a negative control. No provider runtime behavior was changed. |
| Installed governance | pass at tested scope | Wheel consumers run outside checkout in clean virtual environments using isolated Python. Missing Policy/scope and explicit None are tested, together with allowed effects, denied zero effects, actual tool authorization, exact code/distribution version, MIT metadata and license presence. Legacy-only and blanket-model-denial false greens are rejected by smoke regression tests. |
| Wheel/sdist | pass at local scope | Both artifacts pass Twine checks; every runtime Python file agrees between wheel and sdist. A fresh wheel built from the sdist also passes isolated starter, governance, installed conformance and parity. Required-runtime-file removal is rejected before execution and is connected to the release workflow. |
| Build environment | scoped result | Built with existing Python 3.14, setuptools 83.0.0 and packaging 26.2; installed/runtime checks use Python 3.12.8 on Windows. The old setuptools lower bound did not support the SPDX license string; build-only requirements now declare setuptools >=77.0.3 and packaging >=24.2. Runtime dependencies remain empty. This does not verify the minimum build-tool versions or Python 3.11 runtime. |
| Upgrade/distribution | pending | PyPI `0.14.0` metadata was observable, but local pip/curl artifact retrieval attempts timed out. No published-baseline install or `0.14.0` -> candidate upgrade is claimed. The unchanged starter passes against the candidate alone. New release-workflow checks have not been run in hosted CI in this review. |

| Local candidate artifact | SHA-256 |
| --- | --- |
| Direct wheel `praxo_core-0.15.0-py3-none-any.whl` | `6eb53054b16de3060162ec06060d4f18fa3cfa8ab238810db26f05b7eaf89c57` |
| Source distribution `praxo_core-0.15.0.tar.gz` | `87c250a148abf2bbe514829d161325d09f3757f349398e05bdac09988b1babe6` |
| Wheel rebuilt from that source distribution | `c07dee13c44e822ed4796a7aa3d6967ded1dc8e1f3abf79790cb88349836a52a` |

These are the final local builds after the README and smoke updates, not earlier
intermediate hashes or a byte-reproducible-build claim. Full 1.0 acceptance still
requires stable API/legacy retention review, published-to-candidate migration,
the declared runtime/platform evidence and retrieved published-payload acceptance.
No SDK version, support scope, maturity or historical matrix is promoted here.

## TypeScript 0.15.1 Page Patch Follow-up (2026-12-08) {#typescript-candidate-review-2026-12-08}

Candidate source is `0.15.1`, a documentation-only patch prepared after the
published `0.15.0` release. Contract is `0.3.0`. The npm README order now leads
with install and a five-minute quickstart, compresses adapters, and moves
community links to the footer; governance and embodied-AI discovery keywords
were added. No exported TypeScript API change is claimed.

| Area | Result | Scope and remaining limits |
| --- | --- | --- |
| Source contract/API | pass at local scope | Build, conformance/parity, API symbol and signature snapshots pass. Native suite: 140 tests, 139 pass, one unsupported approval-hook seam skip, no failures. The exported symbol set is unchanged from `0.15.0` and `0.13.2`; signature comparison differs only in API/SPEC/SDK version metadata. |
| Installed governance | pass at tested scope | The packed tarball installs outside the checkout in an isolated consumer. Smoke checks exact SDK/distribution version, MIT metadata and license, governed construction, missing policy/scope rejection, explicit None scope, actual tool authorization, allowed effect and denied zero effect. |
| Baseline upgrade | pass for the starter | Published `0.15.0` tarball SHA-256 `4df3f16f35a8ee1200827797596f487460f848855f232d4e20dc87dbbac30d89` and candidate `0.15.1` SHA-256 `a119ac06b95c9c65e6c15e98944c2f26702140f0a458d48304f8fee1b9a7a904` run the unchanged starter with allow and deny checks. The prior `0.13.2` -> `0.15.0` baseline evidence remains separate. |
| Runtime/release | pass for candidate runtime; publication pending | The `typescript-source-runtime` matrix covers candidate-source build, API, conformance and native tests on Node 20/22 across Ubuntu, Windows and macOS; the 0.15.0 run `48046625414` passed, and the 0.15.1 rerun is recorded in its PR. Local Windows Node 22.13.0 and Node 24.18.0 pass the full suite. |

Published `0.15.0` was retrieved from npm and its exact tarball was installed
outside the checkout; the unchanged `0.13.2` -> `0.15.0` upgrade passed. The
`0.15.1` page patch is not yet published. A 1.0 review remains a later step;
error/deadline/native-cause scope and final publication acceptance are still
open. No support-scope, maturity or 1.0 approval is claimed here.

## C# Candidate Follow-up (2026-12-08) {#csharp-candidate-review-2026-12-08}

Local working-tree review based on `9f77b969` after PR #207. Source is `0.15.1`,
contract `0.3.0`; this is not verification of the immutable `csharp/v0.15.1` tag
or a published NuGet `0.15.1` artifact.

| Area | Result | Scope and remaining limits |
| --- | --- | --- |
| Source contract/API | pass at local scope | Release build, conformance vectors, API snapshot, 172 native tests, governance-candidate checks (four pass, one unsupported approval-hook seam) and error classifier pass. The README incorrectly advertised `SPEC_VERSION` `0.2.0`; it now distinguishes current source `0.3.0` from published `0.14.0` and documents the governed-default migration. |
| Candidate artifact | pass at local scope | `Praxo.Core.0.15.1.nupkg`, SHA-256 `98d90d6c455561b69e0902834cc7c5b9d9523a64a58f217fbbf13a818f20dd39`, has the required nuspec, DLL, README, registry and discovery files plus Praxo.Core identity, exact version and MIT expression. An isolated consumer installs only from the local package source and verifies governed allow/deny, missing Policy/Scope rejection, explicit None scope with no tools, denied zero effects and exact informational version. Removing the DLL is rejected before dotnet runs. |
| Baseline migration | pending | The published `0.14.0` starter uses `AllowedTools` and is not source-compatible with governed `0.15.1` without adding `Scope` or `AgentOptions.Legacy`. The baseline package download timed out locally, so no unchanged-source upgrade is claimed; the migration note now states the required change. |
| Runtime/release | pending beyond local scope | .NET 8.0.428 on Windows. This is not other-platform, hosted-provider or production evidence. The release workflow now runs the isolated nupkg consumer, but the new preflight has not run in hosted CI. |

The candidate was rebuilt after the README and migration-note updates; earlier
local nupkg hashes are superseded. Full 1.0 acceptance still requires stable
API/legacy retention review, a published-baseline migration run, declared
runtime/platform evidence and retrieved published-payload acceptance. No SDK
version, support scope or maturity label changes here.
## Rust Candidate Follow-up (2026-12-08) {#rust-candidate-review-2026-12-08}

Local working-tree review based on `9f77b969` on the Rust readiness branch.
Source is `0.15.0`, contract `0.3.0`; this local crate is not verification of the
immutable `rust/v0.15.0` tag or a published crates.io `0.15.0` package. crates.io
continues to publish `0.14.1`.

| Area | Result | Scope and remaining limits |
| --- | --- | --- |
| Source contract/API | pass at local scope | `cargo test --locked` and `cargo test --locked --features http-ureq` pass. The conformance binary reports all spec vectors passed, and the API snapshot/parity check passes. An initial snapshot check overlapped another Cargo process and hit a file lock; rerunning it alone passed. The README now distinguishes source `0.15.0` / `SPEC_VERSION` `0.3.0` from published `0.14.1` / `0.2.0`. |
| Installed governance | pass at tested scope | The packaged crate is extracted outside the checkout and used as a path dependency by an isolated consumer. It checks exact SDK and `SPEC_VERSION` values, MIT metadata and license, governed construction, missing-policy and missing-scope rejection, explicit None scope with no tools exposed, an allowed effect, and a deny path with zero effects. Required-file omissions are rejected before Cargo runs; this is a local artifact, not a registry install. |
| Baseline upgrade | pass for the starter | `praxo-core-0.14.1.crate` SHA-256 `521b2663cb77a1dbca3ef6e52633fc588422a4d3814ee5fcd8c2242e7d721788` and candidate SHA-256 `0562f5d1509308a16e1bfe9a42e2cfc0414c31a370c617d72439032a5c6237da` both run the unchanged starter with allow and deny checks. This covers explicit `allowed_tools` plus policy usage, not all API compatibility or intentional default migrations. |
| Runtime/release | pending beyond local scope | rustc/cargo 1.96.0 on Windows. This is not the declared Rust 1.80 minimum, the recorded Ubuntu-only CI matrix, other platforms or production evidence. The new packaged-crate preflight has not run in hosted CI in this review. |

Full 1.0 acceptance still requires stable API/legacy retention review, a broader
published-to-candidate migration review, declared minimum-runtime/platform
evidence and retrieved published-payload acceptance. No SDK version, support
scope or maturity label changes here.

## Go v2 Maintenance Candidate Follow-up (2026-12-08) {#go-v2-candidate-review-2026-12-08}

Local working-tree review based on `9fc953e9`. Source is `2.15.0`, contract
`0.3.0`; Go remains on the `v2` module line and is not a 1.0 candidate. The
registry baseline remains `v2.14.0`, which retains `0.2.0`.

| Area | Result | Scope and remaining limits |
| --- | --- | --- |
| Source contract/API | pass at local scope | The README now records source `2.15.0` / `SPEC_VERSION` `0.3.0`, published `v2.14.0`, and the published install pin instead of the stale `2.11.3` / `0.2.0` claims. The Go test run passed every listed package; the ignored local `build/` directory contains non-Go probe files and blocks an unqualified `./...` scan, so the core package trees were checked separately. `go vet` and `go build` pass for the core package trees, and the API snapshot matches `2.15.0`. |
| Candidate package | pass at tested scope | Module ZIP payloads are staged from source and consumed outside the checkout through a template proxy: core `v2.15.0` with workspace and KELIVELA adapter `v0.1.0`. The consumer has no `replace`; sandbox authorization allow/deny and governance checks (missing policy, empty scope, final-argument reauthorization) pass, and an omitted runtime file is rejected. This is not a registry install or a published tag. |
| Baseline migration | pass for the published starter | The published `v2.14.0` consumer and the unchanged `v2.5.0` -> `v2.14.0` upgrade pass locally with no module replacements and the governed negative checks. No unchanged `v2.14.0` -> `v2.15.0` upgrade is claimed because the candidate is not published. |
| Runtime/release | pending beyond local scope | Local Go 1.25.0 on Windows; CI and release workflows use Go 1.26.11 and retain their existing platform matrix. This does not establish the new candidate on other platforms or complete a registry acceptance. |

Go is not promoted to 1.0 and no module version, tag or registry metadata changes
here. Existing published `v2.14.0` remains the install baseline.

## R Candidate Follow-up (2026-12-08) {#r-candidate-review-2026-12-08}

Local working-tree review based on current main. Source is `0.16.0`, contract
`0.3.0`; the r-universe installation remains `0.14.0`. The README and
PUBLISHING guide still described the source as `0.2.0` / `0.11.0`; they now
separate source and published versions. No 1.0 approval is claimed.

| Area | Result | Scope and remaining limits |
| --- | --- | --- |
| Source contract/API | pass at local scope | `Rscript language/r/conformance/run.R` reports all spec vectors passed; `tests/run_tests.R` and the execution-contract tests pass. The governance-candidate runner reports four passes and one unsupported seam skip. The API snapshot matches `api/0.16.0.txt`. Local runtime is R 4.6.1 on Windows. |
| Package artifact | pass at local scope | `R CMD build language/r` produced `praxocore_0.16.0.tar.gz`, SHA-256 `7d34fdedea019d6b55d0520be0b0242d2450e54220ea8167ab6076f1a0c21c61`. `R CMD check --no-manual --no-build-vignettes` finished with `Status: OK`; its package tests ran `governance_candidate.R`, `package_consumer.R` and `run_tests.R`. CRAN index warnings were network-related. |
| Published baseline | pending | r-universe publishes `0.14.0`; no retrieved `0.14.0` tarball or unchanged `0.14.0` -> `0.16.0` consumer install is recorded in this review. |
| Runtime/release | pending beyond local scope | Local Windows R 4.6.1 only. The release workflow builds and checks the source package but has no separate isolated registry consumer or retrieved r-universe payload check in this review. |

R moves to source `0.16.0` while r-universe stays `0.14.0` during release
preparation. This is a minor source release, not a 1.0 or maturity promotion;
full acceptance still requires a retrieved published baseline, broader platform
evidence and the STAB review.

## Gate Status

This is the historical baseline and dated follow-up assessment above, not a
current-version STAB acceptance matrix. Later source tags and registry updates
do not refresh these gate results.

`pass` means the gate is supported at the stated scope. `partial` means useful
evidence exists but a named condition is still missing. `pending` means no
acceptance decision has been made.

| SDK | 01 Contract | 02 Governance | 03 Errors | 04 Lifecycle | 05 API | 06 Runtime | 07 Artifact | 08 Delivery | 09 Maintenance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Go | pending | partial | partial | partial | partial | partial | pending | partial | pass |
| Python | pending | partial | partial | partial | partial | partial | partial | partial | pass |
| TypeScript | pending | partial | partial | partial | partial | partial | partial | partial | pass |
| Rust | pending | partial | partial | partial | partial | partial | partial | partial | pass |
| C# | pending | partial | partial | partial | partial | partial | partial | partial | pass |
| Java | pending | partial | partial | partial | partial | partial | partial | partial | pass |

Full-gate acceptance is not established by focused governance/lifecycle tests,
classifiers, or snapshot equality. Native-cause/disclosure coverage, review
against previous APIs, and candidate-source minimum-runtime/platform coverage
remain to be traced. Matrix passes below include released-package consumers;
they are not automatically candidate-source runtime passes.

In the historical baseline, STAB-01 was pending because no new release-to-spec binding was active. STAB-08 is
partial because the published Java jar predates the LICENSE fix and rendered
registry pages were not re-audited.
STAB-09 passes at organization level: `MAINTAINERS.md` names AxisVela as the
maintenance owner, and support scope and migration policy are documented.

## STAB-06 Runtime Matrix

The following CI systems passed at the recorded revision.

| SDK | Systems | Runtime versions | Status |
| --- | --- | --- | --- |
| Go | Ubuntu, Windows, macOS | Go 1.26.11 | pass |
| Python | Ubuntu, Windows, macOS | Python 3.11, 3.12 | pass |
| TypeScript | Ubuntu, Windows, macOS | Node 20, 22 | pass |
| Java | Ubuntu, Windows, macOS | Java 21; Ubuntu also 23 | pass |
| Rust | Ubuntu | stable | partial |
| C# | Ubuntu | .NET 8.0.x | partial |

Rust and C# do not currently advertise a broader CI runtime matrix in this
repository.

## STAB-07 Packaged Consumers

These local candidate artifacts were built during development, installed or extracted
outside the checkout, and exercised from a temporary consumer. Each run covered
governed construction, legacy execution, missing-policy rejection, allowed tool
execution under a named scope, and denied tool authorization without invocation.

| SDK | Artifact | SHA-256 |
| --- | --- | --- |
| C# | `Praxo.Core.0.14.0.nupkg` | `78AAC59D33025DF034A54C6948D8D1CBB515A38436DDC4009CDAFA62104B1DF1` |
| Python | `praxo_core-0.14.0-py3-none-any.whl` | `1914CF245F5F7051B128D0849C2E33DB1AE2B7D53E4F3E9B623A1768ADBC2565` |
| Java | `praxo-core-0.14.0.jar` | `C5F5454DA5379ED62A8150C2AA99FDCEBFEB1AE0DA0C9A3B70DEBD607166A4A1` |
| TypeScript | `axisvela-praxo-core-0.13.2.tgz` | `D0618F30B0DB8062347B783C843FE50F31B411660426F91B8B189F20E3F08EE8` |
| Rust | `praxo-core-0.14.1.crate` | `521B2663CB77A1DBCA3EF6E52633FC588422A4D3814EE5FCD8C2242E7D721788` |

Their individual build revisions were not all captured; do not attribute their
hashes to the CI revision above. They reuse existing version labels but are not
the immutable published packages with those labels and must not replace them.
Rust used the extracted crate as a path dependency, not a registry install.
Published consumer jobs for Go, Java, Python and TypeScript pass in CI.
First-run and registry-installation scenarios for the candidate artifacts remain
pending.

## STAB-08 Delivery Audit

Version fields, package contents, installation docs and license declarations
agree locally for the six Core SDKs. Go, Python, TypeScript, Java, C# and Rust
artifacts include their license terms or equivalent package metadata and their
README/registry documentation. The Java jar now bundles `LICENSE`.

Registry audit on 2026-12-05:

- Go proxy `v2.14.0`: tag `v2.14.0`, origin `ce4c6db193d8931aaed238348e053ac8ada1b28b`.
- PyPI `0.14.0`: `License-Expression: MIT`; wheel SHA-256
  `7f90dc292b8fb51cb6c853501eaf562251fc718bfede47d2e5fa16dfa943a71c`.
  The wheel and sdist have PEP 740 attestations from GitHub workflow
  `release-python.yml`; the attested SHA-256 digests match the published files.
- npm `0.13.2`: MIT, provenance attestation, integrity present.
- crates.io `0.14.1`: MIT, checksum `ad3c81a8143dd6ccb2ade481f8062ad0c0414bbd4f41d22bb8a16584b0479dd6`,
  trusted-publishing data present.
- NuGet `0.14.0`: MIT expression, README, repository commit `a8aa0de468288120279496fdf2ded6fbe09b94b5`.
- Maven Central `0.14.0`: MIT, tag `java/v0.14.0`; the published jar predates
  the local `LICENSE` bundling fix.

Release metadata checks for tags, manifests, release notes, the language matrix,
the support page, adapter status and mirror synchronization pass at this
revision. The gate remains partial until the next publication includes the
LICENSE fix and the rendered registry pages are re-audited.

## STAB-09 Maintenance

- Support scope: [Language Implementation Support](../../languages/support.md)
  and [Compatibility Policy](../status/compatibility-policy.md).
- Migration policy: [Execution Contract Evolution](../../reference/contract-evolution.md),
  [v2 Migration](../release/migration-v2.md) and
  [Governed Defaults Migration](../release/migration-governance.md).
- Security reporting and scope: repository `SECURITY.md`.
- Named maintenance responsibility: repository `MAINTAINERS.md` names AxisVela.
  Per-SDK maintainers may be added when a release assigns them.

## Limits

This page summarizes evidence only. It does not promise production readiness,
independently verified security, registry availability, or compatibility with
the next specification. See the
[Test and Evidence Taxonomy](test-and-evidence-taxonomy.md) for claim levels.
