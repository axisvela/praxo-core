# PRAXO-CORE Overview

PRAXO-CORE is the MIT-licensed agent framework behind PRAXOVELA and other
AxisVela products that embed it, including AKROVELA. It exists so that products
and external integrators can build governed agents without rebuilding the agent
loop, provider abstraction, tool contracts, memory boundary, event boundary, or
scheduler contract.

## What It Is

- a multi-language framework with independently versioned Framework Implementations;
  Go is the reference, alongside Python, TypeScript, Java, Rust, C#, R, and other languages
- provider-neutral
- tool-driven
- memory-aware
- event-observable
- policy-gated
- sandbox-ready
- checkpointable
- plugin-extensible through the frozen runtime plugin contract

## What You Can Build Today

Use the canonical [task-to-path table](index.md#task-to-path-table) to choose a
task and the layer that proves it. Language entry points are grouped by what a
developer can build now, not only by contract tier:

- **Published-package governed starter:** Go, Python, TypeScript, and Java.
  Install, run a deterministic model, and prove allow/deny with the governed
  negative checks.
- **Published-package allow/deny starter:** Ruby, PHP, Elixir, and Lua. These
  consumer starters prove installation and deterministic allow/deny,
  not the full four-language governed matrix.
- **Published package or source release with runnable examples:** Rust, C#, R,
  Dart, Erlang, Haskell, Perl, and PowerShell. Check the registry version before
  installing.
- **Source Core with deterministic examples:** C, C++, Fortran, COBOL, Julia,
  MATLAB/Octave, Swift, D, Nim, V, Zig, OCaml, Objective-C, and Delphi / Free
  Pascal. Some have no package-registry publication or pending upstream review.
- **Shared-runtime samples and bridges:** JavaScript, Kotlin, Scala, Groovy,
  Clojure, Visual Basic, and F# use a host Core; Shell, Lisp, Tcl, and Prolog use
  the bridge runtime.

See [Language Implementations](../languages/index.md#what-you-can-build-today)
for the exact groups and [registry publication status](../languages/registry-status.md)
for package state. These paths do not imply production readiness or full Go
feature parity.

## What It Is Not

- PRAXOVELA the product
- a model provider
- a memory database
- a workflow engine
- a verification system

## Configuration And Service Direction

**Embedding is the existing primary path:** inject a native Framework
Implementation and host-owned dependencies directly into another application.
It does not require portable configuration, a service process, or a UI.

The [portable configuration proposal](../reference/portable-configuration.md)
keeps one Agent per definition. The [configured service design](../reference/configured-service.md)
allows a host to select one or many such definitions behind a common, versioned
API while each backend retains its native Framework Implementation. A reusable
UI would be an independent API-client project, not a Core dependency or a product
control plane. Configurable services, the common API, and shared UI are long-term
work after the participating implementations' 1.0/stable baseline and a separate
entry review; Go retains v2. Current work stabilizes the embeddable framework and
configuration foundations, not those services. Experimental building blocks are
not cross-language service compatibility or production-hosting claims.

## Relationship

```text
praxo-core (MIT)
  |
  +-- PRAXOVELA (AGPL product)
  +-- AKROVELA (AGPL product)
  +-- external integrators
```

PRAXOVELA and AKROVELA remain separate AGPL products with different positioning.
Both embed the MIT framework as a component of their own products; the framework
is a separate work so it can be embedded without AGPL obligations. Core does not
acquire their product state or domain authority.

## Multilingual Framework Implementations

The Go module is the reference implementation. Independent Framework Implementations
follow versioned language-neutral contracts in `spec/`. Each release declares its
exact contract binding and supported capabilities, verified through the applicable
vectors and native tests. Shared wire shapes follow that declared contract;
source APIs use idiomatic names and declare their own scope. The design is in
[Core contract and design](../contributing/core-design.md); implementation types,
distribution, and limitations are described in the [Core support policy](../languages/support.md).

## Runtime Plugin Plane

`pkg/plugin` defines the contract kinds, Manifest v1, lifecycle FSM, guarded
adapter registry, per-plugin scope, resource limits, and telemetry. Process and
WASM hosts live under `pkg/plugin/host`, generic bridges under
`pkg/plugin/bridge`, and the conformance kit under `pkg/plugin/tck`.
Materialization, signature trust, SBOM/evidence, and rolling updates remain
product-owned.
