# PRAXO-CORE Julia

PRAXO-CORE (praxo-core, praxocore) is an embeddable, MIT-licensed native Julia
AI agent framework. This standalone source package is version `__VERSION__`.
It includes agent execution, tools, policy hooks, human-in-the-loop approval,
checkpoints, provider adapters and execution events.

## Installation

Requires Julia 1.13 or later and JSON.jl 0.21. General Registry publication is
pending. Install from a standalone repository revision, not a monorepo subdirectory:

```julia
using Pkg
Pkg.add(url="https://github.com/axisvela/PraxoCore.jl.git", rev="<verified-commit>")
```

Replace `<verified-commit>` with a reviewed commit containing this version.
This local builder does not update that repository. A pending remote 0.11 source
is not this 0.13 package; do not assume a matching remote revision or tag exists.
Installation and dependency resolution may require network access.

## Offline Quickstart

After installation, this example uses no network, credentials or external tools:

```julia
using PraxoCore

options = AgentOptions(StaticModel("Hello from Julia"))
result = run_agent(Agent(options), Session("quickstart"), "Say hello")
@assert result.output == "Hello from Julia"
println(result.output)
```

The legacy `AgentOptions` defaults do not require a policy or tool scope. This
example registers no tools and performs no external actions. For governed
execution, configure policy and an explicit tool scope; the candidate execution
API has separate fail-closed governance defaults. Policy hooks are not a sandbox.

## Tutorials And Applications

- [Scenario tutorials](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial)
- [Mechanism examples](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples)
- [Scientific computing copilot](https://github.com/axisvela/praxo-core/tree/main/language/julia/application): source and deterministic tests, not portfolio acceptance or registry publication.
- [Julia documentation](https://axisvela.github.io/praxo-core/languages/julia/)

## Verification

The package contains the full canonical `src/` and `test/` trees, conformance
scripts and their shared fixtures. Only the two monorepo fixture-root lookups
listed in `PROVENANCE.json` are relocated to the package root. Inputs are
normalized to LF. No monorepo `Manifest.toml` or native build artifacts are bundled.

From this standalone directory, `julia --project=. -e 'using Pkg; Pkg.test()'`
runs the package tests, including public dispatch and loopback Downloads HTTP
regressions. `julia --project=. conformance/run.jl` runs bundled contract vectors.
The canonical CI additionally develops this package into a fresh consumer
environment before calling `Pkg.test("PraxoCore")`.

The optional Kelivela integration test requires its separately installed SDK;
it is not part of `Pkg.test`. Process-host integration checks and external
provider acceptance are not established by package tests. Checkpoints do not
provide external transactions or exactly-once execution.

## Community

- [Issues](https://github.com/axisvela/praxo-core/issues)
- [Discussions](https://github.com/axisvela/praxo-core/discussions)
- [Security](https://github.com/axisvela/praxo-core/blob/main/SECURITY.md)
- [MIT license](LICENSE)

Staging and consistency checks are local evidence only, not proof of remote
synchronization, registry availability, live-provider verification or production readiness.
