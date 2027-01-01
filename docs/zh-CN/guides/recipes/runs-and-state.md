# 运行与状态

上下文、检查点、结构化输出、取消与运行范围状态。

本页片段面向 Go 2.15+ 源码及其受治理默认行为；较早的固定版本包有所不同。
`applicationPolicy` 是宿主提供的 `policy.Hook`。除非明确展示，否则示例不包含工具，
仅使用模型的 Agent 装配显式设置 `ToolScopeNone`。这些是装配片段，不是独立程序；
完整示例参见下方链接的可运行配方路径。

## 上下文预算与压缩 {#context-budgets-and-compaction}

`pkg/agent/context` 提供确定性预算处理和可选的模型摘要器。第一条 System 消息会被保留；
如果它无法放入预算，压缩将失败，而不是静默丢弃必须遵循的指令。

```go
budget := agentcontext.ContextBudget{MaxTokens: 12000, KeepRecent: 6}
compacted, ok := budget.Compact(messages)
if !ok {
    return agentcontext.ErrContextBudget
}
```

`ModelSummarizer` 在确定性处理之前，用摘要替换较早的消息；摘要模型失败时回退到确定性
压缩，而不是中止运行。参见
[上下文预算配方](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/recipes/context-budget-go)。
该配方不提供通用提示词注入过滤器，也不证明来源真实性。

## 持久化 Checkpoint 存储 {#durable-checkpoint-store}

`pkg/checkpoint` 定义存储契约；持久化存储由应用负责。文件型教学存储可以先写临时文件，
再调用 `Sync` 和 `Rename`，避免暴露部分写入的内容：

```go
store, err := OpenFileStore(checkpointDir)
if err != nil {
    return err
}
if err := store.Save(ctx, &checkpoint.Checkpoint{
    ID: checkpointID, SessionID: sessionID, RunID: runID, Status: "completed",
}); err != nil {
    return err
}
```

该配方还会忽略残留 `.tmp` 文件，在重新打开后加载数据，并支持租户范围内的加载。参见
[Checkpoint 存储配方](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/recipes/checkpoint-store-go)。
Checkpoint 是恢复线索，不是事务，也不证明外部效果已提交；并发写入控制、保留策略、
加密和租户授权仍由应用负责。

## 结构化输出与工具 Schema {#structured-output-and-tool-schema}

`pkg/tool/jsonschema` 为模型输出和工具参数验证一个刻意限定的小型 JSON Schema 子集。
即使 Provider 支持 `ResponseFormat`，也应保留应用侧验证。

```go
schema, err := jsonschema.FromJSON(schemaJSON)
if err != nil {
    return err
}
if errors := schema.Validate(value); len(errors) != 0 {
    return fmt.Errorf("invalid structured output: %+v", errors)
}
```

同一 Schema 可通过 `model.ResponseFormat` 传递，并用于在工具调用前拒绝无效参数。
不支持的关键字（例如 `$ref`、组合、`additionalProperties` 和 `format`）会被忽略；
需要这些能力时应使用完整的 JSON Schema 库。参见
[结构化输出配方](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/recipes/structured-output-go)。
该配方不证明 Provider 遵守 `ResponseFormat`。

## VFS 与路径隔离 {#vfs-and-path-containment}

`pkg/vfs/localfs` 将虚拟路径限制在根目录内，并在 `policy.PathChecker` 授权后使用
`os.Root` 执行实际文件操作。`policy.PathChecker` 默认拒绝，并在比较路径前解析符号链接。

```go
backend, err := localfs.New(workspaceRoot)
if err != nil {
    return err
}
if err := backend.Write(ctx, "notes/a.txt", data); err != nil {
    return err
}
```

路径遍历、含 NUL 字节的路径、删除根目录和逃逸根目录的符号链接都会被拒绝。
只读授权会拒绝写入。参见
[VFS 隔离配方](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/recipes/vfs-containment-go)。
这些是本地主机控制，不是容器/VM 隔离或部署级隔离；独立审查及操作系统/网络隔离仍在其范围之外。

