# PRAXO-CORE Ruby

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for Ruby, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

This is a language-specific discovery entry, not a guarantee of indexing or adoption.

## Package

- package: `praxo-core`
- registry: [RubyGems](https://rubygems.org/gems/praxo-core)
- version: `0.26.0`
- install: `gem install praxo-core`
- install_source: `From language/ruby: gem build praxo-core.gemspec, then gem install ./praxo-core-0.26.0.gem`
- source_tag: `ruby/v0.26.0`
- tier: Core
- contract: `SPEC_VERSION` `0.4.0`
- documentation: https://axisvela.github.io/praxo-core/languages/ruby/

## Start

- README: `README.md`
- Registry introduction: `REGISTRY.md`
- Markdown entry: `llms.md`
- Compact entry: `llms.txt`
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/ruby/examples): runnable language-specific examples; see each README for prerequisites and verification.

### Scenario tutorials

- [community-governance](https://github.com/axisvela/praxo-core/tree/main/language/ruby/Tutorial/community-governance): A bounded first slice of [OG-04](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not a maintainer bot. It classifies fixed synthetic issues and drafts a review-only reviewer request. No automatic issue closure, maintainer impersonation or live GitHub access.
- [due-diligence](https://github.com/axisvela/praxo-core/tree/main/language/ruby/Tutorial/due-diligence): A bounded first slice of [LJ-03](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not an acquisition opinion. It reconciles fixed ownership, contract and dispute fixtures and drafts a review-only risk checklist. No verified deal conclusion, data room or live model.
- [finops-review](https://github.com/axisvela/praxo-core/tree/main/language/ruby/Tutorial/finops-review): A bounded first slice of [SE-07](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not autonomous multi-cloud governance. This uses the native Ruby Core in source mode. No cloud credentials, remote services, new Core APIs or additional gems are required. Ruby must already be installed.
- [lead-nurture](https://github.com/axisvela/praxo-core/tree/main/language/ruby/Tutorial/lead-nurture): A bounded first slice of [CS-02](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not an outreach-automation product. It ranks fixed synthetic business profiles and drafts review-only opt-in outreach. No crawling, scraping or unsolicited sends.
- [recruiting-match](https://github.com/axisvela/praxo-core/tree/main/language/ruby/Tutorial/recruiting-match): A bounded first slice of [OP-05](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not an automated hiring system. It matches fixed synthetic candidates against one role and drafts a review-only shortlist. No outreach, identity checks or live model are used.
- [retail-replenishment](https://github.com/axisvela/praxo-core/tree/main/language/ruby/Tutorial/retail-replenishment): Fixed stock, daily sales and lead-time data produce a reorder quantity (22) and a review-only purchase order. No live pricing, supplier order or inventory write.
- [supply-chain-review](https://github.com/axisvela/praxo-core/tree/main/language/ruby/Tutorial/supply-chain-review): A bounded first slice of [CY-07](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not a malware-detection system. It compares one fixed pinned manifest with a registry copy and proposes a reviewed version pin. No dependency update, registry write or proven tamper verdict.
- [supply-disruption](https://github.com/axisvela/praxo-core/tree/main/language/ruby/Tutorial/supply-disruption): A fixed supplier network with a port closure yields an alternative supplier (`supplier-2`) and a review-only sourcing plan. No purchase order, supplier contact or live logistics feed is used.

### Reference applications

- [application](https://github.com/axisvela/praxo-core/tree/main/language/ruby/application): PRAXO-CORE (praxo-core, praxocore) embeds into Rails while the host owns identity, business state and effects. Choose a scenario:
- [commerce-assistant](https://github.com/axisvela/praxo-core/tree/main/language/ruby/application/commerce-assistant): A Rails-hosted commerce back-office copilot where the agent drives the primary workflow: a customer intent enters through `/assistant`, the agent searches the application-owned catalog, quotes an in-stock cart, and saves a review-only order draft. Payment and refund tools are always denied.
- [service-desk](https://github.com/axisvela/praxo-core/tree/main/language/ruby/application/service-desk): An integrated AI-native Rails reference application. An authenticated analyst selects a tenant-bound ticket; the agent reads only that ticket and proposes a review-only resolution. A reviewer approves or rejects it. Drafts and audit rows persist in SQLite through Active Record, and the agent never executes remediation.

Application source is not end-to-end portfolio acceptance; read each README for scope and evidence.

- [Tutorial plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/)): delivery standards and the [reference application portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio).
- [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/)): candidate business goals and their existing related slices.
- [Unified Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/)): cross-language tutorials, examples, and reference-application paths.
- Coding-agent contract: ../../docs/getting-started/coding-agents.md

## Capabilities and Status

- OpenAI-compatible model: native (`Praxo::Adapters::OpenAICompatible`; `generate_stream` reassembles SSE content, tool calls, usage, and finish reason)
- Anthropic model: native (`Praxo::Adapters::Anthropic`; injectable transport; `generate_stream` reassembles Anthropic SSE)
- Gemini model: native (`Praxo::Adapters::Gemini`; injectable transport; `generate_stream` reassembles Gemini SSE)
- MCP client: native (`Praxo::Adapters::MCPClient`; stdio, plus `HttpMCPTransport` for Streamable HTTP 2025-03-26; loopback coverage includes session/protocol headers, SSE, DELETE, redirect refusal, empty non-2xx rejection and timeout mapping)
- Harmovela sink: native (`Praxo::Adapters::HarmovelaSink`)
- OpenTelemetry sink: native (transport seam) (`OtelSink` and `OtelMetrics`; caller supplies OTLP/HTTP transport)
- Subagent delegation: native (governed) (`Praxo::Contract04::DelegationManager`; shared delegation DTOs; legacy `Delegation::SubagentManager` removed)
- Retriever: native (`Document`, `FuncRetriever`)

## Boundaries

- In-process framework; not a model provider, hosted service, workflow engine,
  identity provider, or safety controller.
- No exactly-once, sandbox-isolation, production-security, real-time, or
  physical-safety claim.
- Registry pages are release snapshots. Verify the installed package version and
  read the canonical documentation for behavior and limits.
- Reference application sources are not end-to-end portfolio acceptance.

## Community

- Language repository (examples and targeted content): <https://github.com/axisvela/praxo-core-ruby>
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
