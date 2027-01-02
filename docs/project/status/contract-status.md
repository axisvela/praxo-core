# Contract and Evidence Status

**Status:** public planning reference, source/default and release bindings reconciled 2027-01-01; registry evidence retains its recorded dates. Root common part release: `2.24.0` (root tag `v2.24.0` and GitHub Release Latest). Go reference source/module release: `2.27.0` (source tag `go/v2.27.0` and published module tag `v2.27.0` with GitHub Releases; proxy and isolated consumer verified). Historical evidence retains its original revisions and limits. This page defines the
status words used in the roadmap and records the current state of major contract
areas. It is not a release schedule and does not expand any API or profile.

The `v2.24.0` root tag and matching GitHub Release (Latest) are published
(verified 2026-12-25); `v2.24.0` is the latest root common-part release (there are
no root `v2.25.0` or `v2.26.0` tags). Go source and module releases advanced
independently: `go/v2.27.0`, `axisvela/praxo-core-go` module `v2.27.0` and Go module
proxy `v2.27.0` are published and passed isolated consumer checks on 2027-01-01.
Root `VERSION` and root `vX.Y.Z` tags version the praxo-core common part; Go
source releases use `go/vX.Y.Z` in this monorepo and Go module tags remain
unprefixed `vX.Y.Z` on `axisvela/praxo-core-go`. Source version, source tag,
Release assets, registry availability, and consumer acceptance remain separate
claims; older run records retain their own scope. The active source contract is
`0.5.0`; see [migration](../release/migration-governance.md) and
[status reporting](../../contributing/status-reporting.md).

## Related Pages

- [Roadmap](../planning/roadmap.md) sets public direction and current priorities.
- [Delivery History and Application Status](delivery-history.md) records delivered stages and application status.
- [Verification Evidence](../evaluation/verification-evidence.md) holds exact run evidence and limits.

## Status Words

| Status | Meaning | Minimum evidence |
| --- | --- | --- |
| Implemented | The normative contract or public API exists in the Go reference and has automated tests | Source, API snapshot where applicable, and tests |
| Verified | Evidence is bound to a specific commit, artifact, and date | A recorded run or review for that exact revision |
| Proposed | Design or acceptance criteria only | A design document; no API, wire, or profile guarantee |
| Experimental | Available for a named consumer, but may change and is not in the stable promise | A consumer and tests that state the limits |
| Not run / Not started | No result or implementation evidence exists yet | None; do not report as passing |

`Verified` is scoped evidence. A later documentation-only commit does not extend
it. Integration tests do not prove adoption, and conformance tests do not prove
production security or operational readiness.

