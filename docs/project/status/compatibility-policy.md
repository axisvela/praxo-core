# Compatibility and Deprecation Policy

**Status:** public policy for the v2 module line. This page defines what
PRAXO-CORE treats as compatible, how additions are reviewed, and how removals
happen.

## Related Pages

- [Compatibility](version-compatibility.md) is the reference for compatibility behavior.
- [Contract Status](contract-status.md) records the current implementation state.
- [Roadmap](../planning/roadmap.md) states public compatibility commitments.

## Versioning

PRAXO-CORE uses clean semantic versioning:

- `v2.x.y` is the current module line.
- Patch releases fix behavior without changing exported declarations.
- Minor releases add backward-compatible functionality.
- A breaking change requires `v3.0.0` and a new module path.

Optional adapters have independent tags such as `adapters/mcp/v0.3.0`. Their
versions do not imply a core version and vice versa.

Tag namespaces are fixed:

- praxo-core common part: root `vX.Y.Z`, matching `VERSION`.
- Go reference core source: `go/vX.Y.Z`, matching `language/go/VERSION`.
- Go module publication: `vX.Y.Z` on `axisvela/praxo-core-go` (unprefixed,
  required by the module proxy).
- Contract: `spec/vX.Y.Z`; the tag for the active contract must match
  `spec/SPEC_VERSION`.
- SDKs: `<language>/vX.Y.Z`.
- Optional adapters: `adapters/<name>/vX.Y.Z`.
- Documentation is not independently tagged; it builds from `main` and records
  behavior in release notes and the compatibility matrix.

Root tags through `2.20.0` were shared with Go source releases. Those tags are
immutable; new Go source releases must use `go/vX.Y.Z` and must not consume a
root `vX.Y.Z` tag.

`python -m scripts.checks.check_version_tags` enforces the contract tag/version
mapping; `--no-tags` validates the catalog and bindings without requiring local
tags.

## Covered Surface

The compatibility promise covers exported `pkg/...` declarations:

- exported interfaces and their method sets
- exported struct field names, types, and JSON tags
- exported function and method signatures
- exported constants and typed string values
- error sentinels and typed error codes
- documented wire contracts:
  - plugin Manifest v1 and host envelopes
  - event names, payload fields, and stream kinds
  - JSON Schema subset semantics documented in `pkg/tool/jsonschema`
- optional module import paths and their declared minimum core version

Not covered:

- concrete adapters outside the declared adapter surface
- unexported helpers
- examples
- test-only packages
- behavior explicitly marked experimental

## Additive Changes

A minor release may add:

- a new package
- a new function, type, constant, or variable
- a method to a concrete type when it does not change an exported interface
- a new optional interface implemented by an existing type
- a new exported struct field only when the struct is documented for keyed
  literals and the field is optional
- a new optional JSON field or event data key

Adding a method to an exported interface is breaking unless the interface is
explicitly documented as extensible. Prefer a new optional interface.

Adding a field to an exported struct can break unkeyed composite literals.
Treat it as breaking unless the type is documented as keyed-literal-only.

## Breaking Changes

The following require a major release:

- removing or renaming an exported declaration
- changing a function or method signature
- changing an exported interface method set
- removing or renaming a struct field or JSON tag
- changing a typed constant string value or error sentinel
- changing event type strings, stream kinds, plugin manifest fields, or host
  envelope fields
- tightening validation so previously valid input is rejected
- changing a documented default in a way that alters behavior
- changing a wire format without a versioned compatibility path

## Behavioral and Validation Changes

### Legacy `SubagentManager` Removal Exception (2026-12-30)

On 2026-12-30 the project owner approved a narrow named exception to the
ordinary v2 deprecation rule: remove the legacy ungoverned `SubagentManager`
public symbols immediately from the Go `v2` module line instead of keeping them
through an additional minor release. This exception is limited to:

- `pkg/agent/delegation.SubagentManager`, `NewSubagentManager`, and its
  `Launch`, `Check`, `Wait`, `Update`, `Cancel`, `Prune`, and `List` methods;
- the corresponding `pkg/agent` aliases `SubagentManager` and
  `NewSubagentManager`.

No other Go `v2` declaration is removed by this exception. Shared delegation
data contracts (`SubagentMode`, `SubagentStatus`, `SubagentRequest`,
`SubagentResult`, `SubagentRunner`, `ControllableRunner`, `SubagentTask`, and
`ErrSubagentUpdateUnsupported`) remain available, and `contract04` governed
delegation aliases remain valid. The replacement is the public governed
delegation engine in `pkg/agent/governeddelegation` (`New`, `NewManager`,
`Node`, `Manager`, `Handle`, `Limits`, `ParseLimits`) with the existing
`contract04` facade; `adapters/multiagent.Supervisor` keeps its runner-based
convenience API without depending on the removed symbols. There is no shim:
callers pinned to `v2.26.0` retain the old declarations, while source releases
after this change require migration to the governed engine. This named removal
does not relax additive-only rules for any other `pkg/...` API and makes no
shared-wire change.

