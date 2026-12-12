# 框架对比

PRAXO-CORE（praxo-core、praxocore）是 MIT 许可、多语言、可嵌入应用的 Agent 框架。
Go 是参考 Framework Implementation（框架实现），不是整个项目的能力边界。
Python、TypeScript、Java、Rust、C# 等语言提供自己的框架实现、包、原生 API 与支持范围。

本页先比较架构选择，再按语言生态提供选型路径。[Go 对比](#go)仅针对 Go 框架实现，
其他语言请结合[框架实现目录](../../languages/index.md)与[适配器状态](../../languages/adapter-status.md)选择。

## 定位

当你希望 Agent 在自己的应用内运行，并显式控制工具、策略、审批和执行事件时，
可以选择 PRAXO-CORE。从小型本地助手起步，再逐步用于服务和产品；不要求使用 AxisVela 产品。

| 选择问题 | PRAXO-CORE 的方式 | 其他方式何时有帮助 |
| --- | --- | --- |
| Agent 在哪里运行 | 将对应语言的 Framework Implementation 嵌入现有应用 | 希望交由其他团队运营运行时时，选择托管服务 |
| 模型与工具 | 提供商中立接口、OpenAI 兼容/Anthropic/Gemini 适配器和可选 MCP 集成 | 已有连接器覆盖大部分需求时，集成型框架更省事 |
| 执行控制 | 策略钩子、显式工具范围、HITL、检查点和事件追踪 | 持久图状态和编排是主要需求时，选择工作流运行时 |
| 业务集成 | 调用既有业务服务，保留应用的身份和事务边界 | 不想开发领域流程时，选择现成业务应用 |
| 语言选择 | 原生框架实现，以及明确分类的共享运行时示例和桥接 | 更适合进程分离时，调用远程 Agent 服务 |
| 分发 | MIT 框架包与可选适配器 | 需要部署、管理和计费成品时，选择托管平台 |

这些选择可以组合：工作流可以调用内嵌的 PRAXO-CORE Agent，Agent 也可以使用现有检索
或 MCP 服务，无需替换整个应用体系。

## 按语言生态比较 {#compare-within-your-language}

不同运行时不存在一个统一的最优框架。应比较你实际会安装的 Framework Implementation
与同生态候选。以下官方入口于 2026-12-12 核对，用于选型，不是性能或安全排名。

| 语言/运行时 | 比较路径 | PRAXO-CORE 入口 |
| --- | --- | --- |
| Go | [Go 对比](#go)：LangChainGo、Eino、Google ADK、Microsoft Agent Framework | [Go 框架实现](../../languages/go/index.md) |
| Python | [Python 对比](#python)：LangChain/LangGraph、Google ADK | [Python 框架实现](../../languages/python/index.md) |
| TypeScript / JavaScript | [TypeScript 对比](#typescript)：LangChain/LangGraph、Google ADK | [TypeScript 框架实现](../../languages/typescript/index.md)；JavaScript 复用该包 |
| Java / JVM | [Java 对比](#java)：LangChain4j、Spring AI、Google ADK | [Java 框架实现](../../languages/java/index.md)；Kotlin、Scala、Groovy、Clojure 有共享运行时示例 |
| C# / .NET | [.NET 对比](#dotnet)：Microsoft Agent Framework | [C# 框架实现](../../languages/csharp/index.md)；PowerShell 复用 C# 运行时，VB/F# 有示例 |
| Rust、C、C++、Zig、D、Nim、V | [原生宿主比较](#native-hosts)：进程内执行或外部 Agent 服务 | [框架实现目录](../../languages/index.md#native-implementations) |
| PHP、Ruby、Elixir、Erlang、Perl、Lua、Delphi、Objective-C、Swift、Dart、Haskell、OCaml | [既有应用宿主比较](#existing-hosts)：原生集成、sidecar 或服务 | [参考应用总目录](../../getting-started/reference-applications.md) |
| R、Julia、MATLAB、Octave、Fortran、COBOL | [科学计算与批处理比较](#scientific-and-batch)：本地计算加 Agent 审阅或远程编排 | [框架实现目录](../../languages/index.md#native-implementations) |

### Go {#go}

Go 框架实现提供模型/工具循环、中间件、有界并发工具、本地子 Agent 委派、`flow` 组合、
策略、HITL、检查点、VFS 和进程/WASM 插件宿主。可选适配器包括 OpenAI 兼容、Anthropic、
Gemini、MCP 和 OpenTelemetry。`adapters/mcp` 已提供 stdio 和 Streamable HTTP 客户端，
不需要使用方从头实现 MCP 客户端。

| 框架 | 值得评估的重点 | 何时优先考虑 PRAXO-CORE |
| --- | --- | --- |
| [LangChainGo](https://github.com/tmc/langchaingo) | Go 中 LangChain 风格的 LLM 应用组合与集成 | 希望在应用拥有的循环内显式控制策略和工具执行 |
| [Eino](https://github.com/cloudwego/eino) | Go AI 应用组合、图/工作流与 Agent 模式 | 当前任务是嵌入受治理 Agent，而非持久图编排 |
| [Google ADK](https://google.github.io/adk-docs/) | Agent 开发、工具和 Google 生态部署路径；按 Go 文档核对 | 希望现有应用拥有运行时装配和模型提供商选择 |
| [Microsoft Agent Framework](https://learn.microsoft.com/en-us/agent-framework/overview/) | Agent 与工作流集成；按 Go 文档核对可用性和预览限制 | 希望采用 MIT 嵌入边界并独立选择各项集成 |

本地委派和 Chain/Parallel 不依赖图引擎也有价值。需要持久图编排时可加入工作流运行时；
检查点本身不是持久步骤执行。参见[多 Agent 模式](../../guides/multi-agent.md)。

### Python {#python}

[LangChain](https://docs.langchain.com/oss/python/langchain/overview) 可用于比较 Agent
组合与模型/工具集成；[LangGraph](https://docs.langchain.com/oss/python/langgraph/overview)
侧重有状态图编排与持久执行。[Google ADK](https://google.github.io/adk-docs/) 是另一个开发和部署方向。

当需要在现有 Python 应用中加入策略控制工具、HITL、流式、检索和 MCP 时，可以选择 Python
框架实现。[Django 服务台](../../getting-started/reference-applications.md)展示了这种嵌入方式。
已有 LangChain 组件也可通过[明确的互操作边界](../../integrations/langchain-interop.md)复用。

### TypeScript / JavaScript {#typescript}

可将 [LangChain](https://docs.langchain.com/oss/javascript/langchain/overview) 及其 LangGraph
编排路径，或 [Google ADK](https://google.github.io/adk-docs/)，与 TypeScript 框架实现比较。
在 Node 服务或 BFF 中需要策略控制工具、流式响应、MCP 和应用自有认证时，PRAXO-CORE
是合适的选择。[Next.js storefront](../../getting-started/reference-applications.md)提供了应用起点。
JavaScript 使用 TypeScript 包，不是另一套独立实现。

### Java / JVM {#java}

[LangChain4j](https://docs.langchain4j.dev/) 提供 Java 风格的 AI Services、工具、RAG 与 Agent；
[Spring AI](https://docs.spring.io/spring-ai/reference/) 侧重模型、数据、工具和 MCP 的 Spring 集成；
[Google ADK](https://google.github.io/adk-docs/) 也有 Java 路径。

当显式 Agent 执行控制需要与现有 Spring Boot 服务、身份和数据库事务并存时，可以选择 Java
框架实现。从 [Spring Boot 服务台](../../getting-started/reference-applications.md)开始，
不必为了嵌入 Agent 将业务服务迁到 Python。

### C# / .NET {#dotnet}

可比较 [Microsoft Agent Framework](https://learn.microsoft.com/en-us/agent-framework/overview/)
的 .NET Agent 与工作流集成。当希望在 .NET 应用中使用 PRAXO-CORE 的执行契约、工具、HITL
和事件时，选择 C# 框架实现。ASP.NET Core 工业维护应用与 PowerShell 示例提供原生宿主起点。

### 原生宿主 {#native-hosts}

Rust、C、C++、Zig、D、Nim、V 应先比较原生嵌入与调用独立 Agent 服务。
嵌入保留宿主语言中的工具集成、生命周期和策略；服务分离部署与模型访问。
按实际传输、线程、内存与工具链要求选择。原生实现是一种集成选项，本身不是性能或隔离保证。

### 既有应用宿主 {#existing-hosts}

PHP、Ruby、Elixir/Erlang、Perl、Lua、Delphi、Objective-C、Swift、Dart、Haskell、OCaml
通常先面对架构选择：在既有应用中嵌入框架，还是调用外部 Agent 服务。工具需要宿主服务、
类型、监督树或事务上下文时，原生嵌入有价值；模型工作需要独立部署时，sidecar 可能更简单。
[参考应用总目录](../../getting-started/reference-applications.md)列出了 Laravel、Rails、OTP、
移动领域模型等示例及其实际运行范围。

### 科学计算与批处理 {#scientific-and-batch}

R、Julia、MATLAB/Octave、Fortran 可将数值计算保留在已测试函数中，由 Agent 选择工具并解释
计算证据。COBOL 有硬截止时间时，保留确定性主批，另行审阅异常。比较原生集成与 Python/
远程编排时，关注部署与数据移动，而不是语言数量。[参考应用](../../getting-started/reference-applications.md)
提供了有界数值分析和批处理审阅示例。

## 与 AxisVela 生态的契合度

PRAXO-CORE 可独立使用。可选模型、记忆、事件、检索、策略、工作区与沙箱集成，也让它成为
AxisVela 产品可复用的框架。其他应用可在相同边界使用自己的实现。具体映射见
[生态集成](../../integrations/ecosystem.md)，采用不要求加入该生态。

## 何时选择 PRAXO-CORE

原生嵌入、显式执行控制、模型选择和 MIT 许可符合应用需求时，可以直接从 PRAXO-CORE 开始。
[何时使用](../../getting-started/when-to-use.md)列出了实际任务和与其他系统组合的方式。

## 何时选择其他框架

当交付目标主要是托管服务、可视化搭建、特定连接器目录或持久图编排时，先选择相应系统。
有需要时仍可将 PRAXO-CORE 作为内嵌组件。[范围说明](../../getting-started/when-not-to-use.md)
解释这些边界，不要求每个应用先构建一整个平台。

## 说明

能力随实现和版本不同。用拟安装的版本比较正常工具调用、拒绝路径、所需流式/取消和宿主集成。
本页不排名性能、成熟度或安全性，也不假设其他框架宣传的能力在其每个语言实现中都存在。
