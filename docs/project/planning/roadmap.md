# Public Roadmap

Root common part release: `2.24.0` (published root tag `v2.24.0` and GitHub Release Latest). Go reference source/module release: `2.27.0` (source `go/v2.27.0` and module `v2.27.0` with GitHub Releases; proxy and isolated consumer verified 2027-01-01). Contract `0.5.0` is active.

## Current Source and Distribution

**Status reconciliation: 2027-01-01.** The active source contract is
`SPEC_VERSION` `0.5.0`. Go `agent.New` requires an explicit tool scope and rejects
missing Policy unless `AllowNoPolicy` is explicit; `NewLegacy` retains the old defaults for migration.
See [governance migration](../release/migration-governance.md).

The `v2.24.0` root tag and matching GitHub Release (Latest) are published
(verified 2026-12-25) and remain the latest root common-part release; existing
tags remain immutable. `go/v2.24.0` was the Go source release that activated
`0.4.0` on 2026-12-24, and Go source/module releases have since advanced to
`go/v2.27.0` and module `v2.27.0` on `axisvela/praxo-core-go`. The
Go reference implementation has moved to `language/go/` with module path
`github.com/axisvela/praxo-core-go/v2`; the legacy module path remains frozen at
`v2.19.1` and new Go module releases are published from the
`axisvela/praxo-core-go` repository. All 30 released Core Framework Implementations are bound to `0.5.0` in current source metadata; their 30 new minor source tags
are pushed to origin, while prior Core source tags remain historical bindings.
COBOL remains bound to supported `0.4.0`. C patch `c/v0.30.1` remains immutable history; `c/v0.30.0` remains immutable.
Go module `v2.27.0` passed isolated published-package consumer checks on 2027-01-01; PyPI/npm `0.28.0` consumer evidence remains historical and does not verify every newer package.
MATLAB shares code exercised under GNU Octave 11.3.0; native MATLAB remains
unverified. The 12 released Bridge/Sample entries carry new `0.4.0` tags while
their old `0.2.0` bindings remain historical, and six planned entries have no
release binding. All 30 active Core implementations claim public
configuration/MCP, governed delegation and execution correlation for their
current 0.5.0 bindings; COBOL and historical tags retain their recorded earlier
scope.
See [release binding coverage](../status/contract-status.md#release-binding-coverage).

Version streams are independent: root `VERSION` and root `vX.Y.Z` tags version
the praxo-core common part; Go source releases use `go/vX.Y.Z` in this
monorepo; Go module publication keeps unprefixed `vX.Y.Z` tags on
`axisvela/praxo-core-go`. Language registry publication remains separate and is
tracked in the [Language Release Index](../../languages/registry-status.md);
Java `java/v0.29.0` has JAR/Release assets and Maven Central `0.29.0` publication is recorded. Source and registry versions remain
separate claims. Source version, source tag,
Release assets, registry availability and consumer acceptance are separate
claims. See [Support](../../languages/support.md) and
[Status Reporting](../../contributing/status-reporting.md).

Issues [#30](https://github.com/axisvela/praxo-core/issues/30),
[#31](https://github.com/axisvela/praxo-core/issues/31),
[#32](https://github.com/axisvela/praxo-core/issues/32),
[#33](https://github.com/axisvela/praxo-core/issues/33) and
[#34](https://github.com/axisvela/praxo-core/issues/34) remain open in this snapshot.
The next outcome is an accepted maintenance baseline for selected Framework Implementations and one
complete reference-application path, not another increase in language or API
count. Independent consumer evidence remains separately tracked.

## Go 2.14 Released

This section records the historical `2.14.0` release, not current source defaults.

1. `v2.14.0` includes authorization snapshots, bounded context reads, plugin
   limits, subagent cancellation, effective-call history, and the optional
   KELIVELA adapter source.
2. Workspace and KELIVELA adapter `v0.1.0` tags are published. A no-replacement
   consumer resolved the tags and passed allow/deny and cleanup. Live provider
   compatibility and isolation strength remain unverified.
3. Continue the adoption priorities below without expanding the Framework Implementation or API count.

The `2.14.0` release added no root sandbox public API and retained the then-active
`SPEC_VERSION` `0.2.0` contract and governance defaults. This historical statement
does not describe the `2.16.0` source defaults or complete the proposed Profiles.

This roadmap is organized around developer outcomes: choose the framework,
run something useful, build a real prototype, embed it in an application, and
then harden that integration. It is not a delivery schedule, a product roadmap,
or a promise that every language implementation supports every feature.

## Related Pages

- [Delivery History and Application Status](../status/delivery-history.md) records delivered stages, application status, and adoption evidence.
- [Contract Status](../status/contract-status.md) records the current contract and evidence snapshot.
- [Verification Evidence](../evaluation/verification-evidence.md) records exact runs and limits.

## Next-stage Direction

**Decision: 2026-12-08.** The project is maintenance-oriented; independently
versioned Framework Implementations move toward `1.0` individually. Go stays on its existing `v2`
module line. Maintenance prioritizes security, correctness, compatibility,
dependency updates and reliable distribution. It does not mean that every Framework Implementation
is stable, that current release acceptance is complete, or that new useful
capabilities are prohibited.

The immediate stabilization boundary is declared-scope maintenance acceptance,
artifact acceptance and upgrade verification for selected Framework Implementations
bound to the active `SPEC_VERSION` `0.5.0`.
The [0.4.0 contract](../../reference/contract-0-4.md) activates approval integrity,
portable configuration/MCP declarations and governed delegation for declared scopes
with first-party consumer owner `praxo-core`. Unmigrated releases stay on their bound
contracts; registry publication and external adoption stay separate from
[maintenance-baseline evidence](../evaluation/maintenance-baseline.md).
Apply the [Framework 1.0 readiness checklist](../status/compatibility-policy.md#sdk-1-0-readiness)
per implementation; no portfolio-wide version bump, new SLA or maturity change
follows from this decision. External adoption and production deployment remain
separate milestones, not universal prerequisites for maintenance or `1.0`.
Earlier dated planning updates below are historical context; current priorities
take precedence over their application-expansion sequence.

**Readiness update: 2026-12-27 (historical review of `0.27.0`).** The [STAB-01..09 readiness review](../evaluation/maintenance-baseline.md)
records Python `0.27.0` and TypeScript `0.27.0` as ready for a separate `1.0`
release decision for their declared `0.4.0` scope. This review does not bump
versions, publish packages or create an SLA. Go remains on its `v2.x.y` module
line. Java source gates are complete while Maven Central `0.27.0` distribution
remains deferred. Release execution, registry retrieval and independent
adoption remain separate milestones. This paragraph is preserved as the dated
2026-12-27 review of `0.27.0`; the 2026-12-30 baseline decision below governs
current `1.0` planning.

**Baseline decision: 2026-12-30 (historical decision context).** The 2026-12-27 STAB pass for Python `0.27.0` and
TypeScript `0.27.0` remains their version-scoped historical "ready for a separate
1.0 release decision" record, and no `1.0.0` was released. At that decision, `0.28.0` was
**not** an approved `1.0` candidate: since the `0.27.0` review it added read-only
execution correlation and tightened policy/delegation lifecycle, and the project
next activates contract `0.5.0` (Execution Correlation Profile), introduces
cross-process propagation and removes legacy `SubagentManager` in favor of a
unified governed delegation engine. Releasing `1.0.0` now would immediately
force a breaking `2.0.0` upgrade from those public API removals. The next `1.0`
readiness review is therefore placed on the stable API baseline after `0.5.0`
and the unified delegation engine land, reviewed independently per
implementation; current `0.28.0` is handled only as maintenance-baseline
regression and published-package consumer verification. Java's early-2027 Maven
Central target is no longer pinned to `0.27.0` (superseded by `java/v0.28.0`):
it is the release-window-selected stable Java version (minimum `0.28.0` or a
later reviewed candidate), with STAB-07/08 pending until that immutable Central
payload is retrieved and verified.

**Current follow-up: 2027-01-01.** Contract `0.5.0`, cross-process correlation
and the unified governed delegation baseline have landed in the declared source
scope. Python/TypeScript `0.29.0` need a fresh implementation-specific STAB review;
they do not inherit `0.27.0` approval. Java Maven Central `0.29.0` is published,
but the new Central payload's STAB-07/08 and `0.20.0` upgrade acceptance must be
recorded separately. Next work remains selected package/upgrade acceptance and
the Spring Boot reference path, not more languages or another contract expansion.

**Planning update: 2026-11-13.** The immediate priority is to shorten the path
from discovery to a useful project. New users should not need to understand the
full specification, evidence taxonomy, cross-language matrices, or advanced
execution profiles before they can build an agent.

**Planning update: 2026-11-16.** The next focus is evidence depth and the first
working path, not more language entries. The first path is a five-minute embed;
governed acceptance is a second step. Public claims now separate contract
completeness, adapter availability, and integration verification. Safe default
semantics also move up: Go source at `73da5139` removes recalled memory from the
system role. `2.9.0` and `2.10.0` include the fix; `2.8.0` still used the previous
role. The fix does not prevent all prompt injection, and does not establish the
same behavior in every Framework Implementation. Final tool arguments remain reauthorized after edits.

**Planning update: 2026-11-20.** `2.10.0` records provider SSE streaming and
process plugin hosts across the declared language cores. C and C++ package
recipes for vcpkg, Conan Center, and xmake are prepared and submitted upstream;
an open PR is not a registry publication or install evidence. Distribution work
stays separate from language count: a package is adopted only after an external
project installs it and runs the allow/deny path.

**Planning update: 2026-11-22.** The documentation now has one canonical
task-to-path table in Start Here, language entries grouped by what a developer
can build today, a first-pass source-depth audit for the example catalog, and
language-specific starting points in the consumer test template. These close the
internal documentation gaps, but they do not close the external ones. Independent
five-minute timing, hosted starter-path validation, an external consumer-selected
path, and registry install verification remain open and are tracked in
[#30](https://github.com/axisvela/praxo-core/issues/30),
[#31](https://github.com/axisvela/praxo-core/issues/31),
[#32](https://github.com/axisvela/praxo-core/issues/32), and
[#33](https://github.com/axisvela/praxo-core/issues/33). Repository fixtures are
not substitutes for external evidence.

PRAXO-CORE remains a **governed, embeddable agent execution framework**. The
roadmap favors runnable applications and clear integration boundaries over new
language, adapter, profile, or test counts. Existing systems and constrained
runtime environments are the primary integration target; a new language Kernel
or adapter still requires a named consumer, a maintainer, and a real deployment
path.

### Planning Principles

**Planning update: 2026-11-25.** The basic scenario-entry batch is delivered;
the [catalog](../../getting-started/tutorial-catalog.md) separates related slices
from full applications. Tutorial CI passed at `dfdfd558` in run `45537631891`;
this is revision-scoped fixture evidence, not external adoption. The next bounded
work is ecosystem-native reference applications, with selection-to-validation
measurement supporting those paths, not another language-count campaign. Discovery materials exist, but their effect
on unaided framework choice remains unmeasured outside the recorded pilot.

**Planning update: 2026-11-24 (basic-entry phase).** Scenario breadth does not
establish language fit. That phase prioritized batch completion of basic scenario
entry points, discovery and attracting users before broad optimization. Keep each
entry accurately scoped and assess mappings against the
[language selection gate](../../getting-started/tutorial-plan.md#language-selection-gate).
Prioritize accurate selection guidance and reproducible starting paths. Deeper
host integrations follow a named consumer or concrete usage feedback, not a
blanket requirement to deepen unused tutorials. A concise selection rationale
must not turn into a deep-integration prerequisite for publishing basic examples.
Generic scripted fixtures remain useful Core integration
examples, not evidence that a language is preferable for an industry task.
Selection rationale must distinguish an existing-runtime constraint from a
demonstrated ecosystem capability and state when not to choose that runtime.

- Lead with a working result, then explain the underlying contracts.
- Start from published packages and common local or hosted model endpoints.
- Keep one minimal denial check in the first path; move broad matrices and fault
  campaigns to the hardening stage.
- Use examples, recipes, and optional adapters before adding public Core APIs.
- Add a shared API only when a real consumer demonstrates a reusable gap.
- Keep credentials, identity, durable state, isolation, and product data in the
  embedding application.

### Bounded Recursive Self-Improvement (Proposed)

Start with an offline Go recipe for structured document extraction. Compare a
baseline and a candidate that changes only task instructions or examples. Reuse
the existing run lifecycle, explicit tool scope and policy, and run results
(output, run ID, and usage). Core executes each individual run; the embedding
application owns the iteration budget, candidate versions, and promotion.
Only an externally approved and activated configuration becomes the next
baseline. Do not use a checkpoint as an experiment ledger or approval store.

Use a fake model to check two rounds of baseline advancement, rejection of a
regression or an out-of-scope change, and stopping when the budget is exhausted.
Those checks prove the recipe's control flow, not quality gains. Real-task gains
require independent evaluation. [TEKMOVELA](https://github.com/axisvela/tekmovela-open)
is an optional external assurance integration, not a Core dependency. The
recipe does not require a public API or `spec/` change. Revisit framework changes
only when real consumers demonstrate a reusable single-run gap. This is not
shipped functionality, cross-language coverage, or verified interoperability.

## Language Scope

This roadmap applies to the whole PRAXO-CORE family, not only the Go reference
implementation. Go defines the normative reference behavior, while each language
Core ships as an independently versioned package with idiomatic APIs. The stages
below describe the common developer journey; language-specific availability,
installation, and feature coverage follow the
[language implementation matrix](../../languages/index.md) and
[support policy](../../languages/support.md).

| Scope | Languages | Roadmap expectation |
| --- | --- | --- |
| Reference | Go | Defines shared behavior and leads reference examples |
| Independently implemented Core | Core Framework Implementations listed in the matrix | Share adoption stages and receive runnable provider, tool, and integration paths where practical; runtime and ecosystem limits stay per language |
| Shared-runtime, Bridge, and Sample entries | Other matrix entries | Use per-language documentation and state gaps explicitly; no promise of every example or feature |

The roadmap does not require every language to publish every example at the same
time. It does require user-facing paths to say which language and package they
target and not to present Go-only behavior as a cross-language guarantee.
Language count is not a goal: read `complete` as contract-complete, and check
[Adapter Status](../../languages/adapter-status.md) for the separate adapter and
integration layers.

These are technical coverage groups, not investment priorities or support SLAs.
Consumer demand may prioritize an implementation from any group without changing
its declared capability or evidence level.

Long-tail language work is evaluated as market experiments, not language-count
expansion. The first candidates are PowerShell for existing Windows automation,
Fortran for simulation workflows, COBOL for existing business systems, and
Delphi / Free Pascal for existing applications. Each needs a named consumer and
evidence that an embedded Core solves a real task better than external
orchestration. A conformance pass or package publication is not adoption.

### COBOL batch exception review

- Keep the primary batch deterministic and independent of review completion.
  Start with the [batch exception review example](https://github.com/axisvela/praxo-core/tree/main/language/cobol/examples/batch-exception-review):
  check that normal output is unchanged, exceptions are retained, and reviews
  do not commit business writes when a worker is slow or unavailable.
- With a named consumer, compare a separate COBOL review step using Core with
  an external worker that does not embed Core in the batch. Measure batch
  completion against its window, exception backlog and recovery, and integration
  effort. Prefer the external worker unless keeping policy and tools in COBOL
  solves a demonstrated problem. The fixture is not production evidence.

## Adoption Path

| Stage | Developer outcome | Current state | Next result |
| --- | --- | --- | --- |
| 0. Decide | Know whether Core fits and which language/path to use | The overview, comparison, non-goals, and a single canonical task-to-path table in Start Here exist; the landing page and overview link to it. Language entries are grouped by what can be built today | Use the canonical path in external onboarding and record where it breaks; keep language entry points aligned with registry state |
| 1. Run | Install a published package, connect a model, register one tool, and get a useful result | Published-package deterministic starters and live-model examples exist; five-minute completion has not been independently measured. Registry state is recorded separately in the language support pages. The live-model guide covers endpoint, model id, credential, timeout, tool schema, and platform troubleshooting. Local Ollama tool-call runs are recorded for Go, Python, TypeScript, C#, and Rust (C# and Rust via built binaries); hosted verification of this starter path is not recorded. Seven separate reference applications have hosted live-model runs, not starter-path acceptance. The local Java JVM remains blocked | Record independent deterministic and live-endpoint completion separately; hosted starter-path validation is tracked in [#31](https://github.com/axisvela/praxo-core/issues/31) and independent timing in [#30](https://github.com/axisvela/praxo-core/issues/30) |
| 2. Prototype | Build one coherent local application with tools, streaming, structured output, MCP, workspace access, or telemetry | Thirteen example themes have source entries across thirty-one languages. The catalog is grouped by task, and a first-pass source-depth audit now labels Core references, mechanism checks, and transport-neutral handlers; it does not certify execution. End-to-end prototype tutorials now include the Go Workspace Agent and the Python structured-output application; most other examples remain integration checks | Turn the source-depth audit into recorded runs for one consumer-selected application path; external validation is tracked in [#32](https://github.com/axisvela/praxo-core/issues/32) |
| 3. Embed | Integrate Core into an existing service with application-owned identity, policy, persistence, events, and shutdown | Vendor-neutral Go/Python/TypeScript/C# HTTP services and authenticated identity/policy services; Go, Python, TypeScript, C#, Java, Ruby, PHP, and Rust support OIDC/JWKS with provider discovery (the Java example passes its OIDC/JWKS tests in Linux CI, while its local Windows JVM is blocked); 30 of 31 declared implementations have source-level RFC 7662 introspection and RFC 7009 revocation, with 29 runtime-verified locally (28 native runtimes plus Octave for the shared MATLAB/Octave module), native MATLAB unverified, and COBOL boundary-only; an optional external Python policy decision service, verified-identity and durable-checkpoint variants, a risk-tiered checklist, and a checkpoint-continuation guide connecting message history, allowlisted stores, and operation state exist | Extend OIDC/external identity to further Framework Implementations, close registry publication gaps for consumer-selected languages, record native MATLAB separately, and validate the checkpoint store for a real consumer |
| 4. Harden | Make the specific integration safe to upgrade, fail, cancel, and recover | Negative, upgrade, containment, and recovery assets exist. The Go memory-role fix is released in `2.9.0`; retry hazard tests have local deterministic coverage. A source audit found no automatic recall in other Framework Implementation agent paths or in the Bridge `run`/`event stream` paths. The consumer test template now covers two-run memory trust, unknown-effect retry/reconciliation, and language-specific starting points. It has been run against 9 of 10 maintainer-owned fixtures; the local Java run timed out, and these are not external consumers | Apply the template to an external consumer; repository fixtures are not a substitute. Tracked in [#32](https://github.com/axisvela/praxo-core/issues/32) |
| 5. Extend | Adopt plugins, delegation, long-running operations, workspace providers, or embodied integrations when needed | Application-level delegation examples and Go long-running/workspace/plugin examples exist. Unified governed delegation has 30 active Core source claims under `0.5.0`; COBOL retains `0.4.0`. Current Core source and distribution tags/Releases are present; registry versions and artifact acceptance are recorded separately in the Language Release Index. The legacy ungoverned `SubagentManager` was removed under the dated compatibility exception | Validate the selected implementation's declared governed path and published payload; a generic subagent manager or an application-level example does not establish inherited governance |

The stages describe the recommended order for adoption. They are not release
gates and do not require all languages to advance together.

## Current Priorities

1. **P0: Remove contract version numbers from public API names (near-term action).**
   Decision recorded 2027-01-01: embedding `04` in public API names (`contract04`,
   `*04*` types/functions) was a design mistake because contract versions advance
   independently of API semantics and `0.5.0` source bindings now reuse those names.
   Effective immediately, new public API names MUST NOT contain contract version
   numbers, and `contract05` / `contract06` must not be created. Near-term execution:
   - **Introduce versionless facades early** as thin, tested wrappers over the existing
     engines (no engine rewrite): governed delegation converges on the versionless
     `governed_delegation` family (`governeddelegation` in Go, idiomatic `governed_delegation`
     / `governedDelegation` / `GovernedDelegation` in other languages); portable
     configuration and MCP move to versionless config/MCP namespaces, not delegation.
     Also map other `*04*` public symbols to versionless equivalents.
   - **Make versionless names the default everywhere in docs and starters:** examples,
     `llms.*`, `REGISTRY.md`, consumer guides and `agent-integration.json` stop presenting
     `contract04` as the primary entry; `contract04` is documented only as a compatibility alias.
   - **Retire through compatibility policy on a defined schedule:** each implementation
     ships the versionless facade in its next appropriate release (respecting Go's v2
     compatibility rule and 0.x minor-release migration rules), announces deprecation,
     keeps `contract04` as an alias for the published deprecation window, and then removes
     or isolates the version-numbered surface only through a planned compatibility-approved
     release with a migration guide. Published tags and immutable packages are never rewritten.
2. **P0: Establish the maintenance baseline.** Prioritize security and correctness
   fixes; close declared-scope maintenance acceptance and candidate-artifact allow/deny,
   cancellation, error and lifecycle regressions for selected Framework Implementations. Verify the
   documented distribution path after publication. A tag or registry listing
   alone does not complete acceptance.
3. **P0: Stabilize one reference path.** Keep the Spring Boot service desk as the
   active path unless a named consumer selects another existing application.
   Validate published-package install/run/deny, a real provider tool call and
   host integration, recording failures and author assistance. Rails, Django,
   PHP Laravel and the remaining portfolio stay maintained; there is no automatic
   next-host expansion. Independent reproduction, continued use and production
   adoption remain distinct evidence, not universal release gates.
4. **P1: Advance Framework Implementations toward 1.0 individually.** Use the
   [readiness checklist](../status/compatibility-policy.md#sdk-1-0-readiness)
   to review a selected Framework Implementation's API/behavior scope, maintenance responsibility,
   verified environments, conformance, artifact and migration evidence. Keep
   unready implementations at `0.x`; do not promote from a `complete` label or
   package publication alone. Go retains its `v2` compatibility policy.
5. **P1: Maintain truthful distribution and upgrade guidance.** Keep source,
   registry and consumer results distinct and align package descriptions,
   coding-agent maps and bilingual documentation. Test the previous published
   version's upgrade path, preserving unchanged-consumer checks where compatible
   and documenting intentional migration. No full portfolio rerun is required
   for documentation-only changes.
6. **P2: Extend only for demonstrated needs.** New APIs, languages, adapters,
   deeper host integrations and [selection benchmarks](../evaluation/adoption-baseline.md)
   require a concrete consumer
   need and maintenance capacity. LangChain/LangGraph interoperability does not
   establish Core governance over an external graph. Reuse recipes before
   expanding Core; security fixes do not wait for adoption evidence.

These priorities favor fewer complete paths over more isolated features. A
single Go example is not sufficient evidence that the developer path works for
the other language Framework Implementations, and registry downloads alone are not adoption.

Mainstream Framework Implementations provide a baseline; existing-runtime and long-tail integrations
are experiments, not proven markets. Candidate hosts include Laravel/Drupal,
Rails, Spring Boot, Phoenix/OTP, PowerShell operations, Perl legacy systems,
C/C++ embedding, Fortran/R analysis, Rust gateways, and Go services. These are
selection hypotheses, not delivered integrations or market-share rankings. Compare
native embedding with simpler workflows and external orchestration, including
maintenance, deployment effort, and willingness to keep using the dependency.
Low competition alone does not establish demand. Retain useful basic slices;
do not require every slice to become a deep host integration.

External qualitative scores and suggested staffing percentages are not measured
project facts or resource commitments. Sequence work by observed user friction,
reproduction results, maintainer capacity, and expected learning value. Shared
contracts are a technical differentiator to test, not proof of a competitive moat.

## Configuration And Service Direction

The [configured service design](../../reference/configured-service.md) preserves
one Agent per portable definition and proposes host-owned single/multi-service
catalogs, immutable revisions, and a common HTTP boundary over native language
backends. Configurable services, the common API, and shared UI are long-term work
after participating implementations reach their applicable 1.0/stable baseline
and pass a separate entry review; Go retains v2. Direct embeddable integration
through native APIs remains the existing primary path, without a loader, service,
or UI. A reusable UI belongs in an independent API-consumer project, not Core
or a mandatory backend dependency. Security repairs take priority; the common
protocol, multi-service acceptance, client/UI integration, and packaged consumer
evidence remain uncompleted design obligations, not a service release or a
portfolio-wide API/version expansion. Existing HTTP examples are not that protocol.

## Reference Application Portfolio

Moved to [Delivery History and Application Status](../status/delivery-history.md#reference-application-portfolio).

## Adoption Evidence

Moved to [Delivery History and Application Status](../status/delivery-history.md#adoption-evidence).


## Deferred Until Adoption Paths Are Stable

- Expanding Behavior Lab or compatibility matrices for count alone.
- New language Kernels, repositories, or broad adapter sets without a named
  consumer, a maintainer, a real deployment path, and integration evidence.
- A durable execution module until a consumer needs crash-step recovery, pending
  approvals, effect cursors, or exactly-once semantics and provides real
  recovery tests.
- Re-running every historical evidence record after documentation changes.
- Broad coding-agent skill comparisons and repeated adoption experiments.
- Full fault, load, live-provider, and operational evidence for integrations
  without an active consumer.
- Additional language implementations or adapters without a maintainer and use
  case.
- Embodied simulation, hardware, or robotics middleware as a general Framework Implementation goal.

These remain valuable later-stage activities; they are not the first developer
experience.

## Ecosystem Boundaries

PRAXO-CORE is the reusable MIT framework, not a product platform. PRAXOVELA,
AKROVELA, other AxisVela products, and independent applications consume the same
public contracts while owning their own state, identity, policy services,
workflow, networking, deployment, and user experience.

Core provides model, tool, policy, event, checkpoint, plugin, stream, and
workspace seams. It does not operate an identity provider, policy decision
service, workflow engine, effect ledger, network control plane, or managed
sandbox. See [ecosystem integration](../../integrations/ecosystem.md) for optional
AxisVela mappings.

## Compatibility Commitments

- Keep the public Go API small and preserve the MIT boundary.
- Keep shared wire changes explicit in `spec/`.
- New public package, module, namespace and type names MUST NOT contain contract version numbers.
  `contract04` is slated for early replacement by versionless names with a bounded alias window.
- Do not widen the Go API merely to simplify a language port or example.
- Let each language keep an idiomatic API; ports are not required to mirror Go
  internals.
- Prefer examples and adapters until a consumer proves a reusable Core gap.
- Preserve published URLs and provide migration guidance for breaking changes.

See [compatibility policy](../status/compatibility-policy.md),
[Core support](../../languages/support.md), and
[language policy](../../contributing/language-policy.md).

## Status and Delivered Work

Moved to [Delivery History and Application Status](../status/delivery-history.md#status-and-delivered-work).

## Adoption Stages

Stage details moved to [Delivery History and Application Status](../status/delivery-history.md#adoption-stages).

<a id="stage-0-decide-whether-core-fits"></a>
<a id="stage-1-run-a-useful-agent"></a>
<a id="stage-2-build-a-real-prototype"></a>
<a id="stage-3-embed-core-in-an-application"></a>
<a id="stage-4-harden-and-maintain"></a>
<a id="stage-5-advanced-and-experimental-integrations"></a>
