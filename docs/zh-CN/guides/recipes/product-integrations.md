# 产品集成

可选的 AxisVela 产品与协议集成配方。

本页片段面向 Go 2.15+ 源码及其受治理默认行为；较早的固定版本包有所不同。
`applicationPolicy` 是宿主提供的 `policy.Hook`。除非明确展示，否则示例不包含工具，
仅使用模型的 Agent 装配显式设置 `ToolScopeNone`。这些是装配片段，不是独立程序；
完整示例参见[可运行的生态 SDK 示例](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/ecosystem-sdk)
及下方的配方路径链接。

## 工作区会话契约（评估） {#workspace-session-contract-evaluation}

`adapters/workspace` 模块评估厂商中立的会话契约，尚未将其提升到 `pkg/`。
会话组合 `sandbox.Sandbox`、`vfs.Backend`、文件传输和生命周期方法；
`Pauser` 与 `Snapshotter` 是通过类型断言发现的可选能力。

```go
provider := fake.NewProvider()
if err := conformance.CheckProvider(ctx, provider, conformance.Case{
    Command:            []string{"echo", "ok"},
    WantStdoutContains: "echo ok",
    Path:               "nested/file.txt",
    Content:            []byte("conformance"),
}); err != nil {
    return err
}
```

共享一致性套件检查创建、文件传输、VFS 操作、命令执行、附加、可选暂停/恢复、
关闭及关闭后附加的拒绝。评估用 `profile` 包还会在返回工具前验证 `state`、`local`
和 `sandbox` 运行时 Profile：state 不暴露执行能力，local 执行必须显式启用，
sandbox 的上传、下载和暂停能力需要匹配的会话。参见
[工作区会话示例](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/workspace/example)、
[运行时 Profile 实现](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/workspace/profile)
与[工作区/会话评估](../../reference/workspace-session.md)。fake Provider 不是隔离边界，
未使用真实 Provider，该契约也不是 Core API 承诺。

## NOETIVELA {#noetivela}

NOETIVELA 是 AxisVela 的推理基础设施。将其受治理 Chat API 包装为
`model.Model` 适配器。

```go
adapter := noetivelaadapter.Adapter{
    Client: sdk.New("http://localhost:1826"),
    Policy: "legal-confidential-v2",
    ContractFunc: func(model.Request) *sdk.Contract {
        return &sdk.Contract{
            Task:     "status_lookup",
            Modality: []string{"text"},
        }
    },
}
```

该 Core 暴露文本内容，不暴露工具调用。需要工具调用时，应使用保留 tool-call
字段的自定义 HTTP 适配器。参见
[NOETIVELA SDK 示例](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/ecosystem-sdk/noetivela)。

## Mnemovela {#mnemovela}

Mnemovela 是 Agent Cognition Runtime。其 JSON-RPC 传输可支撑 `memory.Store`。

```go
transport := jsonrpc.New("http://localhost:8080")
store := mnemovelaadapter.Store{
    Client: mnemovela.New(transport),
    Branch: "main",
}

ag, err := agent.New(agent.Options{
    Policy: applicationPolicy,
    Scope:  &agent.ToolScope{Mode: agent.ToolScopeNone},
    Model:  modelAdapter,
    Memory: store,
    Recall: true,
})
```

仅提供 `memory.Store` 不会注入记录；必须显式设置 `Recall: true`。其他 Core SDK
目前不做自动召回。召回内容按不可信历史数据处理，不是 system 指令；其来源和帧标签
不能提升自身指令权限。参见
[Mnemovela Core 示例](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/ecosystem-sdk/mnemovela)。

## GNOSIVELA {#gnosivela}

GNOSIVELA grounding 映射到 `retriever.Retriever`。

```go
adapter := gnosivelaadapter.Retriever{
    Client:    gnosivela.New("http://localhost:8080"),
    Principal: "user:demo",
    Purpose:   "status_lookup",
    Budget:    1200,
}

documents, err := adapter.Retrieve(ctx, "current status", 8)
```

GNOSIVELA 尚未为该模块路径发布 `v3` semver 标签；示例模块固定 `master` 的
pseudo-version。参见
[GNOSIVELA Core 示例](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/ecosystem-sdk/gnosivela)。

## AEGIVELA 策略 {#aegivela-policy}

将 AEGIVELA 策略评估映射到 `policy.Hook`。

```go
hook := aegivelaadapter.Hook{
    Client: pepsdk.NewClient("https://aegivela.example.com", http.DefaultClient),
    Route: pepsdk.Route{
        Audience:  "agent",
        Action:    "tool:invoke",
        Scope:     []string{"tool:invoke"},
        Kind:      "tool",
        Reference: "lookup",
    },
    Input: pepsdk.AuthorizationInput{
        Mode:              pepsdk.ModeSystemAPI,
        WorkloadAssertion: "...",
    },
}
```

