# PRAXO-CORE Zig

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for Zig, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

This is a language-specific discovery entry, not a guarantee of indexing or adoption.

## Package

- package: `praxo-core-zig`
- registry: Source
- version: `0.22.0`
- install: not published
- install_source: `Source build (see README)`
- source_tag: `zig/v0.22.0` (planned source tag)
- tier: Core
- contract: `SPEC_VERSION` `0.4.0`
- documentation: https://axisvela.github.io/praxo-core/languages/zig/

## Start

- README: `README.md`
- Registry introduction: `REGISTRY.md`
- Markdown entry: `llms.md`
- Compact entry: `llms.txt`
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/zig/examples): runnable language-specific examples; see each README for prerequisites and verification.

### Scenario tutorials

- [drone-fleet-plan](https://github.com/axisvela/praxo-core/tree/main/language/zig/Tutorial/drone-fleet-plan): A bounded first slice of TL-01, not an airspace or flight-control system. It reads fixed drone waypoint state, drafts a review-only waypoint plan and flags a conflict zone for application-owned review. No flight, avoidance or geofence command.
- [gateway-health](https://github.com/axisvela/praxo-core/tree/main/language/zig/Tutorial/gateway-health): A scoped edge tutorial over the native MIT Zig Core. It reads one fixed `gateway-100` health snapshot through an application-owned `GatewayAdapter` function table and drafts an operator review action. The adapter is an in-process fixture. This tutorial does not implement MQTT, OPC UA, a socket, a real device SDK, a live model or a device write.

### Reference applications

- [application](https://github.com/axisvela/praxo-core/tree/main/language/zig/application): PRAXO-CORE (praxo-core, praxocore) can embed a governed agent loop in an existing Zig application without owning the host's identity, data, or business effects.
- [gateway-health-review](https://github.com/axisvela/praxo-core/tree/main/language/zig/application/gateway-health-review): A native Zig reference application that reads one fixed gateway health snapshot through an application-owned adapter and drafts a review-only operator action. It does not implement MQTT, OPC UA, sockets, or a device write.

Application source is not end-to-end portfolio acceptance; read each README for scope and evidence.

- [Tutorial plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/)): delivery standards and the [reference application portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio).
- [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/)): candidate business goals and their existing related slices.
- [Unified Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/)): cross-language tutorials, examples, and reference-application paths.
- Coding-agent contract: ../../docs/getting-started/coding-agents.md

## Capabilities and Status

- OpenAI-compatible model: native (`openaicompat.Adapter` with bounded `std.http` default transport (30-second whole-request timeout, redirect refusal, 16 MiB normal / 64 MiB stream budgets, `timeout_ms` option); SSE streaming reassembly; default loopback fixtures cover success, redirect, and timeout)
- Anthropic model: native (`anthropic.Adapter`; bounded `std.http` default transport with `timeout_ms`, injectable transport, and `generateStream` SSE reassembly)
- Gemini model: native (`gemini.Adapter`; bounded `std.http` default transport with `timeout_ms`, injectable transport, and `generateStream` Gemini SSE reassembly)
- MCP client: native (`mcp.Client`; stdio and curl-backed `HttpTransport` for Streamable HTTP 2025-03-26)
- Harmovela sink: native (`harmovela`; bounded `std.http` default transport with 30-second whole-request timeout, redirect refusal, response budget, `timeout_ms` option, and loopback fixtures)
- OpenTelemetry sink: native (`otel.Sink` and `otel.Metrics`; bounded `std.http` default OTLP/HTTP transport with 30-second whole-request timeout, redirect refusal, response budget, `timeout_ms` option, loopback fixtures, and caller-supplied transport)
- Governance and HITL integrity (SPEC 0.4.0): native (`contract04` public modules; all 11 common governance vectors on the real Agent path; Go-only `on-tool-call` seam skipped with reason)
- Portable configuration and host-bound MCP lifecycle (SPEC 0.4.0): native (`contract04.portable`; 40 config-manifest cases, 8 configuration scenarios, strict JSON/numeric validation, required/optional MCP resolution and skip records, extension preflight, bounded cleanup and pinned revision)
- Governed delegation (SPEC 0.4.0): native (`contract04.delegation`; shared budgets, immutable depth, frozen scope, inherited policy, 17 traces, real Agent concurrency; legacy `0.3.0` loader isolated)
- Subagent delegation: native (synchronous seam) (`delegation.subagentRun`; no asynchronous manager; generic subagent seam remains ungoverned unless composed with `contract04.delegation`)
- Retriever: native (`retriever.Document`, `retriever.Retriever`, `retriever.retrieveDocuments`)

## Boundaries

- In-process framework; not a model provider, hosted service, workflow engine,
  identity provider, or safety controller.
- No exactly-once, sandbox-isolation, production-security, real-time, or
  physical-safety claim.
- Registry pages are release snapshots. Verify the installed package version and
  read the canonical documentation for behavior and limits.
- Reference application sources are not end-to-end portfolio acceptance.

## Community

- Language repository (examples and targeted content): <https://github.com/axisvela/praxo-core-zig>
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
