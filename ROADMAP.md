# PRAXO-CORE Roadmap

Root common part release: `2.24.0` (published root tag `v2.24.0` and GitHub Release Latest, verified 2026-12-25; contract `0.5.0` active since 2026-12-30).

Go reference source/module release: `2.27.0` (source tag `go/v2.27.0` staged in source metadata and not created; latest published module `2.26.0`) (monorepo tag `go/v2.26.0`, split module tag `v2.26.0` on `axisvela/praxo-core-go` and Go module proxy `v2.26.0`, verified 2026-12-30).

Go source and module releases are published at `2.26.0`: tag `go/v2.26.0` exists
on origin, and module `v2.26.0` on `axisvela/praxo-core-go` passed published-package
consumer verification on 2026-12-30. The root common part remains at `2.24.0`
(root tag `v2.24.0`); root `v2.25.0` and `v2.26.0` tags are not part of the
independent root stream.

**Direction: 2026-12-08.** PRAXO-CORE is maintenance-oriented: prioritize
security, correctness, compatibility, dependency updates and reliable published
packages over new languages, APIs or application counts. Independent Framework Implementations move
toward `1.0` individually; Go remains on its existing `v2` module line.

The active source contract is `SPEC_VERSION` `0.5.0`, including execution
correlation plus retained `0.4.0` governance, portable configuration/MCP and
governed delegation surfaces with explicit migration escapes. This does not upgrade older installed
packages. See [governance migration](docs/project/release/migration-governance.md).

All 30 released Core Framework Implementations in the active 0.5.0 source group
are bound to `0.5.0` in current source metadata; their 30 new minor source tags
are staged in source metadata and not created. COBOL remains bound to supported
`0.4.0`. The prior 31 Core source tags, C patch `c/v0.30.1` and Objective-C
patch `objc/v0.22.1` remain pushed. The 30 active Core implementations claim
governance, configuration/MCP, governed delegation and execution correlation;
COBOL and historical tags retain their recorded narrower claims. The 12
Bridge/Sample snapshots carry `0.4.0` tags with old `0.2.0` bindings retained.
This is not full registry, artifact or adoption acceptance; see
[contract coverage](docs/project/status/contract-status.md#release-binding-coverage)
and [support and distribution](docs/languages/support.md).

The [public roadmap](docs/project/planning/roadmap.md) organizes current work around
developer outcomes. It is not a delivery schedule.

The immediate work is to close declared-scope maintenance acceptance, packaged-artifact
allow/deny and upgrade checks for selected Framework Implementations, using the
[Framework 1.0 readiness checklist](docs/project/status/compatibility-policy.md#sdk-1-0-readiness).
Maintenance direction is not a portfolio-wide stability or production claim.

Keep one active reference-application validation path: the Spring Boot service
desk unless a named consumer selects another existing path. Rails, Django, PHP
and the remaining applications stay maintained without an automatic next-host
expansion sequence. External reproduction and continued use remain separate
milestones, not universal prerequisites for maintenance or a scoped `1.0`.

The roadmap covers the Go reference and the independently versioned language
Framework Implementations. Examples, installation paths, and feature availability must state their
target language instead of assuming Go.

- [Next-stage direction](docs/project/planning/roadmap.md#next-stage-direction)
- [Language scope](docs/project/planning/roadmap.md#language-scope)
- [Developer adoption path](docs/project/planning/roadmap.md#adoption-path)
- [Current priorities](docs/project/planning/roadmap.md#current-priorities)
- [Reference application portfolio](docs/project/status/delivery-history.md#reference-application-portfolio)
- [AI-native reference application design](docs/project/planning/ai-native-reference-applications.md)
- [Adoption evidence](docs/project/status/delivery-history.md#adoption-evidence)
- [Language implementations](docs/languages/index.md)
- [Coding-agent adoption baseline protocol](docs/project/evaluation/adoption-baseline.md)
- [Release history](docs/releases/index.md)
- [Complete changelog](CHANGELOG.md)
- [Framework support and distribution](docs/languages/support.md)
- [When not to use PRAXO-CORE](docs/getting-started/when-not-to-use.md)
- [Language implementation policy](docs/contributing/language-policy.md)
- [Governed execution design](docs/reference/governed-execution.md)
- [Standard Embedding and execution profiles](docs/reference/execution-profiles.md)
- [Embodied integration design](docs/reference/embodied-integration.md)
- [Verification and hardening status](docs/project/evaluation/verification-evidence.md)
- [Framework boundary audit findings](docs/project/planning/sdk-boundary-audit-2026-11.md)
- [Compatibility policy](docs/project/status/compatibility-policy.md)
- [Ecosystem boundaries](docs/project/planning/roadmap.md#ecosystem-boundaries)
