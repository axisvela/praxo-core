# Embedding and Execution Profiles

**Design origin: 2026-11-08; source-boundary review: 2027-01-01.** One Agent Execution Kernel, one Core version line,
and three integration levels. These are not three kernels, distributions,
constructor flags, or new public APIs. This design changes no default behavior,
wire schema, or language support promise.

Framework Implementations and adapters version independently; no profile-specific
release line is created.

| Level | Current status | Selection |
| --- | --- | --- |
| Standard Embedding | Existing embedding model. Current `0.5.0` execution governance (`GOV-01..05`) is default on the 30 active Core source bindings unless explicitly opted out (`legacy` / `AllowNoPolicy` / old package versions per implementation); COBOL binds `0.4.0` governance | Embed the loop and configure controls; optional controls still depend on the application |
| Governed Execution Profile | Proposed acceptance design; partial integration evidence | Require explicit authorization, operation binding and failure handling |
| Embodied Integration Profile | Proposed design; AKROVELA selected; P1/F5 and E1-E8 pass; G1-G8 applicable deterministic/local gates pass (G2/G6 simulation not-applicable); no accepted P2/P3 run | Add remote-action and observation requirements for the selected embodied consumer |

The Go reference is the behavioral starting point. Other language implementations
must declare their own supported controls and evidence; the same level name does
not establish language parity. See [Contract and Evidence Status](../project/status/contract-status.md).

## Standard Embedding

The active shared source contract is `0.5.0`; COBOL retains `0.4.0`.
Implemented policy, approval integrity, correlation and governed delegation are
not proposals. The broader deployment acceptance profiles below remain design
requirements, not a certified product, new API or portfolio-wide acceptance.
Consumer evidence keeps its original version and date.

Standard Embedding names the existing ordinary embedding model, not a new
certified profile. Applications use the existing Agent/model/tool interfaces,
configure budgets and optional controls, and own deployment and external effects.

| Core implements | Tests verify | Consumer supplies |
| --- | --- | --- |
| Local model/tool loop, configured policy/HITL, events and cancellation | Declared unit/vector behavior and published-package consumer fixtures | Model adapters, tool implementations, credentials and task-specific controls |
| Session/checkpoint and sandbox contracts | Serialization, resume/adapter behavior in the named tests | Durable storage, effect reconciliation and actual execution isolation |

### Cross-language default governance vs deployment Profile

**Governance-by-default is normative and cross-language; Governed Execution Profile is not.**
Under active `SPEC_VERSION` `0.5.0` (`spec/execution/requirements.md`), `GOV-01` through `GOV-05`
require missing-Policy rejection (unless independently opted out), explicit tool scope
(empty scope = zero tools, omitted scope rejected), assembly-time all-registered snapshots,
run-entry enforcement of frozen configuration, and independence of opt-outs. `0.5.0` also
activates the Execution Correlation Profile (`spec/contract-0.5.0/`), which supplies execution
identity/attempt/revision correlation, not G1-G8 approval or identity proof.

Across Core Framework Implementations, 30 current source bindings bind `0.5.0` (including
PowerShell through the shared C# Core; Swift and OCaml retain their documented platform or
runner scope limits) and COBOL remains on supported `0.4.0`. The spec IDs are versioned, but
source symbols do not all live in one `contract05` package: no `contract05` namespace exists.
Entry forms vary by language (`agent.New`/`NewGoverned`, `ToolScope` or named `AllowedTools` in Go — where `Policy == nil` alone is not an opt-out, `AllowNoPolicy` is explicit, and only legacy paths treat empty `AllowedTools` as unrestricted — governed
`AgentOptions` with `legacy=True` opt-out in Python, `legacy: true` in TypeScript,
`AgentOptions.legacy` in Java/Rust, and per-language equivalents elsewhere). See
[contract evolution](contract-evolution.md) and each implementation's release binding.
Published registry packages can still lag source: consumers must check the installed package's
bound contract and entry defaults. `GOV-01..05` plus opt-outs do not establish G1-G8 deployment acceptance.

Start with the [consumer starters](../getting-started/index.md) and
[adoption guide](../getting-started/adoption.md). Pin the actual package version
and keep deterministic allow/deny tests when connecting a real provider.

## Governed Execution Profile

This is an integration acceptance contract layered on Standard Embedding, not a
separate loop. Its proposed obligations are detailed in
[Governed Execution Profile](governed-execution.md): mandatory policy and explicit
scope, trusted caller/resource binding, final-operation authorization and approval
binding, required-dependency failure handling, context trust, and effect recovery.

Enforcement is split deliberately. Core executes configured hooks and lifecycle
checks; the consumer rejects missing mandatory configuration and supplies identity
verification, durable approvals/evidence where required, isolated execution and
authoritative business-state queries. A policy hook cannot constrain malicious
same-process code. Required evidence failures must follow a defined policy; a
failure after business commit must not trigger blind re-execution.