### Non-Go Legacy Manager Removal Migration (2026-12-30)

For the `0.x` Core implementations that exposed legacy ungoverned named
`SubagentManager` symbols (Python, TypeScript, Java, Rust, C#, PowerShell, PHP,
Swift, D, Dart, Delphi, Elixir, Ruby, and V), the 2026-12-30 migration removes
those named manager symbols and migrates in-repo callers, tests, examples, and
documentation to each implementation's governed delegation engine (then exposed
through `contract04` facades for those 14 languages; see the Versionless API Naming
section for the planned move to `governed_delegation` names). Shared `Subagent*`
DTO/runner types and update-unsupported error contracts remain. This was a breaking
source change for those `0.x` lines and required a minor source release and migration
note; previously published packages retain their earlier APIs. The other Core
implementations also provide their own governed delegation entry points (some named
without `contract04`, such as `px_deleg04_*` or `governed_delegation`), with serial or
threaded execution documented per row. Only low-level DTO/`subagent_run` helper seams
lack governance by themselves. No shared wire format changed.

### Governed-Default Migration Exception

On 2026-12-04 the project owner explicitly selected the existing Go v2 module
line for the proposed governed-default migration, rather than a v3 module path.
This is a limited exception to the default-change major-version rule, not a
claim of backward compatibility. Activation requires an identified v2 minor
release, explicit policy/tool-scope opt-outs, migration notes, reference and
consumer tests, and a supported spec-version binding. No default changes merely
because this exception is recorded. Source removals, unrelated lifecycle changes
and shared-wire breaks remain subject to the ordinary rules. See
[Execution Contract Evolution](../../reference/contract-evolution.md).

### General Rules

Validation tightening and behavior changes are breaking by default when documented
valid input or a documented default changes. A patch release may correct behavior
only when all of these hold:

- the normative specification or existing exported documentation already required
  the new behavior, and the old behavior contradicted it;
- rejected input was outside the documented valid domain, malformed, or unsafe;
- tests or consumer evidence show no documented valid usage depends on the old
  behavior;
- the changelog, compatibility note, and release notes identify the correction
  and any migration step;
- security fixes follow the same evidence rule and document why earlier input was
  not valid under the contract.

If previously documented valid usage must break, provide an opt-in compatibility
path or require a major release. A security exception that cannot preserve that
path must be explicit, approved in the release review, and documented with the
affected behavior and residual risk.

Event ordering, lifecycle callbacks, retry/cancellation semantics, and checkpoint
projection are compatibility-relevant even when exported declarations are
unchanged. They require behavioral tests, a conformance-vector update where the
contract covers them, a release note, and consumer verification for the affected
scope. Do not classify a patch as behavior-free solely because `api/` is
unchanged.

## Deprecation

1. Mark the declaration as deprecated in its doc comment and in
   `CHANGELOG.md`.
2. Keep the old declaration working for at least one minor release.
3. Document the replacement and migration path.
4. Remove it only in the next major release, unless a security issue requires
   faster removal. Security removals must be documented in the release notes.

Deprecated declarations remain covered by the compatibility promise until
removal. Do not silently change their behavior.

## Optional Module Rules

- Tag optional modules as `adapters/<name>/vX.Y.Z`.
- Never move or reuse an existing module tag.
- Declare the minimum compatible core version in the module's `go.mod`.
- Keep provider SDKs out of the core module.
- A module may release independently when its provider or protocol changes.
- Adapter compatibility is tested against the declared core version and the
  published-consumer module.

## Multi-language Core implementations

The `spec/` tree is the normative contract for the Python, TypeScript, and Java
Core implementations. Go remains the reference implementation.

- `spec/SPEC_VERSION` versions the contract independently of Core versions.
- Each Core implementation declares the `SPEC_VERSION` it implements and versions
  independently.
- Wire changes (JSON field names and casing, event types, stream kinds, plugin
  Manifest v1 and envelopes, error codes) are breaking for every Core implementation.
- Behavioral changes require a conformance-vector update and a Core implementation minor
  release.
- While a Core implementation is `0.x`, a breaking source or behavioral change requires a minor
  version and a migration note; a patch must not silently break documented valid
  usage. Wire changes still require `spec/` coordination regardless of Core
  version.
- Source APIs map one-to-one with idiomatic per-language names; parity is
  tracked in `spec/parity.md`.
- A Core implementation may not implement a contract feature that the Go reference lacks.
- A `pkg/...` change that alters documented wire behavior must update `spec/`
  in the same change.
