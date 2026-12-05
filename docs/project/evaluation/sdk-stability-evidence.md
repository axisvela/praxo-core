# SDK Stability Evidence

**Status:** public evidence summary, 2026-12-05. Source contract `0.3.0` is
active; the packaged evidence below covers published `0.2.0` artifacts. This page
does not publish a new SDK version or claim release acceptance for `0.3.0`.
Gate definitions are in [SDK Stability Acceptance](../../contributing/sdk-stability.md).

Revision: `1ed0f3079c5374034ef9faf7719346b8f769ef7f`. All CI workflows passed
for this revision. Evidence below is repository and packaged-artifact evidence,
not independent production verification.

## Gate Status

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

STAB-01 is pending because no new release-to-spec binding is active. STAB-08 is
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
