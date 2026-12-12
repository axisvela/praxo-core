# PRAXO-CORE V Registry Introduction

## Positioning

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for V, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

**Status:** published 0.11.0 on VPM; source tag v/v0.12.0; 0.12.0 index pending. Source version `0.12.0`, source
tag `v/v0.12.0`. Published registry version: `0.11.0`. Registry
pages are release snapshots; verify the published version before relying on a feature.

## Package

| Field | Value |
| --- | --- |
| Package | `axisvela.praxocore` |
| Registry | [VPM](https://vpm.vlang.io/packages/axisvela.praxocore) |
| Source version | `0.12.0` |
| Published registry version | `0.11.0` |
| Install (published) | `v install axisvela.praxocore` |
| Install (source/release prepared) | `Source checkout: language/v (see README build instructions)` |
| Source tag | `v/v0.12.0` |
| Tier | Core |
| Contract | `SPEC_VERSION` `0.3.0` |
| Documentation | https://axisvela.github.io/praxo-core/languages/v/ |

## Get Started

Follow the [language README](https://axisvela.github.io/praxo-core/languages/v/) for runtime prerequisites,
installation, a first run, and local verification. The package table distinguishes
published installation from source builds; a pending registry is not available.

## Examples, Tutorials, and Applications

- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/v/examples): runnable language-specific examples; see each README for prerequisites and verification.

### Scenario tutorials

- [production-scheduling](https://github.com/axisvela/praxo-core/tree/main/language/v/Tutorial/production-scheduling): A bounded first slice of [IN-02](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not an APS/MES integration. It reads a fixed job queue, computes a deterministic priority order, and drafts review-only MES/AGV instructions. This uses the source V Core; no network, credentials or packages beyond V are required.
- [release-preflight](https://github.com/axisvela/praxo-core/tree/main/language/v/Tutorial/release-preflight): A local release-planning tutorial in native V. It reads `app.json` from a bounded temporary directory, validates required fields, semantic-version shape and the entry allowlist, then lets the Agent choose a review branch from the actual check result. It never deploys, installs tools or executes model-provided commands.

### Reference applications

- [application](https://github.com/axisvela/praxo-core/tree/main/language/v/application): PRAXO-CORE (praxo-core, praxocore) can embed a governed agent loop in an existing V host without owning its identity, data, or business effects.
- [release-preflight](https://github.com/axisvela/praxo-core/tree/main/language/v/application/release-preflight): A native V reference application that validates fixed release metadata and drafts a review-only release decision. It can be exposed through V's vweb framework while deployment stays host-owned.

Application source is not end-to-end portfolio acceptance; read each README for scope and evidence.

- [Tutorial plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/)): delivery standards and the [reference application portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio).
- [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/)): candidate business goals and their existing related slices.
- [Unified Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/)): cross-language tutorials, examples, and reference-application paths.
- [llms.txt](llms.txt): compact machine-readable entry for this language.
- [llms.md](llms.md): Markdown version of the same entry.
- [Coding-agent contract](../../docs/getting-started/coding-agents.md): explicit
  scope, final-argument authorization, denial tests, and verification commands.

## Capabilities and Status

| Adapter | Status | Detail |
| --- | --- | --- |
| OpenAI-compatible model | native | `praxo.openaicompat`; verified with V 0.5.2 and `x.json2`; SSE streaming reassembly |
| Anthropic model | native (transport seam) | `anthropic_compatible`; caller supplies `ProviderTransport`; `generate_stream` reassembles Anthropic SSE |
| Gemini model | native (transport seam) | `gemini_compatible`; caller supplies `ProviderTransport`; `generate_stream` reassembles Gemini SSE |
| MCP client | native (transport seam) | `praxo.mcp`; caller supplies `McpTransport` |
| Harmovela sink | native | `harmovela_sink`; verified with V 0.5.2 and `x.json2` |
| OpenTelemetry sink | native (transport seam) | `new_otel_sink`; caller supplies `OtelTransport` |
| Subagent delegation | native (synchronous seam) | `SubagentManager.run`; no asynchronous manager |
| Retriever | native | `Document`, `Retriever`, `FuncRetriever`, `retrieve_documents` |

## Boundaries

- PRAXO-CORE is an embeddable, MIT-licensed execution kernel, not a hosted
  model, workflow engine, identity provider, or safety controller.
- Do not infer exactly-once execution, complete sandbox isolation, production
  security certification, live-provider behavior, or physical safety from this
  package.
- Check the registry page and source tag for the exact version; source READMEs
  and canonical documentation may be newer than a published registry page.
- Reference application sources are not end-to-end portfolio acceptance. See each
  README and the [verification evidence](https://axisvela.github.io/praxo-core/project/evaluation/verification-evidence/).

## Community

- Language repository (examples and targeted content): <https://github.com/axisvela/praxo-core-v>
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
