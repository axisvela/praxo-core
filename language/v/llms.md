# PRAXO-CORE V

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for V, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

This is a language-specific discovery entry, not a guarantee of indexing or adoption.

## Package

- package: `axisvela.praxocore`
- registry: [VPM](https://vpm.vlang.io/packages/axisvela.praxocore)
- version: `0.23.0`
- install: `v install axisvela.praxocore`
- install_source: `Source checkout: language/v (see README build instructions)`
- source_tag: `v/v0.23.0`
- tier: Core
- contract: `SPEC_VERSION` `0.5.0`
- documentation: https://axisvela.github.io/praxo-core/languages/v/

## Start

- README: `README.md`
- Registry introduction: `REGISTRY.md`
- Markdown entry: `llms.md`
- Compact entry: `llms.txt`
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
- Coding-agent contract: ../../docs/getting-started/coding-agents.md

## Capabilities and Status

- OpenAI-compatible model: native (`praxo.openaicompat`; verified with V 0.5.2 and `x.json2`; SSE streaming reassembly)
- Anthropic model: native (transport seam) (`anthropic_compatible`; caller supplies `ProviderTransport`; `generate_stream` reassembles Anthropic SSE)
- Gemini model: native (transport seam) (`gemini_compatible`; caller supplies `ProviderTransport`; `generate_stream` reassembles Gemini SSE)
- MCP client: native (transport seam) (`praxo.mcp`; caller supplies `McpTransport`)
- Harmovela sink: native (`harmovela_sink`; verified with V 0.5.2 and `x.json2`)
- OpenTelemetry sink: native (transport seam) (`new_otel_sink` and `new_otel_metrics`; caller supplies `OtelTransport`)
- Subagent delegation: native (governed) (`contract04_new_delegation_config`, `Contract04Delegation` launch/wait/cancel; legacy `SubagentManager` removed)
- Retriever: native (`Document`, `Retriever`, `FuncRetriever`, `retrieve_documents`)

## Boundaries

- In-process framework; not a model provider, hosted service, workflow engine,
  identity provider, or safety controller.
- No exactly-once, sandbox-isolation, production-security, real-time, or
  physical-safety claim.
- Registry pages are release snapshots. Verify the installed package version and
  read the canonical documentation for behavior and limits.
- Reference application sources are not end-to-end portfolio acceptance.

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
