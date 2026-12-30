# Status Reporting Architecture

PRAXO-CORE (praxo-core, praxocore) reports implementation, distribution and
adoption separately. A successful source test is not proof of a published package,
and a published package is not proof of independent use.

## Sources of Truth

| Fact | Authority | Does not establish |
| --- | --- | --- |
| Source version | Runtime manifest and `VERSION` | Registry availability |
| Active source contract | `spec/SPEC_VERSION` | Contract of an older installed package |
| Release contract binding | `spec/implementation-bindings.json` | Publication or acceptance of every optional capability |
| Recorded registry version | Existing discovery catalog and generated `language/registry-metadata.json` | Live latest version, page rendering or installation |
| Source tag / GitHub Release | Separate remote tag and Release observations | Registry publication |
| Consumer or provider verification | Revision-bound [verification evidence](../project/evaluation/verification-evidence.md) | Independent adoption or production readiness |
| Adoption | Independent reproduction and continued-use records | General market demand |

The existing discovery catalog generates registry metadata. The support freshness
projection reads that metadata and generates both language-policy tables. It
compares only recorded versions, with three outcomes: equal, different, or no
recorded publication. Equal strings never imply consumer acceptance. Do not infer
the contract of a registry artifact from the source version's contract binding.

```text
runtime manifests -> existing version checks
release bindings -> per-release contract checks
discovery catalog -> registry metadata -> bilingual support projection
revision-bound run records -> verification and adoption statements
```

## Updating Status

Update the existing catalog only after obtaining scoped publication evidence.
Regenerate its outputs before the support projection:

```bash
python -m scripts.discovery.sync_language_registry_docs
python -m scripts.discovery.sync_support_status
python -m scripts.discovery.sync_language_registry_docs --check
python -m scripts.discovery.sync_support_status --check
python -m scripts.checks.check_current_status
python -m unittest scripts.validation.test_roadmap scripts.validation.test_current_status -v
```

The projection owns only the freshness section in [Support](../languages/support.md).
Keep platform limits, artifact checks and historical runs in the separate evidence
table and linked records. Generation is offline and does not discover a new
registry version or rerun a consumer. Missing section boundaries fail closed.
Documentation tests enforce drift without running unrelated SDK matrices.

## Registry Version Presence

Check whether a recorded registry version still exists without claiming that the
page is rendered or the artifact installs:

```bash
python -m scripts.checks.audit_registry_versions --only Python,Ruby
python -m scripts.checks.audit_registry_versions --check
```

The audit is read-only and compares `language/registry-metadata.json` with public
registry APIs. A network failure is reported as `unknown`, not as missing;
`--check` fails on `unknown` or `recorded-missing`. Offline tests use injected
registry responses. This is not installation, page acceptance, or consumer
evidence, and it is not part of the default documentation gate.

Java observations use Maven Central's `maven-metadata.xml`, not its separately
updated search index. `check_registry_state` checks recorded publication versions
and source-tag notes in both English and Chinese status tables. The Java README
installation example is checked against the published version, not the newer
source version.

## Acceptance Boundaries

Current source defaults belong in contract status and migration documentation;
legacy behavior must be explicitly labeled. Roadmap priorities describe outcomes,
not inferred completion. A reference application is accepted only for its recorded
package, host, task, denial and failure paths. Deterministic mode, live provider,
independent reproduction and continued use remain separate evidence dimensions.

A dated remote observation must state its limits. Do not turn a missing GitHub
Release into a claim that a module proxy cannot resolve a tag. Do not rewrite a
historical run to imply it exercised a newer contract or package.

Before registry publication, release metadata distinguishes `**Status:** prepared`
from `**Status:** source tagged`. The latter requires a matching `**Tag:**` field
and `**source tagged**` index row in both languages. Neither state may replace
published installation pins or claim registry publication. These are structural
checks, not remote tag or artifact verification.
