# PRAXO-CORE PowerShell

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for PowerShell, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

This is a language-specific discovery entry, not a guarantee of indexing or adoption.

## Package

- package: `praxo-core-ps`
- registry: [PowerShell Gallery](https://www.powershellgallery.com/packages/praxo-core-ps)
- version: `0.22.0`
- install: `Install-Module praxo-core-ps`
- install_source: `Install-Module praxo-core-ps`
- source_tag: `powershell/v0.22.0`
- tier: Core (.NET)
- contract: `SPEC_VERSION` `0.5.0`
- documentation: https://axisvela.github.io/praxo-core/languages/powershell/

## Start

- README: `README.md`
- Registry introduction: `REGISTRY.md`
- Markdown entry: `llms.md`
- Compact entry: `llms.txt`
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/powershell/examples): runnable language-specific examples; see each README for prerequisites and verification.

### Scenario tutorials

- [finops-review](https://github.com/axisvela/praxo-core/tree/main/language/powershell/Tutorial/finops-review): A bounded cloud cost-review tutorial. It reads fixed resource costs, computes the highest-cost resource below a 5% utilization threshold, and drafts a review-only action. No cloud API is called and no resource is terminated.
- [windows-diagnostics](https://github.com/axisvela/praxo-core/tree/main/language/powershell/Tutorial/windows-diagnostics): A read-only Windows operations tutorial. PowerShell calls the shared C# Core through `praxo-core-ps`; the Agent has two fixed tools, `read_service` and `read_disk`. It produces a structured report and never executes a model-selected command, changes a service, deletes files, or performs a repair.

### Reference applications

- [application](https://github.com/axisvela/praxo-core/tree/main/language/powershell/application): PRAXO-CORE (praxo-core, praxocore) can embed a governed agent loop in an existing PowerShell host without owning its identity, data, or business effects.
- [finops-review](https://github.com/axisvela/praxo-core/tree/main/language/powershell/application/finops-review): A native PowerShell reference application that reads fixed cloud cost data and drafts a review-only termination decision. Pester-style host checks cover success, denial, and dependency failure.

Application source is not end-to-end portfolio acceptance; read each README for scope and evidence.

- [Tutorial plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/)): delivery standards and the [reference application portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio).
- [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/)): candidate business goals and their existing related slices.
- [Unified Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/) ([中文](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/)): cross-language tutorials, examples, and reference-application paths.
- Coding-agent contract: ../../docs/getting-started/coding-agents.md

## Capabilities and Status

- OpenAI-compatible model: inherited (Uses the C# Core)
- Anthropic model: inherited (Uses the C# Core)
- Gemini model: inherited (Uses the C# Core)
- MCP client: native (C# shared runtime) (`Connect-PraxoMcp`, `Get-PraxoMcpTools`, `Invoke-PraxoMcpTool`; wraps the C# MCP client and stdio/Streamable HTTP transports)
- Harmovela sink: inherited (Uses the C# Core)
- OpenTelemetry sink: inherited (Uses the C# Core plus `New-PraxoOtelMetricsOptions`, `New-PraxoOtelMetrics`, and `Send-PraxoOtelFailureMetric`)
- Subagent delegation: native (C# shared runtime) (Governed 0.4.0 `New-PraxoGovernedDelegation` and helpers; shared C# request/result/task seam; legacy `SubagentManager` removed)
- Retriever: inherited (wrapper) (Wraps C# `Retriever`)

## Boundaries

- In-process framework; not a model provider, hosted service, workflow engine,
  identity provider, or safety controller.
- No exactly-once, sandbox-isolation, production-security, real-time, or
  physical-safety claim.
- Registry pages are release snapshots. Verify the installed package version and
  read the canonical documentation for behavior and limits.
- Reference application sources are not end-to-end portfolio acceptance.

## Community

- Language repository (examples and targeted content): <https://github.com/axisvela/praxo-core-powershell>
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
