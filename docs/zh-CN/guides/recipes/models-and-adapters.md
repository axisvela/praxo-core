# 模型与适配器

Provider、协议、遥测与适配器配方。

本页片段面向 Go 2.15+ 源码及其受治理默认行为；较早的固定版本包有所不同。
`applicationPolicy` 是宿主提供的 `policy.Hook`。除非明确展示，否则示例不包含工具，
仅使用模型的 Agent 装配显式设置 `ToolScopeNone`。这些是装配片段，不是独立程序；
完整示例参见[快速开始](../../getting-started/quickstart.md)及下方链接的可运行配方路径。

## OpenAI 兼容模型 {#openai-compatible-model}

适用于 Ollama、vLLM 和托管的 OpenAI 兼容 API。适配器只使用标准库。

```go
adapter := openaicompat.Adapter{
    BaseURL: "http://localhost:11434/v1",
    Model:   "llama3.2",
}

ag, err := agent.New(agent.Options{
    Policy:   applicationPolicy,
    Scope:    &agent.ToolScope{Mode: agent.ToolScopeNone},
    Model:    adapter,
    MaxSteps: 4,
})
```

该适配器也实现 `model.StreamingModel`。设置 `agent.Options.OnDelta` 可接收流式
文本；工具调用增量会聚合到最终响应中。支持的端点可设置 `IncludeUsage: true`
获取流式 token 用量。

参见 [快速开始](../../getting-started/quickstart.md) 和
[OpenAI 兼容适配器](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/openaicompat)。

## MCP 工具 {#mcp-tools}

使用可选的 MCP 模块，通过 `tool.Gateway` 暴露 MCP 工具。

```go
client := mcpsdk.NewClient(&mcpsdk.Implementation{Name: "agent", Version: "v0.1.0"}, nil)
session, err := client.Connect(ctx, &mcpsdk.CommandTransport{
    Command: exec.Command("my-mcp-server"),
}, nil)
if err != nil {
    return err
}
defer session.Close()

tools, err := mcpadapter.NewTools(ctx, session)
if err != nil {
    return err
}
for _, item := range tools {
    registry.Register(item)
}
```

MCP 认证绑定在客户端会话上。`NewTools` 通过 `tool.SpecProvider` 保留每个
server 的输入 schema；底层 `NewGateway`/`tool.NewGatewayTools` 路径只携带名称
和描述。若直接使用 `NewGateway`，服务器工具变化后调用 `Refresh`。应将每个
MCP server 视为不可信代码：与其他工具使用相同的策略、sandbox 和凭据边界，
不要传递环境中的隐式密钥。

同一模块也暴露 resources 和 prompts：

```go
resources, err := mcpadapter.ListResources(ctx, session)
contents, err := mcpadapter.ReadResource(ctx, session, "embedded:info")
prompts, err := mcpadapter.ListPrompts(ctx, session)
messages, err := mcpadapter.GetPrompt(ctx, session, "greet", map[string]string{
    "name": "Ada",
})
```

参见
[MCP 适配器](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/mcp)。

## Anthropic Messages {#anthropic-messages}

使用原生适配器连接 Anthropic 模型，支持工具调用、usage 和 SSE 流式输出。

```go
adapter := anthropic.Adapter{
    APIKey:    os.Getenv("ANTHROPIC_API_KEY"),
    Model:     "claude-sonnet-4-5",
    MaxTokens: 1024,
}

ag, err := agent.New(agent.Options{
    Policy:   applicationPolicy,
    Scope:    &agent.ToolScope{Mode: agent.ToolScopeNone},
    Model:    adapter,
    MaxSteps: 4,
})
```

参见
[Anthropic 适配器](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/anthropic)。

## Gemini generateContent {#gemini-generatecontent}

使用原生适配器连接 Gemini 模型，支持 function call、usage 和 SSE 流式输出。

```go
adapter := gemini.Adapter{
    APIKey:    os.Getenv("GEMINI_API_KEY"),
    Model:     "gemini-2.5-pro",
    MaxTokens: 1024,
}

ag, err := agent.New(agent.Options{
    Policy:   applicationPolicy,
    Scope:    &agent.ToolScope{Mode: agent.ToolScopeNone},
    Model:    adapter,
    MaxSteps: 4,
})
```

