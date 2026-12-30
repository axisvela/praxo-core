# PRAXO-CORE

[English](README.md) | [简体中文](README.zh-CN.md)

[![CI](https://github.com/axisvela/praxo-core/actions/workflows/ci.yml/badge.svg)](https://github.com/axisvela/praxo-core/actions/workflows/ci.yml)
[![Docs](https://img.shields.io/badge/docs-axisvela.github.io-blue)](https://axisvela.github.io/praxo-core/)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**An embeddable MIT-licensed agent framework with explicit policy controls,
checkpoints, and event tracing.**

PRAXO-CORE (also written praxocore) lets you build governed agents inside your own
product without rebuilding the agent loop, model abstraction, tool contracts, or
execution boundaries. Use your own model providers and integrations. AxisVela
products are not required.

[Documentation](https://axisvela.github.io/praxo-core/) |
[Quickstart](docs/getting-started/quickstart.md) |
[Language Implementations](docs/languages/index.md) |
[Examples](docs/getting-started/examples.md)

## Start Here



1. **Deterministic embed:** choose a language implementation, install its
   published package, use a fixture model, register one tool, and run one
   allow/deny check. Five minutes is a target with the toolchain installed, not a
   measured result. See the [language implementations](docs/languages/index.md)
   and [consumer starters](docs/getting-started/coding-agents.md).
2. **Governed acceptance:** add final tool reauthorization, HITL, negative tests,
   and zero-effect denial checks. Read the
   [application integration checklist](docs/guides/application-integration-checklist.md).

You do not need the full language matrix, evidence taxonomy, or every adapter
before your first run.

## Choose Your Language

| Language | Package | Recorded registry version | Start |
| --- | --- | --- | --- |
| Go | `github.com/axisvela/praxo-core-go/v2` | `v2.26.0` | [Go module repository](https://github.com/axisvela/praxo-core-go) |
| Python | `praxo-core` | `0.28.0` | [Python consumer](docs/getting-started/consumer-python.md) |
| TypeScript | `@axisvela/praxo-core` | `0.28.0` | [TypeScript consumer](docs/getting-started/consumer-typescript.md) |
| Java | `com.axisvela:praxo-core` | `0.20.0` | [Java consumer](docs/getting-started/consumer-java.md) |
| Rust | `praxo-core` | `0.27.0` | [Rust implementation](docs/languages/rust/index.md) |
| C# | `Praxo.Core` | `0.25.0` | [C# implementation](docs/languages/csharp/index.md) |
| R | `praxocore` | `0.27.0` | [R implementation](docs/languages/r/index.md) |
| Ruby | `praxo-core` | `0.26.0` | [Ruby consumer](docs/getting-started/consumer-ruby.md) |
| PHP | `axisvela/praxo-core` | `0.27.0` | [PHP consumer](docs/getting-started/consumer-php.md) |
| Elixir | `praxo_core` | `0.26.0` | [Elixir consumer](docs/getting-started/consumer-elixir.md) |
| Lua | `praxo-core` | `0.23.0-1` | [Lua consumer](docs/getting-started/consumer-lua.md) |

Framework Implementations with native APIs; see the full [implementation directory](docs/languages/index.md) and the
[dedicated repository index](docs/languages/repositories.md).

Recorded registry versions come from `language/registry-metadata.json`
(`published_version`) and can lag working source versions; see
[Registry Publication Status](docs/languages/registry-status.md).
Java Maven Central `0.20.0` predates contract `0.4.0`; the built
contract `0.4.0` JAR is on GitHub Release `java/v0.28.0`; Maven Central
publication remains `0.20.0`. PowerShell
(`praxo-core-ps` on PowerShell Gallery) is a shared-runtime wrapper over the
C# Core, not an independent runtime loop.

## Why PRAXO-CORE

- **Explicit governance:** policy hooks, tool authorization, and HITL decisions.
- **Checkpoint and session contracts:** message-history continuation and application-owned recovery, not durable execution.
- **Observable behavior:** structured events and optional OpenTelemetry integration.
- **Provider-neutral embedding:** model, memory, tool, retrieval, and sandbox interfaces.
- **MIT boundary:** optional integrations stay separate from the core framework.

### Implements, Verifies, Requires

**Governed, Embeddable Agent Execution Kernel** describes an embedding boundary,
not a turnkey enterprise security system. Each language implementation declares its own scope and evidence; no single
implementation is assumed to provide every other implementation's features.

| Area | What Core Implements | What Tests Verify | What the Consumer Must Supply |
| --- | --- | --- | --- |
| Governed | Policy hooks, tool authorization and HITL integration | Configured allow/deny and approval paths | Authentication, policy configuration and enforcement; current Go source requires Policy unless explicitly opted out, plus explicit tool scope; legacy defaults are migration-only |
| Sandbox support | Execution contracts and adapters | Contract behavior and selected adapter boundaries | A real isolated runtime and deployment hardening; an interface is not OS isolation |
| Checkpoint and session | Session/checkpoint contracts with message-history continuation | Serialization and scoped recovery fixtures | Durable stores, run-step recovery, effect verification and idempotency; checkpoints are not external transactions or exactly-once guarantees |
| Multilingual | Shared specification and independent implementations | Each language's declared vectors and behavior coverage | Selection against that language's limitations; not assumed Go feature parity |
| Multi-agent | Governed `contract04` delegation across all 31 Core implementations (`pkg/agent/governeddelegation` in Go); legacy ungoverned named `SubagentManager` managers were removed on 2026-12-30 from Go and the 14 implementations that exposed them; remaining 16 implementations keep synchronous helper seams; shared `Subagent*` DTOs remain | Governed launch, wait, cancel and bounded close; DELEG4 policy-inheritance, narrowed-scope, shared-budget and depth checks for claiming bindings | Governed callers receive parent-to-child policy/tool-scope narrowing, shared budgets, bounded depth and lifecycle enforcement; synchronous helper seams are not governed delegation; distributed coordination and durable orchestration remain consumer-owned |

See the [test taxonomy](docs/project/evaluation/test-and-evidence-taxonomy.md) for evidence levels and
the [consumer starters](docs/getting-started/coding-agents.md) for package-level checks.

One Kernel supports three [integration levels](docs/reference/execution-profiles.md):
**Standard Embedding** (existing behavior), **Governed Execution Profile**
(proposed acceptance design with partial evidence), and **Embodied Integration
Profile** (proposed design; AKROVELA's P1/F5 and E1-E8 deterministic/local component
evidence exists, but no accepted P2/P3 pilot run is recorded). They are not separate
packages or runtime switches. Required governance is enforced by trusted product
entry points and actual effect boundaries, not by a profile name.

It is a framework, not a hosted agent service, vector database, model provider,
or turnkey chat UI. Review the [adoption guide](docs/getting-started/adoption.md),
[security model](docs/security/index.md), and
[framework comparison](docs/project/evaluation/comparison.md) before choosing it.

## Runtime Scope and Evidence

The Go implementation lives under `language/go/`. Core implementations
follow versioned normative contracts in [`spec/`](spec/README.md), with exact
release bindings, language-specific APIs, and declared limitations.

| Runtime | Start here |
| --- | --- |
| Go | [Go implementation](docs/languages/go/index.md) |
| Python | [Python Core](https://axisvela.github.io/praxo-core/languages/python/) |
| TypeScript / JavaScript | [TypeScript Core](https://axisvela.github.io/praxo-core/languages/typescript/), [JavaScript sample](https://axisvela.github.io/praxo-core/languages/javascript/) |
| Java / Kotlin / Scala / Groovy / Clojure | [Java Core](https://axisvela.github.io/praxo-core/languages/java/), [Kotlin](https://axisvela.github.io/praxo-core/languages/kotlin/), [Scala](https://axisvela.github.io/praxo-core/languages/scala/), [Groovy](https://axisvela.github.io/praxo-core/languages/groovy/), [Clojure](https://axisvela.github.io/praxo-core/languages/clojure/) |
| .NET | [C# Core](https://axisvela.github.io/praxo-core/languages/csharp/), [Visual Basic sample](docs/languages/visual-basic/index.md), [F# sample](docs/languages/fsharp/index.md) |
| C / OpenCL | [C Core](https://axisvela.github.io/praxo-core/languages/c/), [OpenCL sample](https://axisvela.github.io/praxo-core/languages/opencl/) |
| OCaml | [OCaml Core](https://axisvela.github.io/praxo-core/languages/ocaml/) |
| MATLAB / Octave | [MATLAB/Octave Core](https://axisvela.github.io/praxo-core/languages/matlab/) |
| Haskell | [Haskell Core](https://axisvela.github.io/praxo-core/languages/haskell/) |
| Delphi / Free Pascal | [Delphi / Free Pascal Core](https://axisvela.github.io/praxo-core/languages/delphi/) |
| Other languages | [Complete implementation directory](docs/languages/index.md) |

Source releases, package-registry publication, conformance, and production
verification are different states. Follow each language's installation
instructions and [support policy](docs/languages/support.md); do not infer full Go
feature parity or registry availability from a source tag.

Behavior evidence is separate from contract delivery form and has no capability
tier. The [behavior lab](docs/languages/behavior-lab.md) records scenario-isolated
or native-suite evidence for the wired set; unsupported cells stay explicit.

## Examples



| Goal | Start |
| --- | --- |
| Run a deterministic allow/deny starter | [Language consumer starters](docs/getting-started/coding-agents.md) |
| Connect a live model | [Language examples](docs/getting-started/examples.md) |
| Explore bounded scenario tutorials | [Tutorial catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/) |
| See end-to-end application sources | [Reference applications](#reference-applications) |

Language-specific examples and tutorials live in each implementation directory and
its dedicated repository. Use the [language directory](docs/languages/index.md) for
current paths and status.

## Scenario Tutorials and Reference Applications

Scenario tutorials are bounded teaching slices. Reference applications are
portfolio integrations: source implementations exist, while end-to-end portfolio
acceptance remains per application. The order below records the earlier portfolio
selection, not a current expansion schedule.

### Scenario Tutorials

| Scenario | Language | Tutorial |
| --- | --- | --- |
| SE-01 Full-stack development | Go | [fullstack-workspace](language/go/Tutorial/fullstack-workspace) |
| SE-02 Bug diagnosis and repair | Python | [bug-repair](language/python/Tutorial/bug-repair) |
| SE-03 Legacy refactoring and migration | Java | [legacy-migration](language/java/Tutorial/legacy-migration) |
| SE-04 Test generation | C# | [test-generation](language/csharp/Tutorial/test-generation) |
| SE-05 Code review and security audit | Go | [evidence-vault](language/go/Tutorial/evidence-vault), [soc-alert-triage](language/go/Tutorial/soc-alert-triage) |
| SE-06 AIOps RCA and remediation | Erlang | [aiops-rca](language/erlang/Tutorial/aiops-rca), [otp-recovery](language/erlang/Tutorial/otp-recovery) |
| SE-07 Cloud and FinOps governance | Ruby | [finops-review](language/ruby/Tutorial/finops-review) |
| SE-08 API orchestration | PHP | [api-orchestration](language/php/Tutorial/api-orchestration) |
| OP-01 Service desk | C# | [internal-service-desk](language/csharp/Tutorial/internal-service-desk) |
| OP-03 Knowledge maintenance | Python | [office-qa](language/python/Tutorial/office-qa) |
| OP-04 Cross-system RPA | Java | [rpa-reconciliation](language/java/Tutorial/rpa-reconciliation) |
| OP-05 Recruiting match | Ruby | [recruiting-match](language/ruby/Tutorial/recruiting-match) |
| OP-06 Employee onboarding | Dart | [onboarding-plan](language/dart/Tutorial/onboarding-plan) |
| OP-07 Executive brief | R | [executive-brief](language/r/Tutorial/executive-brief) |

Full lists: [100 candidate agent scenarios](docs/getting-started/agent-scenarios.md)
and the [unified Tutorial Catalog](docs/getting-started/tutorial-catalog.md).

### Reference Applications

| Language | Application | Status |
| --- | --- | --- |
| C | [C device diagnostics review](language/c/application/device-diagnostics-review) | Source/object compile; no executable; review-only |
| C# | [Industrial maintenance](language/csharp/application/industrial-maintenance) | Source and local tests; acceptance pending |
| C++ | [Industrial edge](language/cpp/application) | Source/static library; no runtime acceptance |
| Clojure | [Clojure market risk review](language/clojure/application/market-risk-review) | Source and local tests; review-only |
| COBOL | [Batch exception analysis](language/cobol/application) | Source and local tests; acceptance pending |
| D | [D portfolio risk review](language/d/application/portfolio-risk-review) | Source/object compile; review-only |
| Dart | [Cross-platform field service review](language/dart/application/field-service-review) | Shared Dart domain + Flutter boundary sketch; no mobile runtime acceptance |
| Delphi | [Delphi tax review](language/delphi/application/tax-review) | Source/object compile; review-only |
| Elixir | [OTP operations](language/elixir/application) | Source implementation; acceptance pending |
| Erlang | [OTP operations](language/erlang/application) | Source implementation; acceptance pending |
| Fortran | [Weather simulation verification](language/fortran/application/weather-simulation-review) | Source and local numerical tests; review-only |
| Go | [Cloud and DevOps source](language/go/application) | Source implementation; acceptance pending |
| Haskell | [Haskell policy simulation review](language/haskell/application/policy-simulation-review) | Source and local tests; review-only |
| Java | [Service desk](language/java/application/service-desk), [commerce assistant](language/java/application/commerce-assistant) | Source implementations; acceptance pending |
| JavaScript | [JavaScript support chatbot](language/javascript/application/support-chatbot) | Source and local tests; review-only |
| Julia | [Scientific computing](language/julia/application) | Source implementation; General registration withdrawn; not registered |
| Kotlin | [Android field service review](language/kotlin/application/field-service-review) | Kotlin/JVM domain + Android host sketch; no Android runtime acceptance |
| Lua | [Lua irrigation plan review](language/lua/application/irrigation-plan-review) | Source and local tests; review-only |
| MATLAB | [MATLAB signal trends review](language/matlab/application/signal-trends-review) | Source and local Octave tests; MATLAB runtime unverified |
| Nim | [Nim maintenance triage review](language/nim/application/maintenance-triage-review) | Source check; review-only |
| Objective-C | [Objective-C privacy review](language/objc/application/privacy-review) | Source/object compile; review-only |
| OCaml | [OCaml architecture graph review](language/ocaml/application/architecture-graph-review) | Source and local tests; review-only |
| Octave | [Octave signal trends review](language/octave/application/signal-trends-review) | Source and local tests; review-only |
| Perl | [Perl compliance tracking review](language/perl/application/compliance-tracking-review) | Source and local tests; review-only |
| PHP | [Drupal content copilot](language/php/application/drupal-content-copilot), [Laravel editorial studio](language/php/application/ai-editorial-studio) | Source and local tests; Drupal runtime unverified |
| PowerShell | [PowerShell FinOps review](language/powershell/application/finops-review) | Source and local tests; review-only |
| Python | [Django service desk](language/python/application/django-service-desk) | Source and local tests; acceptance pending |
| R | [Retail demand and pricing](language/r/application) | Source and local tests; acceptance pending |
| Ruby | [Service desk](language/ruby/application/service-desk), [commerce assistant](language/ruby/application/commerce-assistant) | Source implementations; acceptance pending |
| Rust | [Edge gateway](language/rust/application) | Source implementation; acceptance pending |
| Scala | [Scala batch analytics review](language/scala/application/batch-analytics-review) | Source and local tests; no Spark; review-only |
| Swift | [iOS field service review](language/swift/application/field-service-review) | Source domain + SwiftUI host sketch; no iOS runtime acceptance |
| TypeScript | [Next.js storefront](language/typescript/application/storefront) | Source and local tests; acceptance pending |
| V | [V release preflight](language/v/application/release-preflight) | Source check; review-only |
| Zig | [Zig gateway health review](language/zig/application/gateway-health-review) | Source/object compile; no executable; review-only |

Browse the [reference application catalog](docs/getting-started/reference-applications.md)
by host and language. See the [reference application portfolio](docs/project/status/delivery-history.md#reference-application-portfolio)
for acceptance criteria and current limits.

## Repository Map

| Location | Purpose |
| --- | --- |
| [`language/go/pkg/`](language/go/pkg) | Go implementation APIs |
| [`language/go/adapters/`](language/go/adapters) | Go optional model, protocol, telemetry, and runtime integrations |
| [`language/`](language/README.md) | Independent implementation source, builds, tests, examples, and API references |
| [`bindings/`](bindings/README.md) | Shell and PowerShell runtime bridges |
| [`spec/`](spec) | Normative wire contract, vectors, and parity inventories |
| [`docs/`](docs) | Public documentation grouped by user task |

Implementation sources live under `language/` and `bindings/`; see the
[source migration guide](docs/project/status/repository-layout.md).

## Framework and Ecosystem

PRAXO-CORE is an independent MIT-licensed framework.

Connect models, memory, events, retrieval, and policy through your own adapters
or [optional AxisVela integrations](docs/integrations/ecosystem.md). See the
[adapter directory](docs/integrations/index.md) for module scope and limitations.

## Releases and Contributing



Each language implementation has independent source tags, registry versions, and
release evidence. Do not infer full feature parity or registry availability from
another implementation's tag. Use the [Language Release Index](docs/languages/registry-status.md)
and [support policy](docs/languages/support.md) for the implementation you chose.
The Go implementation's module and quickstart are maintained with its
[Go module repository](https://github.com/axisvela/praxo-core-go). Install with
`go get github.com/axisvela/praxo-core-go/v2` (omit a version to follow the
current release); see the [2.24.0 release notes](docs/releases/2.24.0.md) and
[2.26.0 source release notes](docs/releases/2.26.0.md) and [2.27.0 prepared source notes](docs/releases/2.27.0.md).

- [Language Release Index](docs/languages/registry-status.md)
- [Compatibility policy](docs/project/status/compatibility-policy.md)
- [Public roadmap](ROADMAP.md)
- [Contributing](CONTRIBUTING.md)
- [Security reporting](SECURITY.md)

## Registry and Coding-Agent Entry

- [Language implementations](language)
- [Examples](docs/getting-started/examples.md)
- [Scenario tutorials](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/)
- [Reference applications](#reference-applications)
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: [Language Release Index](docs/languages/registry-status.md)
- Community: [Language repository (examples and targeted content)](https://github.com/axisvela/praxo-core-go) · [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

## Community

- X: <https://x.com/axisvela>
- Weibo: <https://weibo.com/u/1936025761>
- LinkedIn: <https://www.linkedin.com/company/axisvela/>
- Facebook: <https://www.facebook.com/profile.php?id=61596905732406>
- YouTube: <https://www.youtube.com/@axisvela>
- Discord: <https://discord.com/channels/1575163993767809064/1575164343148875977>
- GitHub Discussions: <https://github.com/axisvela/praxo-core/discussions>
- GitHub Issues: <https://github.com/axisvela/praxo-core/issues>
- Documentation: <https://axisvela.github.io/praxo-core/>
- Architect: <https://axisvela.architect.pub>

## License

MIT. See [LICENSE](LICENSE) and [provenance](docs/project/status/provenance.md).
