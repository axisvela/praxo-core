# PRAXO-CORE Delphi / Free Pascal

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for Delphi / Free Pascal, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

This is a language-specific discovery entry, not a guarantee of indexing or adoption.

## Package

- package: `PRAXO-CORE`
- registry: [GitHub release / OPM](https://github.com/axisvela/praxo-core/releases)
- version: `0.24.0`
- install: `Download Delphi assets from https://github.com/axisvela/praxo-core/releases`
- install_source: `Source checkout: language/delphi (see README)`
- source_tag: `delphi/v0.24.0`
- tier: Core
- contract: `SPEC_VERSION` `0.5.0`
- documentation: https://axisvela.github.io/praxo-core/languages/delphi/

## Start

- README: `README.md`
- Registry introduction: `REGISTRY.md`
- Markdown entry: `llms.md`
- Compact entry: `llms.txt`
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/delphi/examples): runnable language-specific examples; see each README for prerequisites and verification.

### Scenario tutorials

- [hvac-settings](https://github.com/axisvela/praxo-core/tree/main/language/delphi/Tutorial/hvac-settings): A bounded first slice of BE-02, not a building-management system. It reads a fixed building environment and drafts a review-only settings plan using the source Delphi/Free Pascal Core. No BMS command, energy-savings claim or occupancy surveillance.
- [legacy-migration](https://github.com/axisvela/praxo-core/tree/main/language/delphi/Tutorial/legacy-migration): A bounded first slice of [SE-03](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not an automatic production migration. It inventories fixed legacy modules and dependencies and drafts a review-only migration plan. This uses the source Delphi/Free Pascal Core; no network, credentials or additional units are required.
- [rpa-reconciliation](https://github.com/axisvela/praxo-core/tree/main/language/delphi/Tutorial/rpa-reconciliation): A bounded first slice of [OP-04](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not a production RPA platform. It reconciles a fixed purchase order and invoice, flags a delta above the threshold, and drafts a review-only exception. No ERP connector, posting or live model is used.
- [tax-review](https://github.com/axisvela/praxo-core/tree/main/language/delphi/Tutorial/tax-review): A bounded tax-planning tutorial. It reads a fixed ledger, computes taxable income and tax due, then drafts a review-only filing. No filing is submitted and no tax advice is given.

### Reference applications

- [application](https://github.com/axisvela/praxo-core/tree/main/language/delphi/application): PRAXO-CORE (praxo-core, praxocore) can embed a governed agent loop in an existing Delphi host without owning its identity, data, or business effects.
- [tax-review](https://github.com/axisvela/praxo-core/tree/main/language/delphi/application/tax-review): A native Delphi/Free Pascal reference application that reads a fixed ledger, computes taxable income and tax due, and drafts a review-only filing. The host can expose it through fpWeb or DelphiMVCFramework while retaining filing and audit ownership.

Application source is not end-to-end portfolio acceptance; read each README for scope and evidence.

- [Tutorial plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/)): delivery standards and the [reference application portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio).
- [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/)): candidate business goals and their existing related slices.
- [Unified Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/)): cross-language tutorials, examples, and reference-application paths.
- Coding-agent contract: ../../docs/getting-started/coding-agents.md

## Capabilities and Status

- OpenAI-compatible model: native (`TPraxoOpenAIAdapter` with FPC `fphttpclient` default transport; rejects redirects, bounds response reads and 30-second connect/I/O timeouts, supports `TimeoutMs`, and reassembles SSE; default loopback fixtures cover success, redirect, and timeout)
- Anthropic model: native (`TPraxoAnthropicAdapter`; FPC `fphttpclient` default transport with redirect refusal, bounded reads, 30-second connect/I/O timeouts, and `TimeoutMs`; `GenerateStream` reassembles Anthropic SSE)
- Gemini model: native (`TPraxoGeminiAdapter`; FPC `fphttpclient` default transport with redirect refusal, bounded reads, 30-second connect/I/O timeouts, and `TimeoutMs`; `GenerateStream` reassembles Gemini SSE)
- MCP client: native (`TPraxoMcpClient`; stdio and `TPraxoHttpMcpTransport` for Streamable HTTP 2025-03-26 with redirect refusal, bounded reads, timeout classification (`MCP_TIMEOUT`), and loopback success/redirect/timeout fixtures)
- Harmovela sink: native (`TPraxoHarmovelaSink`; `fphttpclient` default transport rejects redirects, bounds reads and 30-second connect/I/O timeouts, supports `TimeoutMs`, and has loopback fixtures)
- OpenTelemetry sink: native (`TPraxoOtelSink` and `TPraxoOtelMetrics`; `fphttpclient` default transport rejects redirects, bounds reads and 30-second connect/I/O timeouts, supports `TimeoutMs`, and allows caller-supplied `TPraxoOtelTransport`)
- Subagent delegation: native (governed) (`TPraxoContract04Delegation` inherited policy, frozen scope, depth and shared budgets; legacy `TPraxoSubagentManager` removed)
- Retriever: native (`TPraxoDocument`, `TPraxoRetriever`, `PraxoRetrieveDocuments`)

## Boundaries

- In-process framework; not a model provider, hosted service, workflow engine,
  identity provider, or safety controller.
- No exactly-once, sandbox-isolation, production-security, real-time, or
  physical-safety claim.
- Registry pages are release snapshots. Verify the installed package version and
  read the canonical documentation for behavior and limits.
- Reference application sources are not end-to-end portfolio acceptance.

## Community

- Language repository (examples and targeted content): <https://github.com/axisvela/praxo-core-delphi>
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
