# PRAXO-CORE GNU Octave

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for GNU Octave, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

This is a language-specific discovery entry, not a guarantee of indexing or adoption.

## Package

- package: `praxo-core`
- registry: [Octave Packages](https://gnu-octave.github.io/packages/praxo-core/)
- version: `0.24.0`
- install: `pkg install -forge praxo-core`
- install_source: `Source checkout: language/octave and language/matlab-octave-core (see README)`
- source_tag: `octave/v0.24.0`
- tier: Core
- contract: `SPEC_VERSION` `0.5.0`
- documentation: https://axisvela.github.io/praxo-core/languages/octave/

## Start

- README: `README.md`
- Registry introduction: `REGISTRY.md`
- Markdown entry: `llms.md`
- Compact entry: `llms.txt`
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/octave/examples): runnable language-specific examples; see each README for prerequisites and verification.

### Scenario tutorials

- [signal-trends](https://github.com/axisvela/praxo-core/tree/main/language/octave/Tutorial/signal-trends): See the README for scope and verification.
- [vibration-review](https://github.com/axisvela/praxo-core/tree/main/language/octave/Tutorial/vibration-review): A bounded vibration-analysis tutorial. It computes FFT/RMS for normal and anomalous signals, derives a high-frequency energy ratio, and lets Core choose normal or inspection review. No device is accessed and no failure is predicted.
- [water-quality](https://github.com/axisvela/praxo-core/tree/main/language/octave/Tutorial/water-quality): A bounded pond water-quality tutorial. It computes fixed dissolved-oxygen and temperature indicators, compares oxygen with a threshold, and lets Core choose a normal or aeration-review branch. No sensor or aerator is accessed.

### Reference applications

- [application](https://github.com/axisvela/praxo-core/tree/main/language/octave/application): PRAXO-CORE (praxo-core, praxocore) can embed a governed agent loop in an existing Octave application without owning the host's identity, data, or business effects.
- [signal-trends-review](https://github.com/axisvela/praxo-core/tree/main/language/octave/application/signal-trends-review): A GNU Octave reference application that runs the shared MATLAB/Octave signal review fixture and returns metrics with no mutating actions. It does not establish native MATLAB behavior or device integration.

Application source is not end-to-end portfolio acceptance; read each README for scope and evidence.

- [Tutorial plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/)): delivery standards and the [reference application portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio).
- [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/)): candidate business goals and their existing related slices.
- [Unified Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/)): cross-language tutorials, examples, and reference-application paths.
- Coding-agent contract: ../../docs/getting-started/coding-agents.md

## Capabilities and Status

- OpenAI-compatible model: native (Shared `praxo.openai_compatible`; default Java `HttpURLConnection` requires a JVM, sends raw JSON, rejects redirects, applies the 16 MiB normal / 64 MiB SSE budget during byte reads with a 1 MiB single-line cap and 64 KiB bounded error diagnostics, and calls SSE handlers as lines arrive. Whole-request/write deadlines are not established)
- Anthropic model: native (Shared `praxo.anthropic_compatible`; `onDelta` reassembles Anthropic SSE)
- Gemini model: native (Shared `praxo.gemini_compatible`; `onDelta` reassembles Gemini SSE)
- MCP client: native (transport seam) (Shared `praxo.mcp_client` implementation)
- Harmovela sink: native (Shared `praxo.harmovela_sink`)
- OpenTelemetry sink: native (transport seam) (Shared `praxo.otel_sink` and `praxo.otel_metrics_record_failure`; caller supplies OTLP/HTTP transport)
- Subagent delegation: native (governed) (Shared `praxo.delegation04_manager` / `praxo.delegation04_root` over Octave (serial admission))
- Retriever: native (Shared `praxo.document` and `praxo.retrieve_documents`)

## Boundaries

- In-process framework; not a model provider, hosted service, workflow engine,
  identity provider, or safety controller.
- No exactly-once, sandbox-isolation, production-security, real-time, or
  physical-safety claim.
- Registry pages are release snapshots. Verify the installed package version and
  read the canonical documentation for behavior and limits.
- Reference application sources are not end-to-end portfolio acceptance.

## Community

- Language repository (examples and targeted content): <https://github.com/axisvela/praxo-core-octave>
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