Hook 仅在结果精确为 `allow` 时放行，其他结果一律拒绝。`WorkloadAssertion`
应在运行时从密钥管理系统读取，不要硬编码；`Route` 值应保持静态。参见
[AEGIVELA Core 示例](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/ecosystem-sdk/aegivela)。

## LIMENORA 网关 {#limenora-gateway}

将工具名映射为受治理的出站请求，并通过 LIMENORA 网络网关发送。

```go
gateway := limenoraadapter.Gateway{
    Client: proxyEgress,
    Tools: map[string]limenoraadapter.Route{
        "lookup": {
            URL:         "https://api.example.com/status",
            Method:      "POST",
            Description: "Look up status",
        },
    },
    Ctx: sdk.AuthzContext{
        TenantID:    "acme",
        WorkspaceID: "default",
        ActorID:     "agent-1",
    },
}
```

Route 应保持静态并加入允许列表。不要从模型输出推导 `URL`、`Method` 或请求头；
出站策略由 LIMENORA 执行。参见
[LIMENORA Core 示例](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/ecosystem-sdk/limenora)。

## Harmovela 事件 {#harmovela-events}

通过 `event.Sink` 将生命周期事件发布到 Harmovela HTTP API。

```go
sink := harmovela.Sink{
    BaseURL: "http://127.0.0.1:8790/aep/api",
    Source:  "praxo-core",
}

ag, err := agent.New(agent.Options{
    Policy: applicationPolicy,
    Scope:  &agent.ToolScope{Mode: agent.ToolScopeNone},
    Model:  modelAdapter,
    Events: sink,
})
```

Sink 会发送 `spec_version`、`id`、`type`、`source`、`created_at`，以及包含
session、run 和事件数据的 payload。发送前应清除或省略密钥、凭据和 PII，或改用
强制脱敏的事件 Sink。参见
[Harmovela 适配器](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/harmovela)。

## A2A 服务端 {#a2a-server}

将 PRAXO-CORE Agent 暴露为 A2A 服务端 Executor。

```go
executor := a2aadapter.Executor{Agent: ag}
handler := a2asrv.NewHandler(executor)

mux := http.NewServeMux()
mux.Handle("/invoke", a2asrv.NewJSONRPCHandler(handler))
```

默认将 A2A `ContextID` 映射为会话 ID；可通过 `Executor.Session` 自定义映射。
[Google ADK Go 订单取消示例](https://github.com/axisvela/enterprise-autonomy/tree/main/examples/a2a-adk-order-cancellation)
使用外部 A2A consumer 通过 agent card 发现此服务端，并经 JSON-RPC 调用。它以
确定性 fixture 覆盖批准、业务拒绝、远端失败、超时、可选 bearer 认证、双进程
loopback 运行、并发 consumer、loopback TLS 终止和跨来源 card 拒绝；不代表已验证
部署远端 peer、外部 gRPC、部署 TLS/身份或部署吞吐/SLO。`enterprise-autonomy`
仓库还提供
[直连](https://github.com/axisvela/enterprise-autonomy/tree/main/examples/a2a-agent-iam/direct)
和 [LIMENORA 前置](https://github.com/axisvela/enterprise-autonomy/tree/main/examples/a2a-agent-iam/limenora)
的 Agent IAM 合同示例，组合 NOMIVELA、EIDOVELA、AEGIVELA、Google ADK 与
PRAXO-CORE。参见
[A2A 适配器](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/a2a)。

另见[本地 IAM 运行记录](https://github.com/axisvela/enterprise-autonomy/blob/f6297d0/examples/a2a-agent-iam-local/RUN-RECORD.md#v2-verification-update)：
已验证真实本地 IAM 服务参与的 Google ADK 直连 PRAXO-CORE A2A 调用
（`system_api`），以及独立的 AEGIVELA `serviceAgentApi` v2 `allow` 决策
（policy `v1`，后端修复提交 `3ceb44c`）。后续重新生成 protobuf 描述符（`c14b781`）后，
identity 初始化 panic 已解除；后端无缓存全量测试、vet 和 build 均通过。
未配置测试数据库时，数据库相关测试仍可能跳过。
这不代表完整 v2 A2A、实例租约校验或真实 LIMENORA 反向入口已验证；
未修改框架公开 API 或适配器版本。

## RHEOVELA 工作流 {#rheovela-workflow}

将 Agent 会话映射为 RHEOVELA 工作流实例。RHEOVELA 拥有图与子图执行；
PRAXO-CORE 提供 Agent 节点/会话边界。

```go
runner := rheovelaadapter.Runner{
    Client:    rheovela.NewClient("http://127.0.0.1:8080"),
    Workflow:  "agent",
    ProjectID: "proj",
    Actor:     "agent-1",
}

instance, err := runner.Start(ctx, session)
err = runner.Step(ctx, instance.InstanceID, "advance", "review")
audit, err := runner.Audit(ctx, instance.InstanceID)
```

参见
[RHEOVELA Core 示例](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/ecosystem-sdk/rheovela)。
