# Framework Implementation Stability Acceptance

**Status:** active acceptance policy, 2026-12-08. No Framework Implementation version, support level
or maturity label is raised by this document. The active
[compatibility policy](../project/status/compatibility-policy.md) still applies.

## Meaning Of 1.0

A Framework Implementation 1.0 promises a stable declared API, execution contract, runtime/platform
scope and distribution boundary. It does not promise all Go features, production
certification, arbitrary tool termination or durable execution.

Go retains its v2 module line under the owner's 2026-12-04 decision, with a
narrow documented exception for the governed-default migration; see
[compatibility](../reference/contract-evolution.md#compatibility). It is not
assigned a new 1.0. Other independent SDKs prepare for 1.0. Package versions and
the specification version remain separate, with an exact release-to-spec binding.

## Required Acceptance

| ID | Gate | Evidence |
| --- | --- | --- |
| STAB-01 | Contract and scope | Target spec version, mandatory requirements, optional capabilities and limitations |
| STAB-02 | Governance | Defaults, independent explicit opt-outs, no-effect denials, empty tool scope |
| STAB-03 | Errors | Stable code mappings, native causes, cancellation/deadline, disclosure tests |
| STAB-04 | Lifecycle | Streaming middleware, final call/history consistency, batch failures, cancellation and cleanup |
| STAB-05 | API | Signatures, constructors, field types, exports and compatibility review against last release |
| STAB-06 | Runtime | Minimum supported toolchain and each advertised platform/runtime tested |
| STAB-07 | Artifact | Final payload installed outside checkout; allow/deny and first-run tests |
| STAB-08 | Delivery | Version, package contents, installation docs, license/notices and provenance agree |
| STAB-09 | Maintenance | Named maintenance responsibility, support scope and migration policy |

Each result records the implementation, revision, runtime, artifact digest where
applicable, command, date and outcome. Allowed outcomes are pass, fail, pending,
or not-applicable with a reason. Mandatory gates cannot be waived as
not-applicable. Reusing a test result requires matching inputs; a source test
cannot stand in for a packaged consumer.

The gate inventory is not just a symbol snapshot: parameter/return types,
overloads, constructors, generic constraints, event ordering and documented
defaults are compatibility-relevant. Updating a snapshot does not prove a change
is compatible with the previous release.

## Runtime And Distribution Scope

Free Pascal evidence does not verify commercial Delphi. Octave evidence does not
verify MATLAB. Swift Windows results do not verify macOS. Shared-runtime wrappers
need their own wrapper and packaged-consumer tests in addition to host-runtime
conformance. C/C++ require explicit ABI, ownership and threading contracts.

A deliberately source-only stable Framework Implementation is possible when installation/build and
support boundaries are explicit and independently verified. It must not imply
registry availability. The normal ecosystem package path must be verified when
it is advertised as the supported installation path.

## Independent Decisions

Evaluate Python, TypeScript, Java, C#, Rust and other Core implementations against
the same gates, independently. Current `complete` labels and eleven vector
groups are inputs, not acceptance decisions. A missing mandatory result keeps
the Framework Implementation pending; do not infer readiness from language popularity or age.

Bridge 1.0 stabilizes framing, forwarding, errors, exit codes, backpressure,
cancellation where supported and installation. It does not require a native loop.
Samples consuming another Framework Implementation do not need a fictitious independent release;
state the host version range instead.

## Promotion Rules

The project is maintenance-oriented; these are independent release decisions,
not a synchronized portfolio campaign. Broad adoption, independent reproduction
and production deployment remain separate milestones, not universal prerequisites
for scoped `1.0` acceptance. This policy does not promote any Framework Implementation automatically.

Resolve intended breaking defaults and error behavior before stabilizing the
API. Until acceptance, retain current versions and supported contract claims.
Resolve the retention policy for legacy constructors and independent policy/tool
scope opt-outs. Pass applicable vectors, parity, API and native gates; test the
previous published version's upgrade path. Compatible usage keeps unchanged
consumer checks; intentional migration is documented and tested separately.

Before publication, install the final candidate artifact in an isolated consumer
without repository imports, local replacements or source path dependencies.
Record dependency resolution, an allowed effect, a denied call with zero effects
and packaging negative controls for required runtime files. A reviewer records
the candidate revision, version, digest, environments, commands, results and
limits against STAB-01 through STAB-09, with a per-Framework-Implementation compatibility note.

After publication, retrieve the exact version through the documented distribution
channel and rerun install/run/allow/deny against that immutable payload. Record
distribution acceptance separately from the candidate review and update existing
distribution metadata. A tag, registry presence, rendered page or successful
upload is not consumer acceptance; do not retroactively promote old evidence.
The accountable maintainer or team accepts the maintenance scope explicitly;
organization-level ownership is valid and does not create a response-time SLA.