These words describe contract and evidence state. They do not replace the
language coverage labels `planned`, `partial`, `parity`, and `n/a` in
[`spec/parity.md`](https://github.com/axisvela/praxo-core/blob/main/spec/parity.md)
or the delivery forms in the [language matrix](../../languages/matrix.md).

## Current Matrix

| Area | Status | Scope and limits |
| --- | --- | --- |
| Standard Embedding | Implemented in source at `SPEC_VERSION` `0.5.0`; verification remains revision-scoped | Go `agent.New` requires Policy unless `AllowNoPolicy` is explicit, and requires an explicit `Scope` or named legacy `AllowedTools`; an explicit empty scope exposes zero tools. `NewLegacy` retains permissive defaults for migration. Older published packages keep their own contract; not a security certification |
| Execution correlation `0.5.0` (COR) | Active in declared scope for the Go reference source candidate `go/v2.27.0` and 29 non-Go Core source implementations; COBOL remains bound to supported `0.4.0` | `spec/contract-0.5.0/` binds trusted snapshot/run/action/attempt identity, causal/domain references, cross-process HTTP/worker/MCP propagation codecs, strict W3C traceparent/tracestate validation and product mapping fixtures. All 30 active implementations pass the 56 vectors and 24 COR model scenarios; lifecycle-v1 OTel source adapters exist in all 30 active Core implementations, with local lifecycle tests passing for each (Go, Python, TypeScript, Java, Rust, C, C++, C#, D, Elixir, Julia, MATLAB/Octave, PHP, R, Ruby, Swift, V, Dart, Delphi, Erlang, Fortran, Haskell, Lua, Nim, Objective-C, OCaml, Perl, PowerShell and Zig, as recorded on the Adapter Status page; Swift uses the targeted Windows XCTest runner, Lua includes an isolated LuaRocks consumer, and PowerShell inherits the shared C# hidden-retry attempt boundary). Real cross-product services, sandbox, identity/policy/world-state systems, native MATLAB, live OTLP collector and full SwiftPM/macOS acceptance remain unrun-live |
| Governance `0.4.0` (GOV4) | Active in declared scope; 30 Core implementations bound to `0.5.0` retain GOV4, and COBOL remains bound to `0.4.0` | All 30 active Core implementations have 11 common governance vectors on real public Agent paths plus edge coverage (the Go-only `on-tool-call` seam is not claimed by others) and retain GOV4 under their 0.5.0 source binding; COBOL retains its recorded 0.4.0 governance scope. Expansion evidence includes native CI suites and isolated artifact checks with omission negative controls. MATLAB shares core code exercised under GNU Octave 11.3.0; native MATLAB is unverified. All 30 current Core source tags are pushed; prior tags and C patch `c/v0.30.1` remain pushed. Go module `v2.27.0`, PyPI/npm `0.29.0`, crates.io `0.28.0`, NuGet `0.26.1`, Hex `0.27.1`/`0.26.0`, RubyGems `0.27.0`, Hackage `0.24.0`, LuaRocks `0.24.1-1` and Perl `0.23.1` are published; Java `java/v0.29.0` JAR/Release assets and Maven Central `0.29.0` publication are recorded. Historical tags keep their earlier claims |
| Portable configuration / MCP `0.4.0` (CONFIG4) | Active in declared scope; 30 public release claims on 0.5.0 source bindings (retaining the 0.4.0 configuration/MCP surface); COBOL remains at `0.4.0` | Go, Python, TypeScript and Java expose public native configuration/MCP entry points (`contract04`, `praxo.contract04`, `dist/contract04`, `portableconfig.Contract04`) and all 30 active Core claim the retained component for their current source versions; their current source tags are pushed. Go module `v2.27.0`, PyPI/npm `0.29.0`, crates.io `0.28.0`, NuGet `0.26.1`, Hex `0.27.1`/`0.26.0`, RubyGems `0.27.0`, Hackage `0.24.0`, LuaRocks `0.24.1-1`, Perl `0.23.1` and Java Maven Central `0.29.0` are published. Native config-manifest/configuration/MCP fixture tests and isolated artifact checks include omission controls; legacy `0.3.0` loaders reject incompatible declared versions |
| Governed delegation `0.4.0` (DELEG4) | Active in declared scope; 30 public release claims on 0.5.0 source bindings (retaining the 0.4.0 governed delegation surface); COBOL remains at `0.4.0` | All 30 active Core implementations claim governed delegation for their current source bindings with current source tags pushed. Governed delegation is exposed through language-specific governed entry points (Go `pkg/agent/governeddelegation` plus the retained `contract04` compatibility alias, R `governed_delegation`/`delegation04_submit`, C `px_deleg04_*`, and per-language equivalents) with shared budgets, depth and policy inheritance; legacy ungoverned named `SubagentManager` managers were removed on 2026-12-30 from Go and 14 implementations. Low-level DTO/`subagent_run` seams alone are not governed delegation. MATLAB/Octave, Fortran and COBOL document native serial admission/task execution |
| Execution Correctness Suite | Proposed inventory; EC-D mechanics scope runner implemented; full suite not run | EC-01 through EC-14; separate EC-D/EC-I/EC-O tracks; the implemented runner covers EC-01/03/04/06/08/10/14 local mechanics (EC-14 is resume ordering only) plus a separate EC-11 local containment scope, not a complete suite or Profile pass. EC-05/EC-07 have boundary tests that record known limits; they remain external and are not counted as scope passes. Core deadline/effect certainty/secondary-error retention and the optional outcome ledger are local observation boundaries; durable outcome/effect ledgers, approval recovery, leases/fencing and exactly-once remain application-owned (see [execution errors](../../reference/execution-errors.md#deadline-outcome-ledger-and-durable-execution-boundary)) |
| Go reference API and shared wire artifacts (events, errors, JSON Schema subset, plugin) | Implemented; verified per release revision | Normative files and vectors in `spec/`; does not prove live providers or product deployments |
| Tool, Model, and Checkpoint wire descriptions | Implemented; descriptive at `SPEC_VERSION` 0.5.0 | Shared tool/model shapes and the checkpoint allowlist envelope are wire; Go checkpoint and parsed-tool-call projections are documented as `"wire": false` and are not frozen cross-language contracts |
| Go, Python, TypeScript, and Java consumer starters | Implemented; verified at their cited revisions | Published-package installation, build, and deterministic allow/deny checks; integration evidence, not adoption evidence |
| Ruby, PHP, Elixir, and Lua consumer starters | Implemented; source-mode checks passed locally for all four; RubyGems, Hex, LuaRocks, and Composer installs of the published versions passed locally, and the PHP `0.4.1` starter runs without an autoload bridge | Published-package installation, build, and deterministic allow/deny checks; consumer starters, not the four-language governed pilot |
| Python published-package upgrade | Implemented; verified by CI | Installs PyPI `0.2.4`, upgrades the unchanged consumer to `0.3.0`, and reruns governed compatibility checks; one version pair, not a general upgrade guarantee |
| TypeScript published-package upgrade | Implemented; verified by CI | Installs npm `0.1.5`, upgrades the unchanged consumer to `0.2.0`, and reruns starter/governed checks; one version pair, not a general upgrade guarantee |
| Java published-package upgrade | Implemented; verified by CI | Resolves Maven Central `0.3.0`, upgrades the unchanged consumer to `0.4.0`, and reruns starter/governed checks; one version pair, not a general upgrade guarantee |
| Go, Python, TypeScript, and Java governed negative acceptance | Implemented; verified at their cited revisions | Five application-level checks in each: missing policy/scope, final-argument and approval-edit reauthorization, policy-service failure; not a general profile |
| Go identity/policy recipe | Implemented; verified at its cited revision | Verified principal supplied by the application; missing, expired, tenant-mismatch, and model-role cases deny; not an identity provider or PDP |
| Go memory recall role | Implemented and released in Go `2.9.0`; fix first recorded at `73da5139`; local deterministic checks on 2026-11-16 | Go injects recall as user data with frame/source labels, not system messages; assistant-written records carry `source` and `trust` metadata. Tests check message roles and denial with zero effects; they do not establish general prompt-injection prevention. `2.9.0` includes the fix; `2.8.0` retained system-role recall. A source audit found no automatic recall injection in other SDK agent paths; Memory Store APIs are separate. A source audit of the Bridge `run` and `event stream` paths found no memory constructor, recall injection, or system-role promotion, and no end-to-end Bridge memory test. No cross-language fix is claimed |
| Go provider Skill trust | Implemented and released in Go `2.23.0`; 31-Core source inventory completed 2026-12-27 | Go treats provider Skills as untrusted user data unless `Options.SkillTrust` approvals match `Name + Principal + Source + agent.SkillDigest(skill)`; unapproved Skills are emitted as `praxo.skill-data/v1` user data, never system instructions, and approval never grants tools or bypasses Policy. `LegacyPromoteUnapproved` is an explicit migration switch. A source audit found no ordinary provider Skill injection API or equivalent system-promotion path in the other 30 released Core implementations; tool-call parsing of `<skill.install>` in Go/Python/TypeScript/Java/Rust/C is generic tool-call syntax only and does not register tools or promote Skill text. No cross-language Skill trust claim is made; adding a provider Skill surface later requires an equivalent default-untrusted boundary |
| Authenticated service identity examples | Source-level introspection/revocation modules exist for 30 of 31 declared implementations. Locally verified with scripted, loopback, or file-redirected transports: Go, Python, TypeScript, C#, Ruby, PHP, Dart, Elixir, Erlang, Perl, Rust, Lua, D, C, C++, Objective-C, Delphi/FPC, Zig, Fortran, PowerShell, Java, Swift, Haskell, OCaml, Julia, Nim, V, and R. GNU Octave runs the shared MATLAB/Octave auth test; native MATLAB remains unverified because MATLAB is not installed. COBOL documents the transport boundary only. | Go, Python, and TypeScript verify application-local HMAC tokens by default and OIDC/JWKS JWTs with provider discovery when configured. C# verifies OIDC/JWKS JWTs with provider discovery when `PRAXO_OIDC_ISSUER` and `PRAXO_OIDC_AUDIENCE` are set. Java runs the same OIDC/JWKS loopback tests in Linux CI (GitHub Actions run 45005327661) and passes there; the local Windows JVM launcher still hangs. Ruby and PHP service examples implement the same OIDC/JWKS checks; local tests pass with Ruby 3.4.12 and PHP 8.5.12 with OpenSSL. Rust OIDC/JWKS tests pass in Linux CI (run 45012247475). Introspection modules require `active: true`, non-empty `sub` and tenant claims, and a future integer `exp`; OIDC/JWKS modules require matching issuer and audience plus non-empty subject and tenant claims. Revocation fails closed. Handler-only examples use caller-supplied transports; Java, C#, and Swift include standard-client transports. OIDC/JWKS is not included outside Go, Python, TypeScript, C#, Java, Ruby, PHP, and Rust. Tests use loopback or scripted transports; not an identity provider, key manager, or production revocation service |
| Go long-running operation recipe | Implemented; verified at its cited revision | L4 recipe evidence: file-backed (temp+sync+rename), loopback-HTTP, child-process restart, separate verifier process, and file-backed fencing fixture for idempotent submit, response loss, partial-write recovery, deterministic pre/post-rename fault injection, fail-closed corrupt-state checks, cancel request versus confirmation, Run cancellation, completion versus effect verification, verifier receipts, durable fencing, lease expiry/renewal/revocation, a standalone service binary with health/readiness, basic metrics, example Prometheus scrape/retention/alert configs (config-validated; no live collector), environment-based configuration, file-based token/secret rotation (issuance external), and graceful shutdown, configurable file/SQLite/Postgres lease backends with reload-modify-save (SQLite verified; Postgres gated by `PRAXO_POSTGRES_DSN` and unverified in this environment), process-level crash before and after the rename boundary, a gated 100-submission load/fault test with a fresh-checkout reproduction script, a separate verifier binary with its own token/secret, and static bearer/TLS rejection; only the Run-cancellation assertion touches a Core seam. No production key management, lease coordination service, trusted clock, OS-level power-loss proof, identity provider, or exactly-once; without a lease, a boundary test records concurrent-writer lost updates |
| Go adapter conformance recipe | Implemented; verified at its cited revision | Uses `pkg/conformance` to validate fake model, streaming model, tool, and retriever contracts, including mismatch failures; no live provider or production evidence |
| Go retry safety recipe | Implemented; verified at its cited revision | Demonstrates `tool.Retry` predicates, cancellation, the non-idempotent duplicate-effect hazard, and a status-aware application wrapper; no Core effect ledger or exactly-once guarantee |
| Go event sink recipe | Implemented; verified at its cited revision | Demonstrates `MultiSink`, `FilterSink`, `PublisherSink`, pre-tool sink failure blocking, and terminal sink failure not masking the original error; no durable acknowledgement or production telemetry |
| Go context budget recipe | Implemented; verified at its cited revision | Demonstrates deterministic compaction, System-message preservation, fail-closed oversized prompts, summary compaction, and summary-model fallback; no general prompt-injection filter or source authenticity |
| Go checkpoint store recipe | Implemented; verified at its cited revision | Implements `checkpoint.Store` with temp-file + sync + rename, reopen recovery, partial-temp-file tolerance, tenant-scoped loads, and delete; teaching store, not a concurrent database or exactly-once proof |
| Go structured output recipe | Implemented; verified at its cited revision | Validates structured output and tool arguments with the `pkg/tool/jsonschema` subset, rejects invalid values before tool effects, and carries the schema in `ResponseFormat`; no provider structured-output guarantee or full JSON Schema support |
| Go VFS containment recipe | Implemented; verified at its cited revision | Demonstrates rooted `localfs`, traversal/NUL/root-delete rejection, symlink escape rejection when the host supports symlinks, read-only path grants, and deny-by-default empty grants; local host controls, not container/VM isolation |
| Go provider fallback recipe | Implemented; verified at its cited revision | Demonstrates primary model selection, predicate-gated fallback, both-fail behavior, cancellation without fallback, and nil-primary fallback; no provider SLA or failover service |
| Go plugin lifecycle recipe | Implemented; verified at its cited revision | Demonstrates ACTIVE-only Acquire, guarded transitions, in-flight drain with timeout/cancel distinction, revoke to UNLOADED, and terminal quarantine; not process/WASM isolation or manifest trust |
| Go multi-agent recipe | Implemented; verified at its cited revision | Demonstrates launch/completion/failure/cancel, mid-flight update gating, parent-session listing, terminal-only prune, and wait cancellation; local task coordination, not durable remote workers |
| Go streaming recipe | Implemented; verified at its cited revision | Demonstrates ordered `OnDelta` fragments, complete final response, stream error propagation, cancellation, and typed `OnStream` projections; no live provider or tool-delta aggregation guarantee |
| Workspace session contract example | Evaluation; verified offline with the fake provider | Runs the shared create/attach/upload/download/VFS/command/close/optional Pauser conformance checks and validates `state`/`local`/`sandbox` runtime profiles, including trust, isolation, capability, and tool-selection rules; not part of `pkg/`, no live provider, no isolation evidence |
| Governed Execution Profile | Proposed; partial integration evidence | G1-G8 acceptance checklist and unified consumer-owned assembly design; structured configuration and dependency validation, not an implemented total switch or new Core API; actual enforcement remains layered and configuration success is not behavioral acceptance |
| Coding-agent integration map | Implemented; versions checked by documentation tests | Package map, integration contract, and verification commands; not an install channel, automatic skill, or adoption evidence |
| Coding-agent discovery aid | Implemented; `llms.txt` exists and its links are tested | Machine-readable repository entry point; does not guarantee tool discovery, search ranking, installation, or adoption |
| Coding-agent skill template | Experimental; two scoped tool results | Tool-neutral `SKILL.md`. Claude Code `2.1.196` installed and listed the skill component from a temporary home on 2026-11-08 (`bdd36d7`); task execution was not run because that CLI was not authenticated. opencode `1.18.18` discovered a project-local copy and completed a deterministic Python task with published PyPI `praxo-core==0.3.2`, explicit tool scope, and allow/deny tests (3/3 passed; model `deepseek/deepseek-flash`; 2026-11-08, `7004a08`). Codex, Copilot, automatic installation, MCP, and runtime-skill behavior remain unverified |
| Registry page metadata | Recorded publications and source versions remain separate; rendered-page re-audit still pending | Recorded registry versions and addresses are in [Registry Publication Status](../../languages/registry-status.md). On 2026-12-25, the `v2.24.0` root tag and GitHub Release (Latest), `go/v2.24.0` source tag and Release, and the `axisvela/praxo-core-go` release `v2.24.0` existed; language registry publication remains separate and recorded in [Registry Publication Status](../../languages/registry-status.md). Live checks on 2026-12-25 recorded Java source `0.26.0` with Maven Central `0.20.0`, crates.io `0.26.0`, NuGet `0.24.0`, RubyGems `0.25.0`, LuaRocks `0.22.0-1`, Packagist `0.26.0` and Octave Packages `0.15.0`. Source-level reconciliation does not prove that a rendered page, download artifact, or external index was refreshed. |
| Reference applications | All eight portfolio priorities have source implementations; acceptance remains per application | Both PHP jobs passed in `45655799714` at `92ba764c` (2026-11-25); that run failed on C++, with other applications skipped. Only the C++ static-library build passed in `45720963270` at `f8242fb3`; all other application jobs were skipped. Java `java-ai-commerce` passed hosted deterministic CI in `46018135957`, attempt 2, at `b531f6ab` on 2026-11-28: only the failed job was rerun after Maven resolution of `0.12.3` failed; other apps were skipped. The local Windows JVM is still blocked for the older commerce suite; the Spring Boot service desk passed local 8/8 tests on 2026-12-24 against Maven Central `com.axisvela:praxo-core:0.20.0`. No Java live model or broad portfolio acceptance. Go/Rust use local source dependencies, not registry installs. Seven hosted live-model reference-app runs do not verify the separate hosted starter path or establish independent adoption. See [Verification Evidence](../evaluation/verification-evidence.md#reference-applications) for runtime and effect limits |
| Per-language registry and coding-agent entries | Implemented; generated and link-checked | Every `language/<language>/` directory has `REGISTRY.md`, `llms.txt`, and `llms.md`, with a central index and README links. Allowlisted package manifests include the files for npm, Python sdist, Cargo, NuGet, RubyGems, Hex, CPAN, and Hackage; Maven Central remains POM-metadata based. This is source evidence, not proof that a registry page was refreshed |
| Coding-agent adoption experiments | Pilot run; complete baseline not run | [Adoption baseline protocol](../evaluation/adoption-baseline.md) defines tracks, tasks, metrics, and evidence. One opencode `1.18.18` pilot with `deepseek/deepseek-flash` recorded directed integration passing once with and once without the skill. Free selection missed PRAXO-CORE in 3/3 trials without the skill and selected it in 3/3 trials with the skill; the original unsuitable workflow task timed out and is not scored, while a bounded follow-up recommended a non-Core workflow/sandbox stack in 3/3 trials and explicitly excluded PRAXO-CORE with the skill in 3/3. The pre-registered held-out task had one timeout and three completed trials per condition: both conditions selected PRAXO-CORE in all completed trials, inconsistent with the 3/3 regression misses without the skill; with the skill, one trial needed one repair. A bounded upgrade pilot installed 0.3.2 with unchanged source and 8/8 tests; a follow-up updated `requirements.txt` to 0.3.2 with unchanged source and 8/8 tests. Retention after a later change remains unobserved; not adoption evidence |
| Embodied Integration Profile | Proposed design; AKROVELA P1/F5 and E1-E8 deterministic/local component matrix passed; G1-G8 applicable deterministic/local gates pass (G2/G6 simulation not-applicable); P2/P3 not run | Adds remote action, bound/fresh observations, cancel confirmation and effect verification to governance; separates experiment evidence, Mission authority, operational world state, independent assurance and local safety. AKROVELA embeds Core like PRAXOVELA; a product-owned adapter, deterministic P1 slice, F5 local process/API simulation (simulated observation source and bridge backend), and durable bridge/verifier state snapshots exist in the AKROVELA repository. The product's E1-E8 deterministic/local component matrix passes at `f8fd4d7`; this is not P2 acceptance. A G1-G8 matrix at `907b1eb` passes all applicable deterministic and local component gates; G2/G6 simulation is not applicable. Real ROS 2/Gazebo/Linux execution, independent observations/verifier, hardware effect, PEIRAVELA, and E1-E8 pilot acceptance remain open |
| Embodied pilot plan | Proposed; revised 2026-11-22; P1/F5 and E1-E8 deterministic/local component matrix pass in AKROVELA; G1-G8 applicable gates pass; Core `v2.10.0` upgrade merged | Reuses governed assembly; G1-G8 plus E1-E8 and an allowed end-to-end path gate acceptance. AKROVELA is selected as consumer with named maintainer and safety owner; the product adapter, exact-operation tools, governed runtime assembly, PostgreSQL journal, public v1 operation/receipt contract, F5 adapter/API simulation scopes, simulated verifier source, ROS 2 bridge with `simulated` and `rclpy` backends, and durable bridge/verifier state snapshots exist in the AKROVELA repository. The E1-E8 deterministic/local component matrix passes at `f8fd4d7`; the G1-G8 matrix at `907b1eb` passes all applicable deterministic and local component gates; G2/G6 local simulation is not applicable. Real ROS 2/Gazebo/Linux execution, independent observation source/verifier, hardware effect, PEIRAVELA, and E1-E8 pilot acceptance remain open, and the product records no accepted P2 pilot run |
| AKROVELA / DIDACTOVELA integration | AKROVELA 0.13.0 component release; P1/F5 and E1-E8 deterministic/local component evidence; G1-G8 applicable gates pass; Core `v2.10.0` upgrade merged; DIDACTOVELA proposed | AKROVELA is selected to embed PRAXO-CORE through a product-owned adapter, like PRAXOVELA; it now has exact-operation tools, governed runtime assembly, a PostgreSQL Run/reconciliation journal, public v1 operation/receipt and satellite command contracts, F5 local component/adapter evidence, and an E1-E8 deterministic/local component matrix, all locally verified; the G1-G8 matrix passes all applicable deterministic/local gates; G2/G6 simulation is not-applicable. DIDACTOVELA remains an optional learning boundary. AKROVELA is a 0.13.0 component release and embeds PRAXO-CORE `v2.10.0`; DIDACTOVELA remains an unreleased 0.1.0 product. No real ROS 2/Gazebo/Linux execution, hardware effect, independent observation/verifier, live KINETOVELA integration, PEIRAVELA run, or E1-E8 pilot acceptance exists |
| Language conformance, feature coverage, and operational evidence | See `spec/parity.md`, the language matrix, and Behavior Lab | Separate dimensions; a released source tag does not supply operational evidence |

## Public Capability and Snapshot Expansion

On 2026-12-27 the current source versions Go `2.25.0`, Python `0.27.0`,
TypeScript `0.27.0` and Java `0.27.0` gained public native configuration/MCP
and governed-delegation entry points over the native implementations. Public
entry-point tests cover the 40 configuration cases, eight MCP configuration
scenarios, 17 delegation traces, real Agent allow/deny and concurrency, bounded
cleanup, and real stdio/HTTP MCP fixture calls. Separate isolated Go source
archive, Python wheel, npm tarball and Java JAR consumers include required-file
or required-class omission controls. Their new source tags (`go/v2.25.0`,
`python/v0.27.0`, `typescript/v0.27.0`, `java/v0.27.0`) exist on origin. Go
module `v2.25.0`, PyPI `praxo-core==0.27.0` and npm
`@axisvela/praxo-core@0.27.0` are published; Java source tag `java/v0.27.0` was
built by `release-java.yml`, while Maven Central then remained at `0.20.0`. Historical
tags retain their earlier claims. The public contract04 surface uses separate API snapshots
from the immutable per-version snapshots.

The twelve Bridge/Sample snapshots carry new 0.4.0 source tags with their
updated host dependencies and governed allow/deny samples: Shell `0.2.0`,
Lisp `0.2.0`, TCL `0.2.0`, Prolog `0.2.0`, Visual Basic `0.10.0`,
JavaScript `0.9.0`, Kotlin `0.11.0`, Scala `0.11.0`, F# `0.10.0`,
Clojure `0.11.0`, OpenCL `0.11.0` and Groovy `0.11.0`. The bridge runtime now
declares `SPEC_VERSION` `0.4.0`. All twelve snapshot tags exist on origin; the
prior `0.2.0` snapshot bindings remain unchanged. These source snapshots have no
separate package-registry release or independent consumer adoption claim.

## Release Binding Coverage {#release-binding-coverage}

The 2026-12-30 inventory checks the current matrix release, source contract
declaration, binding and runner/claim records, including 67 retained historical
`0.4.0` Core bindings. The twelve Bridge/Sample tags, COBOL and prior Core tags
exist on origin; all 30 current Core source tags, including patch tags for C#,
Dart, Elixir, Lua, Perl and R, are pushed. It does not rerun every runtime or
installed registry package.
PowerShell is a C# shared-runtime Core wrapper, not an independent agent loop.

| Scope | Contract | Current entries |
| --- | --- | ---: |
| Released Core Framework Implementations | `0.5.0` | 30 |
| Released Bridge/Sample snapshots | `0.4.0` | 12 |
| Planned entries without release bindings | none | 6 |
| Governance public release claims | `0.5.0` | 30 |
| Configuration/MCP public release claims | `0.5.0` | 30 |
| Governed delegation public release claims | `0.5.0` | 30 |
| Execution correlation public release claims | `0.5.0` | 30 |

The four Bridges are Shell, Lisp, TCL and Prolog. The eight Samples are Visual
Basic, JavaScript, Kotlin, Scala, F#, Clojure, OpenCL and Groovy. Their new
snapshot bindings are on 0.4.0 with no Core capability claims; the old `0.2.0`
tags remain immutable historical bindings. Ada, Mojo, Kotlin/Native, Gleam,
Odin and Solidity remain planned, not implemented releases. The 30 active Core
implementations claim governance, configuration/MCP, governed delegation and
execution correlation under their pushed 0.5.0 source bindings; COBOL remains
bound to `0.4.0`, and historical tags that predate this expansion retain their
recorded narrower claims.

Thus the 30 active Core entries are bound to `0.5.0`, COBOL and the 12
Bridge/Sample entries are bound to `0.4.0`, and the 6 planned entries have no
release tag and no contract binding. New source tags and published registry
packages are not the same claim. A binding is declared-scope conformance, not
all optional capabilities, native MATLAB verification, stable `1.0` acceptance
or production readiness.

## Citing Evidence

When citing a status, name the revision, artifact, and result. Say which of these
the evidence covers:

1. contract conformance;
2. a published-package consumer check;
3. a real local service or provider integration;
4. a hardware, simulation, or production observation.

Do not use one level to imply another. See the
[test and evidence taxonomy](../evaluation/test-and-evidence-taxonomy.md) for L1-L6 and the mapping of the
consumer and long-running tests. In particular, the long-running suite is L4
application-recipe evidence; it is not a Core capability claim.

An explicitly required framework in a coding-agent experiment is
directed-integration evidence, not free-selection evidence. Correctly excluding
an unsuitable framework is a successful selection decision, not an adoption
failure.

For shared-wire change classification, see the normative rules in
[`spec/README.md`](https://github.com/axisvela/praxo-core/blob/main/spec/README.md)
and the [compatibility policy](compatibility-policy.md). Optional profiles do not
bypass wire, parity, or conformance review.
