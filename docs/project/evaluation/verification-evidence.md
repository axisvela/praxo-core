# Verification Evidence

**Status:** public evidence summary, current-state reconciliation 2027-01-01. Root common part release: `2.24.0` (root tag `v2.24.0`, GitHub Latest). Go reference source/module release: `2.27.0` (source tag `go/v2.27.0`, module tag and proxy `v2.27.0`; isolated consumer passed). Earlier records retain
their original revisions and limits.

This page indexes the verification claims PRAXO-CORE can support today. It is a
public summary, not a production certificate, penetration test, or claim that
every implementation and deployment inherits the same result. Raw run records
and full environment logs remain in restricted internal storage; this page
records the claim level, result, and remaining limits.

For the EC-01 through EC-14 mapping across Core and its product consumers, see
the [Execution Correctness Evidence Index](execution-correctness-evidence.md).

See the [test evidence standard](../../contributing/test-evidence.md) for the
required environment, configuration, procedure, data, result, and findings
record.

## Related Pages

- [Contract Status](../status/contract-status.md) summarizes status words and current implementation state.
- [Execution Correctness Evidence](execution-correctness-evidence.md) maps correctness requirements to evidence.
- [Roadmap](../planning/roadmap.md) explains public direction and priorities.

## Claim Levels

| Level | Meaning |
| --- | --- |
| Contract/unit | Deterministic repository tests, fakes, vectors, or API snapshots |
| Local integration | Real local binaries and databases on loopback, with disposable state |
| Independent/production | Reproduced by an independent party or observed in a deployed environment |

Current public evidence does not establish the third level unless a row says so.
A source tag, `complete` matrix label, or passing vector suite is not production
evidence.

## Current Evidence

Package versions and registry observations in run records are historical snapshots,
not the current release index. Use [Registry Publication Status](../../languages/registry-status.md)
for recorded current versions. Updating this summary adds no consumer run or security acceptance.

Detailed evidence is grouped into [core and execution](verification-core-and-execution.md) and [applications](verification-applications.md).

### Tutorial CI Follow-up (2026-11-25) {#tutorial-ci-follow-up-2026-11-25}