## Provider 回退 {#provider-fallback}

回退模型包装器可在主 Provider 失败时尝试备用 Provider，同时不掩盖调用方取消。

```go
type FallbackModel struct {
    Primary        model.Model
    Secondary      model.Model
    ShouldFallback func(error) bool
}

func (m FallbackModel) Generate(ctx context.Context, req model.Request) (model.Response, error) {
    response, err := m.Primary.Generate(ctx, req)
    if err == nil {
        return response, nil
    }
    if ctxErr := ctx.Err(); ctxErr != nil {
        return model.Response{}, ctxErr
    }
    if m.ShouldFallback != nil && !m.ShouldFallback(err) {
        return model.Response{}, err
    }
    return m.Secondary.Generate(ctx, req)
}
```

使用显式的 `ShouldFallback` 判定函数，避免将不可重试请求发送给第二个 Provider。参见
[Provider 回退配方](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/recipes/provider-fallback-go)。
Provider 凭据、超时、重试预算和 SLA 证据仍由应用或网关负责。

## 插件生命周期 {#plugin-lifecycle}

`pkg/plugin.Lifecycle` 是受保护的单实例状态机。只有 ACTIVE 接受调用，其他状态均失败关闭。

```go
lifecycle := plugin.NewLifecycle()
for _, next := range []plugin.State{
    plugin.StateValidated, plugin.StateLoaded, plugin.StateActive,
} {
    if err := lifecycle.Transit(next); err != nil {
        return err
    }
}
if err := lifecycle.Acquire(); err != nil {
    return err
}
defer lifecycle.Release()
```

Drain 在有界上下文内等待在途调用，Revoke 将 ACTIVE 转为 UNLOADED，Quarantine 是终态。
参见[插件生命周期配方](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/recipes/plugin-lifecycle-go)
和[插件信任](../../security/plugin-trust.md)。该配方是契约演练，不是进程/WASM 隔离或 Manifest 信任证据。

## 委派子 Agent {#delegated-subagents}

`pkg/agent/governeddelegation` 通过受治理根节点启动异步子任务，跟踪排队、运行和终态，
并强制策略继承、范围收窄、共享预算与深度限制。旧版 `pkg/agent/delegation.SubagentManager`
已于 2026-12-30 依据命名兼容例外移除。

```go
root, err := governeddelegation.New(ctx, model, tools, []string{"read"}, []string{"read"}, policyHook, governeddelegation.Limits{
    ChildRuns: 2, ModelCalls: 4, ToolCalls: 1, MaxDepth: 1,
})
manager, err := governeddelegation.NewManager(root, 1, 2)
handle, err := manager.Launch(manager.Root(), "inspect the issue", []string{"read"}, nil)
if err != nil {
    return err
}
finished, err := manager.Wait(ctx, handle)
```

取消是请求，只有 runner 退出后才进入终态；有进入中的工作时 `Close` 受调用方上下文约束。
参见[多 Agent 配方](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/recipes/multi-agent-go)
和[多 Agent 指南](../multi-agent.md)。该管理器提供本地任务协调，不是持久远程 Worker 或跨进程恢复服务。

## 流式输出 {#streaming}

配置 `OnDelta` 且模型实现 `model.StreamingModel` 时，Agent 调用 `GenerateStream`，
并在文本片段到达时转发。最终响应仍包含完整内容和所有工具调用。

```go
ag, err := agent.New(agent.Options{
    Policy:   applicationPolicy,
    Scope:    &agent.ToolScope{Mode: agent.ToolScopeNone},
    Model:    streamingModel,
    MaxSteps: 4,
    OnDelta:  func(delta string) { fmt.Fprint(w, delta) },
    OnStream: func(part agent.StreamPart) error {
        // typed projections: values, updates, messages, tasks, debug, checkpoint
        return nil
    },
})
```

流式错误会从运行中返回，取消会停止后续 Delta。参见
[流式输出配方](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/recipes/streaming-go)。
Provider 特有的工具调用 Delta 聚合和生产遥测仍由适配器或网关负责。
