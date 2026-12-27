# Execution Contract 0.4.0 Activation And Migration Record

**Status:** archived release/activation record (moved from the retired
`spec/proposals/0.4.0/` directory on 2026-12-27). Not an active or proposed
runtime fixture.

**Active normative component specification:** [../../contract-0.4.0/README.md](../../contract-0.4.0/README.md).
Active component fixtures are bound through `spec/contract-versions.json`
(`"components": "contract-0.4.0"`). This directory retains the machine scope
manifest, migration review, runner inventory, error-mapping review and activation
record; this file is the activation narrative context and is not a runtime fixture.

## What This Record Holds

- [contract.json](contract.json): target spec scope, component definitions,
  activation gates and release-binding policy (`activatedOn: 2026-12-24`, five
  `activation` gates `complete`). Component `fixtures` point to active
  `spec/contract-0.4.0/` and `spec/portable-config/` files. `expansions` lists
  subsequent implementation onboarding batches.
- [migration.json](migration.json): accepted migration review (`status: accepted`),
  invariants (`noTagRebinding`, `existingReleaseBindingsUnchanged`), intentional
  changes and per-release `publicReleaseClaims` / `firstPartyPraxoCoreClaims`.
- [runners.json](runners.json): runner inventory matching every `(language, releaseTag)`
  pair in `spec/implementation-bindings.json`.
- [errors.json](errors.json): reviewed error-mapping decision (`status: proposed`
  is the retained review-document status field; activation gate `errorMappings`
  is `complete` and zero wire codes / operations vocabulary entries were added).
- [governance-vectors-review.md](governance-vectors-review.md): historical
  governance-vector proposal narrative and adjudication pointer; now superseded
  by the active `spec/contract-0.4.0/governance.json` fixture.

## Activation Summary (2026-12-24)

The project owner selected activation of governance, portable configuration/MCP
and governed delegation for declared scopes with first-party consumer owner
`praxo-core` (`first-party-framework-runtime`). Initial activation bound
`go/v2.24.0`, `python/v0.26.0`, `typescript/v0.26.0` and `java/v0.26.0` to `0.4.0`
on `vectors`/`wire`/`execution`, moving `0.3.0` to `supported` on its frozen
`vectors-0.3.0`/`wire-0.3.0`/`execution-0.3.0` directories and keeping `0.2.0` on
`vectors-0.2.0`/`wire-0.2.0`. Batch-2 expanded public native three-component
claims to Rust, C#, C, PHP, Ruby and Lua.

Go/Python config and delegation remain first-party internal host composition
(`internal/praxohost`, `praxo/_candidate_host.py`) and are not external public Go
`pkg/...` or Python snapshot API additions. Public `SubagentManager` and legacy
`0.3.0` loaders are unchanged. Independent external adoption stays `pending`
(`externalAdoptionStatus`), separate from contract activation.

See [public 0.4.0 reference](../../../docs/reference/contract-0-4.md) for the
human-readable status summary.
