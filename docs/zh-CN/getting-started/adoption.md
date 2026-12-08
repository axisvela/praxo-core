# 采用指南

本指南面向评估或集成 PRAXO-CORE 的团队，涵盖评估路径、最小原型、生产检查
清单和常见陷阱。

## 1. 评估

在需要以下能力时，PRAXO-CORE 是合适的选择：

- 具有明确策略、沙箱、检查点、记忆和事件边界的受治理 Agent 内核
- 提供商中立的契约，以及可选的内置适配器；凭证、路由和外部服务仍由产品负责
- 可嵌入且不产生 AGPL 义务的 MIT 许可框架
- AxisVela 生态的一等接缝

当前范围已超出最初的 Go 单内核：超过三十个 Core 条目共享契约，多个 Core 提供原生 OpenAI 兼容、Anthropic 和 Gemini 适配器，并可选接入 MCP、A2A、OpenTelemetry 和 Harmovela。它仍不是托管式 Agent 服务、模型提供商、向量数据库或开箱即用的聊天 UI。如果这些正是你的需求，或需要持久图运行时，请先阅读[何时不应选择 PRAXO-CORE](when-not-to-use.md)。

## 2. 构建 30 分钟原型

显式选择[集成层次](../reference/execution-profiles.md)：Standard Embedding 是当前能力；
Governed Execution Profile 是验收设计，已有部分集成证据，包括模型/工具访问前的产品强制入口；
Embodied Integration Profile 是面向 AKROVELA 试点的设计提案，本地 P1/F5 与 E1-E8 门禁已通过，
但尚无已接受的 P2/P3 运行。以下原型不实现或认证任一 Profile，仅添加 Policy 并不足以满足治理要求。

先运行[Go 独立消费者](consumer-go.md)，无需模型服务即可验证发布包与允许/拒绝行为。
以下端点原型是后续步骤，不是完整独立应用。

Python 应用可从[Python 独立消费者](consumer-python.md)开始。
TypeScript 应用可从 [TypeScript 独立消费者](consumer-typescript.md)开始。
Java 应用可从 [Java 独立消费者](consumer-java.md)开始。

1. 添加模块：

   ```bash
   go get github.com/axisvela/praxo-core/v2@v2.14.0
   ```

2. 使用 OpenAI 兼容适配器连接 Ollama 或托管端点：

   ```go
   adapter := openaicompat.Adapter{
       BaseURL: "http://localhost:11434/v1",
       Model:   "llama3.2",
   }
   ```

3. 注册一个工具并创建 Agent：

   ```go
   tools := tool.NewRegistry()
   tools.Register(myTool{})

   ag, err := agent.New(agent.Options{
       Model:        adapter,
       Tools:        tools,
       AllowedTools: []string{(myTool{}).Name()},
       MaxSteps:     4,
       Policy:       policy.FuncHook(allow),
       Events:       event.FuncSink(logEvent),
   })
   ```

4. 运行会话：

   ```go
   result, err := ag.Run(ctx, agent.Session{
       ID:          "demo",
       TenantID:    "local",
       WorkspaceID: "default",
   }, "Inspect the workspace and summarize it.")
   ```

可运行版本参见 [快速开始](quickstart.md) 和 [Recipes](../guides/recipes.md)。

本原型继续固定使用 `v2.14.0`。该版本包和当前受治理源码均支持旧式的具名
`AllowedTools` 写法；它通过 `tool.Tool` 接口的 `Name() string` 方法获取已注册工具的名称。
固定版本包不提供较新的 `Scope` API，因此这里刻意不使用该 API。
迁移到当前受治理默认行为时，应保留显式策略 Hook。

## 3. 映射集成点

| 需求 | 接缝 | 起点 |
| --- | --- | --- |
| 模型访问 | `pkg/model` | `adapters/openaicompat`、NOETIVELA SDK 示例 |
| 记忆 | `pkg/memory` | `memory.MemoryStore`、Mnemovela Core 示例 |
| 检索 | `pkg/retriever` | GNOSIVELA Core 示例 |
| 工具 | `pkg/tool` | `tool.Registry`、`tool.Gateway`、MCP 适配器 |
| 事件 | `pkg/event` | `event.Sink`、Harmovela publisher |
| 授权 | `pkg/policy` | `policy.Hook`、AEGIVELA |
| 执行 | `pkg/sandbox` | `sandbox.Sandbox`、产品沙箱 |
| 文件 | `pkg/vfs` | `localfs`、`vfstools` |
| 持久化 | `pkg/checkpoint` | 产品拥有的检查点存储 |

## 4. 生产检查清单

- 将提供商凭据、租户策略和信任根放在框架之外。
- 策略默认失败关闭，并测试拒绝路径。
- 将 shell 或网络执行放在沙箱之后。
- 对长时间运行或有副作用的运行持久化检查点。
- 将事件转发到可观测性管线。
- 启动插件宿主前验证签名、SBOM 和信任。
- 固定框架版本，并运行 [兼容性](../project/status/version-compatibility.md) 中的检查。
- 在 CI 中运行 `GOWORK=off go test -race ./...`。
- 跟踪 [基准测试](../project/evaluation/benchmarks.md) 以检测回归。

## 5. 迁移说明

- 从 LangChainGo、Eino 或 ADK 迁移时，映射概念而不是复制代码。PRAXO-CORE
  将循环、提供商抽象、工具、记忆、事件、策略和插件拆分为独立契约。
- v1 使用方应遵循 [v2 迁移指南](../project/release/migration-v2.md)。
- 如果需要 AxisVela 集成，应优先使用 [生态指南](../integrations/ecosystem.md)，而不是
  在通用框架上叠加产品专用代码。

## 6. 常见陷阱

- **`model.Request.Model` 为空。** Agent 不会设置该字段。应从适配器状态、
  运行上下文或消息中推导提供商或契约配置。
- **NOETIVELA SDK 只支持文本。** 其 `ChatResponse` 不暴露工具调用。需要工具
  调用时应使用自定义 HTTP 适配器。
- **MCP 认证绑定在会话上。** MCP 适配器会忽略 `tool.Gateway.Execute` 的
  token 参数。
- **MCP 工具列表有缓存。** 服务器工具变化后调用 `Refresh`。
- **GNOSIVELA 尚无 `v3` semver 标签。** 示例固定 pseudo-version。
- **VFS 约束是检查后使用。** 高风险工作负载应增加操作系统级约束。

## 7. 下一步

- [快速开始](quickstart.md)
- [Recipes](../guides/recipes.md)
- [AxisVela 生态](../integrations/ecosystem.md)
- [对比](../project/evaluation/comparison.md)
- [安全模型](../security/index.md)
- [Reference workspace agent](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/reference)
