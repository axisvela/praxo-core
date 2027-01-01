# Execution Contract 0.5.0 Activation And Migration Record

**Status:** archived release/activation record. Not an active or proposed runtime
fixture.

**Active normative component specification:** [../../contract-0.5.0/README.md](../../contract-0.5.0/README.md).
Active component fixtures are bound through `spec/contract-versions.json`
(`"components": "contract-0.5.0"`). This directory retains the machine scope
manifest, migration review, runner inventory, error-mapping review and activation
record; this file is the activation narrative context and is not a runtime fixture.

## What This Record Holds

- [contract.json](contract.json): target spec scope, execution-correlation
  component definition, activation gates and release-binding policy.
- [migration.json](migration.json): accepted migration review and per-release
  claims for the 30 active Core source candidates (Go reference `go/v2.27.0`
  and 29 non-Go implementations); COBOL remains bound to supported `0.4.0`.
- [runners.json](runners.json): runner inventory matching every `(language, releaseTag)`
  pair in `spec/implementation-bindings.json`.
- [errors.json](errors.json): reviewed error-mapping decision for the two
  correlation profile error codes.

## Activation Summary (2026-12-30)

`SPEC_VERSION` `0.5.0` activates the execution correlation profile
(`spec/contract-0.5.0/`). The `0.4.0` vectors, wire, execution and component
fixtures are frozen in `spec/vectors-0.4.0`, `spec/wire-0.4.0`,
`spec/execution-0.4.0` and `spec/contract-0.4.0` as a supported contract.
The Go reference source `go/v2.27.0` and the 29 non-Go Core
implementations carry active `0.5.0` source bindings; all 30 current source
tags, including patch tags for C#, Dart, Elixir, Lua, Perl and R, are pushed. COBOL remains bound to the
supported `0.4.0` contract. All 30 active implementations pass the 56 correlation
vectors and 24 COR model scenarios; lifecycle-v1 OTel adapter sources exist in
Go, Python, TypeScript, Java, Rust, C, C++, C#, D, Elixir, Julia,
MATLAB/Octave, PHP, R, Swift and V. Real product services, sandbox,
identity/policy/world-state systems, native MATLAB and live OTLP collector
acceptance remain unrun-live gates.
