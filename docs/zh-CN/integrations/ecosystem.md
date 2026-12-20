# AxisVela 生态集成

PRAXO-CORE 是 AxisVela Agent 共享的框架层。它暴露中立的契约，使生态组件
能够在不修改 Agent 循环的情况下提供适配器。大多数 AxisVela 公开仓库通过
四种方式之一集成：核心运行时接缝、工具或网关、事件/协调协议，或产品运行时
适配器。

## 可配置服务边界 {#configured-service-boundary}

[可配置服务提案](../reference/configured-service.md)是可选集成边界，不替代产品运行时。
服务与共享 UI 实施均为适用 1.0/稳定门槛之后的长期工作。当前应用可直接嵌入并注入
原生框架实例和依赖，不要求服务宿主或 UI。未来的
宿主部署目录选择一份或多份单 Agent 可移植定义、已验证租户上下文、隔离绑定及不可变
revision。统一服务 API 的目标是让独立 UI 项目连接兼容的语言后端，不按语言编写业务
逻辑。产品仍拥有身份、审批流程、持久业务状态和管理。已有适配器不能证明该拟议
HTTP 兼容性或多服务隔离已成立。

## 核心集成映射

| 生态组件 | PRAXO-CORE 接缝 | 典型适配器 |
| --- | --- | --- |
| 模型与推理路由 | `pkg/model`（`Model`、`Provider`、`ModelRouter`、`ProviderProfile`） | [NOETIVELA](https://github.com/axisvela/noetivela-open) / PRAXOVELA 提供商路由器 |
| 记忆 | `pkg/memory`（`Store`、`ContextAssembler`） | [Mnemovela](https://github.com/axisvela/mnemovela-open) |
| 事件 | `pkg/event`（`Sink`、`PublisherSink`） | [Harmovela](https://github.com/axisvela/harmovela) / 产品事件存储 |
| 检索 | `pkg/retriever`（`Retriever`、`Document`） | [GNOSIVELA](https://github.com/axisvela/gnosivela-open) / Mnemovela |
| 策略 | `pkg/policy`（`Hook`、`PathChecker`） | [AEGIVELA](https://github.com/axisvela/aegivela-open) / 产品策略引擎 |
| 沙箱 | `pkg/sandbox`（`Sandbox`、`Interpreter`） | 产品沙箱 |
| 工具 | `pkg/tool`（`Tool`、`Gateway`） | 产品工具网关 / [LIMENORA](https://github.com/axisvela/limenora-open) |
| 图执行 | `pkg/agent`、`pkg/agent/stream` | [RHEOVELA](https://github.com/axisvela/rheovela-open) |
| 产品运行时 | 所有接口 | [PRAXOVELA](https://github.com/axisvela/praxovela-open) |

适配器骨架：[`language/go/examples/ecosystem`](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/ecosystem)。
独立的 [`language/go/examples/ecosystem/mcp`](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/ecosystem/mcp)
模块使用内存服务器演示 MCP 资源和提示词。

## 适配器模块

- [`adapters/openaicompat`](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/openaicompat) 是仅使用标准库的
  OpenAI 兼容模型适配器，适用于 Ollama、vLLM 和支持 OpenAI 兼容接口的服务。
- [`adapters/mcp`](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/mcp) 是可选的 MCP 模块，支持工具、
  resources 和 prompts。它是独立的 Go 模块，因此核心框架不依赖 MCP Core。
- [`adapters/otel`](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/otel) 是可选的 OpenTelemetry 事件
  Sink，将生命周期事件映射为 span，且不会把 OpenTelemetry 加入核心模块。
- [`adapters/anthropic`](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/anthropic) 是原生 Anthropic Messages
  适配器，支持工具调用、usage 和 SSE 流式输出。
- [`adapters/gemini`](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/gemini) 是原生 Gemini generateContent
  适配器，支持 function call 和 SSE 流式输出。
- [`adapters/harmovela`](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/harmovela) 通过 Harmovela HTTP
  事件 API 发布生命周期事件，无需导入 Harmovela Core。
- [`adapters/a2a`](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/a2a) 将 Agent 暴露为 A2A 服务端
  Executor，供 Agent-to-Agent 客户端调用。

## NOETIVELA 与模型路由

可以。[NOETIVELA](https://github.com/axisvela/noetivela-open) 是 AxisVela 的
推理基础设施（inference fabric），可以接入模型接缝。

- 将 NOETIVELA 的受治理 Chat API 包装为 `model.Model` 或 `model.Provider`；
  `model.ChatModel` 可以把 `Provider` 适配为 `Model`。
- 在适配器内将中立的 `model.Request` 映射为 NOETIVELA Inference Contract。
  task、modality、region、数据分类等契约字段属于适配器或产品配置；核心
  请求不会新增 NOETIVELA 专用字段。Agent 不会填充 `model.Request.Model`，
  因此应从适配器状态、运行上下文或消息中推导契约，而不是假设模型名。
- 需要按端点描述上下文、输出、工具、流或缓存能力时，使用
  `model.ProviderProfile`。
- 框架不内置 NOETIVELA Go Core 或提供商凭据。`noetivela-open` 采用
  Apache-2.0，可由适配器或产品导入。
- [`language/go/examples/ecosystem-sdk`](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/ecosystem-sdk) 模块直接使用真实的
  NOETIVELA、Mnemovela、GNOSIVELA、AEGIVELA、LIMENORA 和 RHEOVELA Go Core。
  它是独立模块，因此核心框架模块不依赖产品 Core。Harmovela 单独发布为
  `adapters/harmovela`。
- `ecosystem.Noetivela` 骨架展示了契约映射形态；`ecosystem.Model` 和
  `ecosystem.Provider` 覆盖通用回调形态。
- [可运行示例](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/ecosystem/cmd/demo) 将 NOETIVELA、记忆、事件、
  策略和工具网关适配器接入 Agent。
- NOETIVELA SDK 的 `ChatResponse` 只暴露文本内容，不暴露工具调用。若需要
  Agent 工具调用，应使用保留 tool-call 字段的自定义 HTTP 适配器，或把工具
  执行留在产品运行时。

## 其他 AxisVela 组件

这些组件不是核心 Agent 循环的基础能力，但可以通过工具、事件、策略输入或
产品运行时适配器接入。可浏览
[当前公开仓库列表](https://github.com/orgs/axisvela/repositories?q=visibility%3Apublic+archived%3Afalse)。

| 组件 | 公开仓库 | 集成方式 |
| --- | --- | --- |
| EIDOVELA | [eidovela-open](https://github.com/axisvela/eidovela-open) | Agent 身份；产品运行时或策略输入 |
| NOMIVELA | [NOMIVELA-open](https://github.com/axisvela/NOMIVELA-open) | Agent 注册表与命名空间；产品运行时或工具发现 |
| SYMBIVELA | [symbivela-open](https://github.com/axisvela/symbivela-open) | 人工审批与干预；HITL 决策或产品 UI |
| TEKMOVELA | [tekmovela-open](https://github.com/axisvela/tekmovela-open) | 验证与保障；工具或发布门禁 |
| MODUREGIS | [moduregis-open](https://github.com/axisvela/moduregis-open) | 能力注册表；`tool.Registry` 或 `tool.Gateway` |
| SYNDOVELA | [SYNDOVELA-open](https://github.com/axisvela/SYNDOVELA-open) | 技能组合；产品加载的工具或技能 |
| ONTOVELA | [ontovela-open](https://github.com/axisvela/ontovela-open) | 数字孪生与世界模型；工具或检索 |
| ORCHADYN | [orchadyn-open](https://github.com/axisvela/orchadyn-open) | 能力规划；工具或产品编排 |
| COORDIVELA | [coordivela-open](https://github.com/axisvela/coordivela-open) | 开发协调；事件、工具或产品集成 |
| KINETOVELA | [kinetovela-open](https://github.com/axisvela/kinetovela-open) | Robot/Fleet 运行生命周期、Mission 分配与物理效果证据；公开契约工具/产品集成，不是 Core 沙箱 |
| PEIRAVELA | [peiravela-open](https://github.com/axisvela/peiravela-open) | 实验世界、场景、扰动和原始 SimulationEvidence；公开 SUT adapter SPI，不拥有 Mission 或最终保障权威 |
| AKROVELA | [akrovela-open](https://github.com/axisvela/akrovela-open) | 受治理现场执行核心：局部操作、尝试、回执与 F5 组件适配器；像 PRAXOVELA 一样通过产品侧适配器嵌入 PRAXO-CORE，不是第二个 Agent 循环 |
| DIDACTOVELA | [didactovela-open](https://github.com/axisvela/didactovela-open) | 目标为数据/标注/训练与候选产物生命周期；不是框架记忆、生产推理或授权策略 |

AKROVELA 为 `0.13.0` 组件发布；DIDACTOVELA 仍为未发布 `0.1.0` 产品。AKROVELA 已选定为
试点消费者，并像 PRAXOVELA 一样通过产品侧适配器将 PRAXO-CORE 作为自身产品组件嵌入；两者
产品定位和状态不同。适配器与 F5 本地组件范围已存在，但真实 ROS 2/Gazebo/硬件执行、数据集/
训练路径和已验证机器人集成尚未实现；已有网关、推理与 spool 不会自动迁移。接入前先审查
已发布领域契约；这些职责边界不改变 Core API/Wire 或默认行为。

具身集成中，PEIRAVELA 实验证据、KINETOVELA Mission/效果记录、ONTOVELA 运行世界状态、
TEKMOVELA 独立保障分别保留。KINETOVELA 本地安全边界独立于控制面。这些是可选集成角色，
不是 Core 必需依赖或已验证互操作声明。只使用已发布契约；`peiravela-open/sdk/go` 的 Apache-2.0
SUT SPI 不是 AGPL 运行时，本身也不提供 Mission 状态或取消确认。

## 核心接缝如何工作

- **模型。** 实现 `model.Model`，或适配现有的提供商路由器。
  `model.ProviderProfile` 按模型前缀描述上下文、输出、工具、流和缓存能力。
- **记忆。** 实现 `memory.Store` 以支持会话、工作区或长期记忆。
- **事件。** 实现 `event.Sink`，将生命周期事实发布到 Harmovela。相同事件
  也可以持久化到产品事件存储。
- **检索。** 实现 `retriever.Retriever`；GNOSIVELA 和 Mnemovela 可以提供
  文档、语义依据和上下文。
- **策略。** 实现 `policy.Hook` 进行授权；AEGIVELA 和产品策略引擎在此
  接入。`policy.PathChecker` 提供内置路径约束。
- **沙箱。** 实现 `sandbox.Sandbox` 以隔离命令执行；产品沙箱提供隔离。
- **工具。** 注册 `tool.Tool`。产品工具网关和 LIMENORA 通过
  `tool.Gateway` 暴露产品拥有的外部工具。
- **图执行。** RHEOVELA 拥有图与子图执行。PRAXO-CORE 暴露 Agent 节点、
  会话和流边界。
- **插件。** `pkg/plugin/bridge` 将运行时插件宿主映射到工具、模型、策略、
  记忆和沙箱契约。

## 边界

- 接口和线格式契约位于 MIT 框架中。
- 具体适配器、凭据、租户策略、信任存储、SBOM/证据和插件物化归产品所有。
- 框架不导入产品代码，也不捆绑提供商 Core、向量数据库或 MCP 客户端。
- 本仓库列出的是集成接缝，而不是已随框架发布的适配器。产品实现可以位于
  PRAXOVELA 或其他 AxisVela 仓库。
