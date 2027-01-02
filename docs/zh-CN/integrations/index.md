# 适配器索引

PRAXO-CORE 保持 Core 与可选适配器分离，Core API 按兼容策略演进，可选模块独立版本化。
2027-01-01 核对源码与标签，不代表重新完成真实服务验收。
其他语言的框架实现见[适配器矩阵](../languages/adapter-status.md)。

## 模型适配器

| 适配器 | 导入路径 | 接缝 | 状态 |
| --- | --- | --- | --- |
| OpenAI 兼容 | `github.com/axisvela/praxo-core-go/v2/adapters/openaicompat` | `model.Model`、`model.StreamingModel` | 位于核心模块 |
| Anthropic | `github.com/axisvela/praxo-core-go/adapters/anthropic` | `model.Model`、`model.StreamingModel` | `adapters/anthropic/v0.1.0` |
| Gemini | `github.com/axisvela/praxo-core-go/adapters/gemini` | `model.Model`、`model.StreamingModel` | `adapters/gemini/v0.1.1` |

OpenAI 兼容适配器仅使用标准库，适用于 Ollama、vLLM 和托管 OpenAI 兼容端点。
支持的端点可设置 `IncludeUsage` 获取流式 token 用量。流在既没有 `[DONE]` 也没有
finish reason 时结束会被拒绝，不再当作完整回答。端点报告
`prompt_tokens_details.cached_tokens` 时会映射缓存 token。Anthropic 与 Gemini 是
对应 API 的原生适配器。

## 工具与协议适配器

| 适配器 | 导入路径 | 接缝 | 状态 |
| --- | --- | --- | --- |
| MCP | `github.com/axisvela/praxo-core-go/adapters/mcp` | `tool.Gateway`、resources、prompts | `adapters/mcp/v0.4.0` |
| OpenTelemetry | `github.com/axisvela/praxo-core-go/adapters/otel` | `event.Sink` | `adapters/otel/v0.2.0` |
| Harmovela | `github.com/axisvela/praxo-core-go/adapters/harmovela` | `event.Sink` | `adapters/harmovela/v0.1.0` |
| A2A | `github.com/axisvela/praxo-core-go/adapters/a2a` | `a2asrv.AgentExecutor` | `adapters/a2a/v0.1.0` |
| Multi-agent | `github.com/axisvela/praxo-core-go/adapters/multiagent` | supervisor 与顺序委派 | `adapters/multiagent/v0.2.0` |
| KELIVELA | `github.com/axisvela/praxo-core-go/adapters/kelivela` | VFS、executor、sandbox、workspace session | `adapters/kelivela/v0.1.0` |
| Workspace | `github.com/axisvela/praxo-core-go/adapters/workspace` | workspace provider/session | `adapters/workspace/v0.1.0` |

MCP 模块通过 `tool.Gateway` 暴露工具，并提供 resources 和 prompts 的模块级辅助函数。
模型工具注册使用保留服务器 input schema 的 `NewTools`，不要以通用 gateway 包装推断同等行为。
OpenTelemetry 提供 span 映射与失败指标，默认排除事件数据，OTLP exporter/transport 由调用方配置；
见[OpenTelemetry 矩阵](../languages/adapter-status.md#opentelemetry)。
KELIVELA 是可选服务适配器，不是内置隔离；见[Sandbox 矩阵](../languages/adapter-status.md#sandbox-kelivela)。

## AxisVela SDK Recipes

这些 recipes 位于
[`language/go/examples/ecosystem-sdk`](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/ecosystem-sdk)，
是示例而不是已发布的适配器模块。

| 组件 | 适配器 | 接缝 |
| --- | --- | --- |
| NOETIVELA | `noetivela.Adapter` | `model.Model` |
| Mnemovela | `mnemovela.Store` | `memory.Store` |
| GNOSIVELA | `gnosivela.Retriever` | `retriever.Retriever` |
| AEGIVELA | `aegivela.Hook` | `policy.Hook` |
| LIMENORA | `limenora.Gateway` | `tool.Gateway` |
| RHEOVELA | `rheovela.Runner` | Agent 会话到工作流实例 |

Harmovela 是已发布的适配器模块，而不是 recipe：它直接使用 HTTP events 协议，
不需要较重的 Harmovela Go 模块。

## 框架互操作

- [LangChain 与 LangGraph 互操作](langchain-interop.md)：实验性接缝，已针对固定
   `langchain-core` `1.9.2` 消息/模型类与 `langgraph` `1.2.25` 离线节点编排验证。
   Core 保留工具授权与执行；未验证真实 Provider、部署图或 checkpointer。

## 一致性检查

在实现方自己的测试中使用 `pkg/conformance` 验证公开契约：

```go
if err := conformance.CheckVFSBackend(ctx, backend); err != nil {
    t.Fatal(err)
}
if err := conformance.CheckMemoryStore(ctx, store); err != nil {
    t.Fatal(err)
}
```

检查覆盖 VFS 的 write、stat、read、list、glob、grep、delete、递归删除和
`ErrNotFound`，以及 memory 的 put、search、会话隔离和结果上限。
`CheckEventSink`、`CheckPolicyHook`、`CheckGateway`、`CheckGatewayExecute`
和 `CheckSandbox` 覆盖其他运行时接缝。`CheckModel`、`CheckStreamingModel`、
`CheckTool` 和 `CheckRetriever` 覆盖剩余契约。Policy、gateway 执行、sandbox、
model 和 retriever 用例由调用方提供，因为其行为取决于产品和环境。`Run` 执行
一组命名检查并一次性报告所有失败。这些检查是增量补充，不替代实现方自己的
测试。

## 新增适配器

1. 实现对应的核心接口。
2. 不要把产品 Core 放入核心模块；需要时使用独立模块。
3. 添加测试，包括 `var _ model.Model = Adapter{}` 之类的编译期断言。
4. 记录映射关系和限制。
5. 可选模块使用 `adapters/<name>/vX.Y.Z` 标签。

可复制示例参见 [Recipes](../guides/recipes.md)，完整集成映射参见
[AxisVela 生态](ecosystem.md)。