- The additive optional-field rule for Go structs does not by itself authorize a
  new field in shared `spec/wire/`. Follow the normative rules in
  [`spec/README.md`](https://github.com/axisvela/praxo-core/blob/main/spec/README.md).
  A shared-wire addition is breaking when a shipped consumer rejects unknown
  fields, existing vectors fail, or behavior changes. Optional profiles do not
  bypass this review.
- Status words such as implemented, proposed, experimental, and verified are
  defined in [Contract and Evidence Status](contract-status.md); they do not
  replace the coverage labels in `spec/parity.md`.

### Stability Stages

A Core implementation can declare a stable API before it publishes `1.0`; the
declared source and package scope define the promise, not the version string.
Apply these rules per implementation, not to the language matrix as a whole:

- `0.x`: a breaking source or behavioral change requires a minor release and a
  migration note. A patch must not silently break documented valid usage.
- `1.x` and later:
  - a patch release may correct behavior only when the correction meets the
    evidence rules in [Behavioral and Validation Changes](#behavioral-and-validation-changes);
  - a backward-compatible addition is a minor release;
  - a change to documented valid input, a documented default, event ordering,
    lifecycle semantics, or wire behavior requires a major release or a
    documented opt-in compatibility path.
- `SPEC_VERSION` is versioned independently of any Framework Implementation release.
- `complete` in the
  [language matrix](https://github.com/axisvela/praxo-core/blob/main/spec/languages.md)
  records declared-scope conformance. It does not raise a version, publish a
  package, or change these rules.

## Release Gates

### Framework Implementation 1.0 Readiness {#sdk-1-0-readiness}

The project is maintenance-oriented. Independently versioned `0.x` Core SDKs
advance to `1.0` individually; Go stays on its existing `v2` module line.
Maintenance direction does not declare any Framework Implementation ready or change best-effort
support. Use this checklist for a selected Framework Implementation, not as a portfolio release gate.

The canonical checklist is [Framework Implementation Stability Acceptance](../../contributing/sdk-stability.md),
STAB-01 through STAB-09. It covers scope, governance, errors, lifecycle, API,
runtimes, artifacts, delivery and maintenance. Candidate review precedes
publication; acceptance of the retrieved published payload follows separately.
A source tag or `complete` maturity label is not approval. Unready SDKs remain
`0.x` under the existing compatibility rules. Broad adoption, independent
reproduction and production deployment are separate milestones, not universal
prerequisites for a scoped `1.0`; no production-security certification is implied.

### Existing Release Checks

A release candidate must pass:

- `api/` snapshot and diff review
- root module test, vet, build, race, fuzz, staticcheck, and govulncheck
- independent adapter test, vet, and build
- published-consumer test with no local `replace`
- `spec/` conformance vectors and the parity linter for every shipped Core
- strict docs build
- `CHANGELOG.md`, `VERSION`, compatibility notes, and release notes updated
- SBOM and checksums generated by the release workflow

## How to Review a Change

Ask these questions before merging:

1. Which exported declarations change?
2. Is the change additive, behavioral, or breaking?
3. Is an existing interface method set affected?
4. Does an unkeyed struct literal become invalid?
5. Does a JSON tag, event type, stream kind, or plugin field change?
6. Is a default or validation rule tightened, and was the rejected input valid
   under the previous documented contract?
7. Is the change covered by the API snapshot diff and a consumer test?
8. Is a deprecation period required?
9. Does an optional module need a new tag?
10. What does the release note say the change does not prove?

## Related Documents

- [Compatibility](version-compatibility.md)
- [API freeze inventory](api-stability.md)
- [Release process](../release/releasing.md)
- [Event schema](../../reference/events.md)
- [Plugin authoring](../../guides/plugins.md)
- [Plugin trust and SBOM](../../security/plugin-trust.md)

## Versionless API Naming (`contract04` Migration Plan)

Recorded 2027-01-01: naming public APIs after a contract version (`contract04` and `*04*` symbols) was a design mistake. A contract version describes a shared specification baseline, not a permanent package identity; `0.5.0` bindings already reuse that `0.4.0` surface.

Binding rules going forward:
1. **No version digits in new public names.** New packages, modules, namespaces, classes, functions and methods must not embed contract version numbers (`04`, `05`, `0_5`, etc.), nor version-named Wire field identifiers in normal API namespaces. Do not create `contract05`.
2. **Governed delegation canonical name:** use the versionless `governed_delegation` concept across Framework Implementations with language-idiomatic spelling (`governeddelegation` for Go package/module, `governed_delegation` in snake_case languages, `governedDelegation` in camelCase functions/modules, `GovernedDelegation` in PascalCase types/classes). `contract04` delegation entry points become compatibility re-exports/aliases.
3. **Other `0.4.0` components stay separate:** portable configuration and MCP move to versionless configuration/MCP namespaces, not under delegation names. Existing `*04*` public symbols get versionless equivalents in the same area.
4. **Non-breaking-first sequence:** ship tested versionless facades in the implementation's next minor release (Go v2 changes still obey Go v2 compatibility policy; frozen `pkg/...` roots are not widened without their normal review), switch docs/examples/REGISTRY/llms defaults immediately when facades are available, and label the version-numbered names deprecated aliases with the exact removal release policy. Alias removal happens only in a compatibility-approved breaking release (new Go major line or a documented `0.x` minor bump per `0.x` policy) with consumer migration notes; never rewrite published tags or immutable registry artifacts.