参见
[Gemini 适配器](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/gemini)。

## OpenTelemetry 事件 {#opentelemetry-events}

使用可选的 OpenTelemetry 模块将生命周期事件转换为 span。

```go
provider := sdktrace.NewTracerProvider(
    sdktrace.WithBatcher(exporter),
)
defer provider.Shutdown(ctx)

ag, err := agent.New(agent.Options{
    Policy: applicationPolicy,
    Scope:  &agent.ToolScope{Mode: agent.ToolScopeNone},
    Model:  modelAdapter,
    Events: otelsink.New(provider),
})
```

每个事件会成为 `praxo.<event.type>` span，并带有会话、运行和时间戳属性。
适配器 v0.2.0 默认排除事件数据，可通过 `AllowedDataKeys` 选择经过审查的字段。
已发布的 v0.1.0 会导出全部事件数据，需在调用 `Emit` 前自行过滤。参见
[OpenTelemetry Sink](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/otel)。
适配器模块还提供无需 collector 的可运行示例：

```bash
cd adapters/otel
GOWORK=off go run ./example
```

## 适配器一致性检查 {#adapter-conformance-checks}

使用 `pkg/conformance` 验证自定义模型、流式模型、工具和检索器适配器，
无需 Provider 凭据。

```go
if err := conformance.CheckModel(ctx, adapter, conformance.ModelCase{
    Request:             model.Request{Messages: []model.Message{{Role: model.RoleUser, Content: "hi"}}},
    WantContentContains: "hello",
}); err != nil {
    return err
}
```

`CheckStreamingModel` 检查流式增量；`CheckTool` 检查名称、规格和调用；
`CheckRetriever` 检查结果及结果数量限制。参见
[适配器一致性配方](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/recipes/conformance-go)。
这些是契约检查，不是真实 Provider 的验证证据。

## 重试安全与未知结果 {#retry-safety-and-unknown-outcomes}

`pkg/tool.Retry` 按策略重试失败的调用。零值只尝试一次；应有意识地配置
`Attempts`、`BaseDelay`、`MaxDelay` 和 `ShouldRetry`。当 `Attempts > 1` 且未设置
`ShouldRetry` 时，所有错误都会重试，包括外部效果未知的传输或超时错误。
不要将这种配置用于非幂等工具。

```go
wrapped := tool.Wrap(charge, tool.Retry(tool.RetryPolicy{
    Attempts:    3,
    ShouldRetry: func(err error) bool { return errors.Is(err, errTransient) },
}))
```

只有已知失败无害，或目标提供幂等性/状态确认能力时，重试才是安全的。
对于非幂等效果，应在重试前查询权威状态：

```go
value, err := charge.Invoke(ctx, args)
if err != nil {
    applied, statusErr := charge.Status(ctx, args)
    if statusErr != nil {
        return nil, statusErr
    }
    if applied {
        return "charged", nil
    }
    return charge.Invoke(ctx, args)
}
```

参见[重试安全配方](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/recipes/retry-go)。
该配方演示重复效果风险及基于状态确认的替代方案；它不提供 Core 效果账本或
恰好一次保证。

## 事件 Sink 与证据失败 {#event-sinks-and-evidence-failures}

`pkg/event` 支持过滤、扇出和发布器适配。失败的 Sink 不会被静默视为持久证据。

```go
sink := event.MultiSink{
    requiredAuditSink,
    event.FilterSink{
        Sink:      event.PublisherSink{Publisher: publisher},
        Predicate: func(e event.Event) bool { return e.Type == "run.completed" },
    },
}
```

`MultiSink` 遇到首个失败即停止，因此应将必需的 Sink 放在前面。
`FilterSink` 限制哪些事件可到达被包装的 Sink；`PublisherSink` 适配应用发布器。
工具调用前发生的 Sink 失败会阻止调用；`run.failed` 的 Sink 失败不会掩盖原始错误。
参见[事件 Sink 配方](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/recipes/event-sinks-go)。
该配方不证明持久确认、存储或生产遥测能力。