Moved to [Tutorial CI Follow-up (2026-11-25)](verification-core-and-execution.md#tutorial-ci-follow-up-2026-11-25).

### Core, Execution, and Live Model {#core-execution-and-live-model}

Moved to [Core, Execution, and Live Model](verification-core-and-execution.md#core-execution-and-live-model).

### Packages, Identity Examples, and Consumer Runs {#packages-identity-examples-and-consumer-runs}

Moved to [Packages, Identity Examples, and Consumer Runs](verification-core-and-execution.md#packages-identity-examples-and-consumer-runs).

### Reference Applications {#reference-applications}

Moved to [Reference Applications](verification-applications.md#reference-applications).

### Cross-Language Behavior and Integration Safety {#cross-language-behavior-and-integration-safety}

Moved to [Cross-Language Behavior and Integration Safety](verification-core-and-execution.md#cross-language-behavior-and-integration-safety).

### Coding-Agent and Adoption {#coding-agent-and-adoption}

Moved to [Coding-Agent and Adoption](verification-applications.md#coding-agent-and-adoption).

### Product and Embedded Evidence {#product-and-embedded-evidence}

Moved to [Product and Embedded Evidence](verification-applications.md#product-and-embedded-evidence).

## Public Evidence Links

- [Compatibility lab](../../languages/compatibility-lab.md) and the [recorded CI compatibility job](https://github.com/axisvela/praxo-core/actions/runs/41000572198/job/123883752839)
- [Behavior lab](../../languages/behavior-lab.md) and the [CI behavior job at `b6218e5`](https://github.com/axisvela/praxo-core/actions/runs/41407891314/job/125153985339)

CI links above point to recorded runs. They are evidence for the revision named
by the run, not proof that the current `main` passes.
Registry links name the current published version; the consumer-smoke rows above
name the version that was actually installed.

- [Current registry versions and addresses](../../languages/registry-status.md)
- [praxo-core 0.29.0 on PyPI](https://pypi.org/project/praxo-core/0.29.0/)
- [@axisvela/praxo-core 0.29.0 on npm](https://www.npmjs.com/package/@axisvela/praxo-core/v/0.29.0)
- [praxo-core 0.28.0 on crates.io](https://crates.io/crates/praxo-core/0.28.0)
- [praxo_core 0.23.1 on pub.dev](https://pub.dev/packages/praxo_core/versions/0.23.1)
- [praxo-core 0.27.0 on RubyGems](https://rubygems.org/gems/praxo-core/versions/0.27.0)
- [praxo-core 0.24.1-1 on LuaRocks](https://luarocks.org/modules/hanhhuiwen/praxo-core/0.24.1-1)
- [praxo_core 0.27.1 on Hex](https://hex.pm/packages/praxo_core/0.27.1)
- [praxo-core 0.24.0 on Hackage](https://hackage.haskell.org/package/praxo-core-0.24.0)
- [Praxo.Core 0.26.1 on NuGet](https://www.nuget.org/packages/Praxo.Core/0.26.1)
- [axisvela/praxo-core 0.28.0 on Packagist](https://packagist.org/packages/axisvela/praxo-core#v0.28.0)
- [praxo_core_erlang 0.26.0 on Hex](https://hex.pm/packages/praxo_core_erlang/0.26.0)
- [praxo-core-ps 0.22.0 on PowerShell Gallery](https://www.powershellgallery.com/packages/praxo-core-ps/0.22.0)
- [Praxo-Core 0.23.1 on MetaCPAN](https://metacpan.org/release/HANHUIWEN/Praxo-Core-0.23.1)
- [praxo-core 0.21.0 on DUB](https://code.dlang.org/packages/praxo-core)
- [com.axisvela:praxo-core 0.29.0 on Maven Central](https://repo1.maven.org/maven2/com/axisvela/praxo-core/0.29.0/)
- [Governed workspace example](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/governed-workspace)
- [Governed execution design](../../reference/governed-execution.md)
- [OpenTelemetry runnable example](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/otel/example)
- [A2A interoperability example](https://github.com/axisvela/enterprise-autonomy/tree/main/examples/a2a-adk-order-cancellation)
- [Agent IAM examples](https://github.com/axisvela/enterprise-autonomy/tree/main/examples/a2a-agent-iam)
- [Integration recovery demo](https://github.com/axisvela/enterprise-autonomy/tree/main/examples/integration-recovery-local)
- [Workspace adapter directory](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/workspace)
- [Containment assessment](../../security/containment.md)
- [RHEOVELA](https://github.com/axisvela/rheovela), [PRAXOVELA](https://github.com/axisvela/praxovela), and [AKROVELA](https://github.com/axisvela/akrovela) repositories

## 0.5.0 Source Tag and Registry Verification (2027-01-01)

- All 30 current Core source tags were pushed to origin; the six release-gate patch tags are `csharp/v0.26.1`, `dart/v0.23.1`, `elixir/v0.27.1`, `lua/v0.24.1`, `perl/v0.23.1` and `r/v0.28.1`. Release-language-audit runs passed for the tags and `spec/v0.5.0`.
- Registry workflows passed for the six patch tags and the earlier 0.5.0 tag workflows; verified registry versions are recorded in [Registry Publication Status](../../languages/registry-status.md). Python, TypeScript, Rust, C#, Ruby, Elixir, Erlang, Lua, Perl, Haskell and PowerShell metadata/pages were checked on 2027-01-01; Java Maven Central publishes `0.29.0` with `java/v0.29.0` JAR/Release assets. Packagist serves `v0.28.0` from split commit `4666a35bab73`; an isolated Composer install of `0.28.0` (no path repository or local fallback, TLS verification enabled) passed consumer allow/deny tests and `PluginProcessHost.php` presence. R r-universe serves `0.28.1` source and platform artifacts (source/Wasm checks OK; Linux/macOS/Windows WARNING). Go proxy serves `v2.27.0`; its isolated consumer passed nine tests, vet, build and run without a replace directive on 2027-01-01. These checks do not reaccept every registry package or establish production readiness.
- These checks establish source-tag, workflow, and registry metadata presence where stated; they do not claim a fresh package-install or production acceptance run for every registry version.

## Post-Publication Registry Retrieval (2026-12-25)

Read-only retrieval against public registry APIs and distribution URLs on 2026-12-25.
These checks downloaded the immutable payload, recorded its SHA-256 and inspected its
archive contents; they do not install or execute the payload, and no new `.exe` was
generated. They complement, and do not replace, the published consumer evidence above.

| Artifact | Bytes | SHA-256 | Content check |
| --- | --- | --- | --- |
| PyPI wheel `praxo_core-0.26.0-py3-none-any.whl` | 114362 | `fe31343a8c2e94b5d9a738a88c29e37f21b0913959dc2f115c91e18ffc3d3efb` | matches the SHA-256 published in the PyPI JSON API |
| npm tarball `praxo-core-0.26.0.tgz` | 90124 | `32d6243f57e8998d5c91af06621778c28fce4f4686745dd88d671241f19d8fd2` | npm registry metadata lists SHA-1 `2c1937bc96a83919d5ab61075d387fd14bb79bb0` |
| crates.io crate `praxo-core-0.26.0.crate` | 131854 | `5f03fec342a0e20601cb640562a823a60cd85a5ef20ab2b60c5775d9a28e1a48` | HTTP 200; 97 archive entries including `Cargo.toml`, `README.md`, `REGISTRY.md`, `llms.*`, `src/` |
| NuGet package `praxo.core.0.24.0.nupkg` | 150336 | `dee1367325cb57f9cbc78b96a3d499af28a17d211631f53cbfe26a4a4f98e23d` | HTTP 200; 10 entries including `Praxo.Core.nuspec` and `lib/net8.0/Praxo.Core.dll` |
| RubyGems gem `praxo-core-0.25.0.gem` | 132608 | `e87cd6395352173f8837b016f0024ce9072b5bcfd3014189afd863c64aacaa6c` | gem data archive has 99 files, including `VERSION` and `lib/praxo/contract04/*.rb` |
| LuaRocks rockspec `praxo-core-0.22.0-1.rockspec` | 6921 | `319d864616705910a5384198f34beaccee4d90f1e1ac9141562092b7860f5c32` | HTTP 200; package version `0.22.0-1`, source git tag `lua/v0.22.0`; the module page also returns 200 |
| Packagist `axisvela/praxo-core` `v0.26.0` | — | — | package metadata API lists `v0.26.0` at the top of its version list (checked 2026-12-25) |

Java Maven Central remains at `0.20.0`; a `0.20.0 -> 0.26.0` upgrade rerun remains
pending Maven Central publication. Cross-contract upgrade reruns for Go
`v2.23.0 -> v2.24.0` and Python/TypeScript `0.25.0 -> 0.26.0` were not rerun in
this no-new-executable environment; earlier recorded upgrade evidence remains
historical and is not relabeled as a new run.

## Not Claimed

- Production readiness, deployed SLOs, or capacity under load.
- Independent security review, penetration testing, or compliance certification.
- Generic exactly-once execution or a cross-service transaction.
- Live verification of external workspace providers.
- Live Postgres verification: a local attempt on 2026-11-09 with PostgreSQL 18.1
  on Windows did not complete (server exited with `0xC0000142`); the gated
  Postgres tests require `PRAXO_POSTGRES_DSN` and a healthy server.
- Windows symlink containment when the test host cannot create symlinks.
- Test results for a different commit, tag, binary, or dependency resolution.
- Package-registry availability inferred from a source tag.
- An all-green CI status. Cancelled, failed, or not-run jobs are not passes;
  use the recorded CI links and their stated limits.

## Reporting A Gap

If a claim cannot be reproduced, open an issue with the commit, platform,
commands, inputs, expected result, observed result, and whether the mismatch is a
test defect or a behavior defect. Do not replace a failed record with a later
successful retry; keep both.
