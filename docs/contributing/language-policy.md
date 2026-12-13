# Language Implementation Policy

This page defines public contribution requirements, not a schedule or a promise
to implement additional languages. Current scope is recorded in the
[language matrix](https://github.com/axisvela/praxo-core/blob/main/spec/languages.md).

## Target Framework, Declare the Current Stage

- Framework is the default target for independently implemented languages that
  can support the shared core contract. `Core` remains the existing scope identifier.
- Wire is an intermediate stage toward Framework. It currently implements only
  its declared serialization and wire surfaces; it must not be advertised as a
  complete Framework before the public API and behavior are implemented and verified.
- Bridge delegates execution through the [bridge contract](https://github.com/axisvela/praxo-core/blob/main/spec/bridge.md).
- Sample reuses an existing runtime package.

Wire-only is a final scope only when documented language or runtime technical
limitations prevent a complete Framework implementation. Record the specific
unsupported requirements and the evidence; do not infer inability from a
missing toolchain, incomplete work, low demand, or lack of a maintainer.
An exception must be explicit in the language's support documentation and matrix.

The default target is not a release promise or permission to skip consumer,
maintenance, conformance, security, or licensing gates. Current stage, final
target, feature coverage, verification, and distribution are separate facts.

JavaScript reuses TypeScript; Kotlin, Scala, Groovy, and Clojure reuse Java;
Visual Basic and F# reuse .NET; the OpenCL sample reuses the C Core. Do not
create another agent loop for the same runtime without a concrete consumer need
and a maintenance owner.

## Required Evidence

| Type | Required checks |
| --- | --- |
| Core | All declared core vector groups, parity inventory, API snapshot, build and language tests |
| Wire | Declared wire/subset vectors, serialization and error-code tests |
| Bridge | Framing, exit codes, errors, and bridge contract tests |
| Sample | Build or execute against the host package |

New native loops require a named consumer and a maintenance owner. This controls
implementation sequencing, not whether Framework is the final target. Shared vectors
do not replace tests for cancellation, concurrency, path containment, or other
security-sensitive behavior.

## Behavior Evidence

Contract conformance and agent-behavior evidence are separate; there is no
capability tier.

- The wired set covers all twenty Behavior Lab scenarios.
- Scenario-isolated evidence uses a named test per scenario and is strict-gated
  for Go, Python, TypeScript, and Java.
- Other wired implementations may use native-suite evidence; the matrix records
  that the failure is not isolated to one scenario.
- A new scenario must be added to the wired set or carry an explicit
  `unsupported` reason in the matrix.
- Implementations outside the lab keep contract conformance unchanged.

## Public Documentation

Call each language implementation a **Framework Implementation**, not a Language
SDK or a client for a required Go service. Keep PRAXO-CORE, praxo-core,
praxocore, package names, imports, and technical `Core` scope identifiers
unchanged. Shared-runtime samples and bridges keep their explicit delivery forms.

Every delivered implementation needs a language entry page, a source README,
installation or build instructions, supported contract version, limitations, and
test commands. Distinguish source tags from registry publication. Update the
matrix and parity inventory with changes to the declared scope. Record a support
level only after a maintainer confirms it; do not infer official support from
maturity, a source tag, or registry availability.
Wire entries state Framework as their target unless a documented technical
exception applies. Do not change the current scope to Core merely because that
is the target, or because a conformance runner passes core vectors.

All Core implementations remain MIT. Dependencies require compatible licenses; provider
credentials, tenant data, and product-only behavior do not belong in the Core.