Published-package governed tests and identity/long-running recipes establish only
their stated assertions. They do not establish general profile implementation,
authentic production identity, persistent approvals, or complete deployment
security. No `Profile: Governed` switch or certification is provided.

The proposed improvement is a unified consumer-owned assembly entry with
structured configuration and dependency checks, not a boolean security promise.
It selects G1-G8 obligations, rejects incomplete assembly before exposure or
execution and never falls back to a less restrictive assembly or legacy defaults. Core, Effect PEP, remote
authority and deployment still enforce their own boundaries. Configuration
validation and tested integration acceptance are separate evidence. See the
[unified assembly design](governed-execution.md#unified-assembly-design); it is
not an implemented reusable package or new Core constructor.

## Embodied Integration Profile

This proposed domain integration adds obligations to the governed acceptance
contract; it does not replace or weaken them. The
[Embodied Integration Profile](embodied-integration.md) defines remote submission,
feedback, observation freshness, cancellation confirmation and effect verification.
AKROVELA is the named consumer and, like PRAXOVELA, embeds PRAXO-CORE as a
product component. A local ROS 2 bridge, F5 simulation scopes, and the E1-E8
deterministic/local component matrix pass; the G1-G8 matrix passes all applicable
gates, with G2/G6 simulation not applicable. Real ROS 2/Gazebo execution, an
independent verifier, and an accepted P2 run remain open before this profile can
be described as an experimental implementation.

The [pilot plan](../project/planning/embodied-pilot.md) proposes a consumer example, one
experimental middleware adapter and a consumer-local operation/observation
protocol using existing seams. It reuses governed assembly and requires G1-G8
plus E1-E8. New integration protocol work does not automatically become Core API
or shared wire; promotion follows consumer evidence and compatibility review.

A tool can call a robot service today without satisfying this proposed profile.
Neither that call nor a simulation pass establishes hardware safety, real-time
control, certified isolation or emergency-stop behavior.

## Selection and Composition

| Requirement | Starting point |
| --- | --- |
| Local assistant or deterministic tool-loop prototype | Standard Embedding; choose controls explicitly |
| Protected enterprise tools or tenant-sensitive operations | Governed acceptance design plus consumer-owned enforcement/evidence |
| Robot or embodied service integration | Governed obligations plus the embodied design and a bounded consumer pilot |
| Durable distributed workflows or safety controller | An external workflow/execution/safety authority; none of these levels supplies it |

These levels are not mutually exclusive runtime modes or a security score.
Selecting a stronger label does not create external controls. State missing
requirements and unsupported capabilities rather than silently falling back to
Standard Embedding. Keep the ordinary embedding path available.

## Claims and Compatibility

The proposed [Execution Correctness Suite](../project/planning/execution-correctness-model.md)
defines failure-boundary acceptance across EC-D, EC-I and EC-O tracks. It is an
inventory, not evidence that either profile is implemented or has passed.

For a scoped integration evaluation, record the level/design revision, package
versions and artifact hashes, consumer scenario, enforcing component for each
requirement, configuration, actual tests/results and remaining gaps. Distinguish
implemented controls, fixtures, proposed controls and unverified deployment
properties. This is an evidence description, not a new wire format or certificate.

`agent.Profile` in Go is an optional struct of non-security run defaults (`SystemPrompt`,
`ToolChoice`, `MaxSteps`, `MaxTokens`, retry/context defaults) applied only when set in
`Options.Profile`; it is not automatically applied and has no Policy or tool-scope fields.
`model.ProviderProfile` describes model capabilities, and workspace runtime profiles describe
adapter capabilities. None is an execution-profile attestation or automatic enforcement.

### `contract04` naming is historical, not a version gate

`contract04` (and `*04*` symbol names) were introduced for the `0.4.0` governance/configuration/
delegation components. Under `0.5.0` those components are retained and bound to current
`0.5.0` source versions, while `0.5.0` correlation lives in normal `Agent`/correlation APIs
and each language's equivalent seam. `contract04` is a historical namespace label, not the
active contract version and not proof that a package only implements `0.4.0`. Embedding `04`
in public API names was a design mistake; new versionless entry points (`governed_delegation`
family and separate versionless config/MCP namespaces) and retirement of `contract04` are
tracked as a near-term P0 item in the [roadmap](../project/planning/roadmap.md#current-priorities).

Prefer existing seams. Any future shared API/wire promotion requires a named
consumer, negative tests, compatibility review, normative `spec/` updates when
applicable, parity/conformance checks and consumer verification. Profile names
do not bypass these requirements or create new release lines.
