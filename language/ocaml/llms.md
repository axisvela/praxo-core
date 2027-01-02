# PRAXO-CORE OCaml

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for OCaml, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

This is a language-specific discovery entry, not a guarantee of indexing or adoption.

## Package

- package: `praxo-core`
- registry: [opam (pending)](https://github.com/axisvela/praxo-core-ocaml)
- version: `0.25.0`
- install: not published
- install_source: `Source checkout: language/ocaml (see README build instructions)`
- source_tag: `ocaml/v0.25.0`
- tier: Core
- contract: `SPEC_VERSION` `0.5.0`
- documentation: https://axisvela.github.io/praxo-core/languages/ocaml/

## Start

- README: `README.md`
- Registry introduction: `REGISTRY.md`
- Markdown entry: `llms.md`
- Compact entry: `llms.txt`
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/ocaml/examples): runnable language-specific examples; see each README for prerequisites and verification.

### Scenario tutorials

- [architecture-graph](https://github.com/axisvela/praxo-core/tree/main/language/ocaml/Tutorial/architecture-graph): A bounded first slice of OG-01, not an enterprise-architecture control plane. It compares a fixed application/API graph with stated standards and drafts review-only change findings. No production scanning, automatic blocking or live model.
- [bom-review](https://github.com/axisvela/praxo-core/tree/main/language/ocaml/Tutorial/bom-review): A bounded first slice of [IN-05](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not CAD/BIM parsing or engineering certification. It reads a fixed parsed drawing, reports one clearance conflict, and drafts a review-only BOM. No CAD access or live model.
- [code-review](https://github.com/axisvela/praxo-core/tree/main/language/ocaml/Tutorial/code-review): A bounded first slice of [SE-05](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not a full security or license audit. It reads a fixed diff and dependency manifest, flags a high-severity unsafe-shell rule and a missing test, and drafts a review-only comment set. This uses the source OCaml Core through the `ocaml` toplevel; no network, credentials or packages beyond OCaml are required.
- [contract-review](https://github.com/axisvela/praxo-core/tree/main/language/ocaml/Tutorial/contract-review): A bounded first slice of [FC-05](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not legal advice or an e-signature system. It compares fixed contract clauses to a redline set and drafts review-only redlines. No document store or live model.
- [static-diagnostics](https://github.com/axisvela/praxo-core/tree/main/language/ocaml/Tutorial/static-diagnostics): A bounded static-analysis review tutorial. It parses structured diagnostic lines, counts high/low rules and returns source locations. Core chooses a review level from the actual counts and drafts findings without editing source.

### Reference applications

- [application](https://github.com/axisvela/praxo-core/tree/main/language/ocaml/application): PRAXO-CORE (praxo-core, praxocore) can embed a governed agent loop in an existing OCaml application without owning the host's identity, data, or business effects.
- [architecture-graph-review](https://github.com/axisvela/praxo-core/tree/main/language/ocaml/application/architecture-graph-review): A native OCaml reference application that compares a fixed application/API graph with stated standards and drafts review-only change findings. It does not scan a production CMDB or block changes.

Application source is not end-to-end portfolio acceptance; read each README for scope and evidence.

- [Tutorial plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/)): delivery standards and the [reference application portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio).
- [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/)): candidate business goals and their existing related slices.
- [Unified Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/)): cross-language tutorials, examples, and reference-application paths.
- Coding-agent contract: ../../docs/getting-started/coding-agents.md

## Capabilities and Status

- OpenAI-compatible model: native (transport seam) (Caller supplies `transport`; no bundled HTTP client; SSE streaming reassembly)
- Anthropic model: native (transport seam) (`anthropic_model`; caller supplies transport; `anthropic_generate_stream` reassembles Anthropic SSE)
- Gemini model: native (transport seam) (`gemini_model`; caller supplies transport; `gemini_generate_stream` reassembles Gemini SSE)
- MCP client: native (transport seam) (`mcp_client`; caller supplies transport)
- Harmovela sink: native (transport seam) (`harmovela_sink`; caller supplies transport)
- OpenTelemetry sink: native (transport seam) (`otel_sink_new`/`otel_emit` and `otel_metrics_new`/`otel_metrics_record_failure`; caller supplies OTLP/HTTP transport)
- Subagent delegation: native (governed) (`Praxo_contract04_delegation` / `Praxo_contract04_delegation_agent` (native thread admission))
- Retriever: native (`document` and `retrieve_documents`)

## Boundaries

- In-process framework; not a model provider, hosted service, workflow engine,
  identity provider, or safety controller.
- No exactly-once, sandbox-isolation, production-security, real-time, or
  physical-safety claim.
- Registry pages are release snapshots. Verify the installed package version and
  read the canonical documentation for behavior and limits.
- Reference application sources are not end-to-end portfolio acceptance.

## Community

- Language repository (examples and targeted content): <https://github.com/axisvela/praxo-core-ocaml>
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
