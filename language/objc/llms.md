# PRAXO-CORE Objective-C

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for Objective-C, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

This is a language-specific discovery entry, not a guarantee of indexing or adoption.

## Package

- package: `praxo-core-objc`
- registry: Source
- version: `0.23.0`
- install: not published
- install_source: `See README/SETUP.md`
- source_tag: `objc/v0.23.0`
- tier: Core
- contract: `SPEC_VERSION` `0.5.0`
- documentation: https://axisvela.github.io/praxo-core/languages/objc/

## Start

- README: `README.md`
- Registry introduction: `REGISTRY.md`
- Markdown entry: `llms.md`
- Compact entry: `llms.txt`
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/objc/examples): runnable language-specific examples; see each README for prerequisites and verification.

### Scenario tutorials

- [chronic-care](https://github.com/axisvela/praxo-core/tree/main/language/objc/Tutorial/chronic-care): Summarizes a fixed wearable trend and drafts a review-only care alert. No dosage or individualized treatment change.
- [digital-twin-memory](https://github.com/axisvela/praxo-core/tree/main/language/objc/Tutorial/digital-twin-memory): Recalls fixed consent-scoped memories with provenance, then deletes one scope. No real inbox, passwords or unrestricted recall.
- [dlp-redaction](https://github.com/axisvela/praxo-core/tree/main/language/objc/Tutorial/dlp-redaction): Inspects a fixed export for sensitive fields and drafts a review-only redaction. No encryption, DLP completeness or sharing claim.
- [privacy-agent](https://github.com/axisvela/praxo-core/tree/main/language/objc/Tutorial/privacy-agent): A bounded first slice of [PE-03](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not a password manager or data-deletion service. It classifies a fixed message fixture for sensitive exposure and drafts a review-only deletion request. This uses the source Objective-C Core; no network, credentials or additional frameworks beyond Foundation are required.

### Reference applications

- [application](https://github.com/axisvela/praxo-core/tree/main/language/objc/application): PRAXO-CORE (praxo-core, praxocore) can embed a governed agent loop in an existing Objective-C host without owning its identity, data, or business effects.
- [privacy-review](https://github.com/axisvela/praxo-core/tree/main/language/objc/application/privacy-review): A native Objective-C reference application that classifies a fixed message fixture for sensitive exposure and drafts a review-only deletion request. It is designed for Foundation-based macOS/iOS hosts.

Application source is not end-to-end portfolio acceptance; read each README for scope and evidence.

- [Tutorial plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/)): delivery standards and the [reference application portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio).
- [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/)): candidate business goals and their existing related slices.
- [Unified Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/)): cross-language tutorials, examples, and reference-application paths.
- Coding-agent contract: ../../docs/getting-started/coding-agents.md

## Capabilities and Status

- OpenAI-compatible model: native (`PXROpenAIGenerate` with injectable transport; default NSURLConnection transport rejects redirects, bounds reads incrementally (16 MiB regular, 64 MiB streams), and delivers SSE deltas incrementally as lines arrive)
- Anthropic model: native (`PXRAnthropicGenerate` with injectable transport; `PXRAnthropicGenerateStream` reassembles Anthropic SSE)
- Gemini model: native (`PXRGeminiGenerate` with injectable transport; `PXRGeminiGenerateStream` reassembles Gemini SSE)
- MCP client: native (`PXRMcpClient`; stdio and `PXRHttpMcpTransport` for Streamable HTTP 2025-03-26)
- Harmovela sink: native (`PraxoHarmovela`)
- OpenTelemetry sink: native (transport seam) (`PXROtelSink`, `PXROtelMetricsPayload`, `PXROtelMetricsSend`; caller supplies `PXROtelTransport`)
- Subagent delegation: native (governed) (`PXRContract04DelegationManager` (`spec04.m` evidence))
- Retriever: native (`PXDocument`, `PXRetriever`, `PXRetrieveDocuments`)

## Boundaries

- In-process framework; not a model provider, hosted service, workflow engine,
  identity provider, or safety controller.
- No exactly-once, sandbox-isolation, production-security, real-time, or
  physical-safety claim.
- Registry pages are release snapshots. Verify the installed package version and
  read the canonical documentation for behavior and limits.
- Reference application sources are not end-to-end portfolio acceptance.

## Community

- Language repository (examples and targeted content): <https://github.com/axisvela/praxo-core-objc>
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
