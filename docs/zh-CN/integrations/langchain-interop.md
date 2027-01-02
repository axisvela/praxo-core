# LangChain 与 LangGraph 互操作

**状态：** 实验性示例；已在离线测试中验证固定 `langchain-core` `1.9.2` 消息/模型类与
`langgraph` `1.2.25` 节点编排。未验证真实 Provider、真实模型端点或已部署图。本页定义边界。

2027-01-01 核对源码：示例安装依赖仍固定 `praxo-core==0.14.0`；
文档中的 `PYTHONPATH=language/python` 测试命令使用 checkout 源码。
两者均不等于当前公开包 `0.29.0` 的隔离验收；固定版本离线证据也不覆盖任意
LangChain/LangGraph 新版本。

PRAXO-CORE（praxo-core、praxocore）与 LangChain 属于不同层次。Core 负责受治理的 Agent
运行：工具授权、范围、取消、Checkpoint 与事件。LangChain 风格库提供模型访问、提示词、
检索和可选的图编排。只有双方各自保留职责时，组合才有价值。

## 职责边界

| 关注点 | 负责方 |
| --- | --- |
| 模型推理 | LangChain 风格模型或委托的 Provider |
| 提示词模板与检索 | 外部应用或框架 |
| 工具授权与拒绝 | PRAXO-CORE `policy.Hook` |
| 工具执行与范围 | PRAXO-CORE registry 与运行 |
| 重试、取消、终态 | PRAXO-CORE |
| Core 运行外的多步图 | 外部框架，独立边界 |

不要让两个 Agent 循环操作同一个工具效果。外部图调用 Core 工具时必须经过 Core 策略边界；
也不能因为一个节点调用了 Core，就把整个 LangGraph 运行描述为受治理。

## 模式

### 已实现示例：Chat Model 接缝

[LangChain 互操作示例](https://github.com/axisvela/praxo-core/tree/main/language/python/examples/langchain-interop)
提供两个适配器。`LangChainModel` 使用固定 `langchain-core` `1.9.2` 消息与 `BaseChatModel`，
在存在工具时绑定工具规格，并把 `AIMessage` 响应映射回来。`LangChainChatAdapter` 保留为
无依赖的鸭子类型接缝，供自定义 shim 使用。Core 仍然授权并执行每次工具调用。

离线测试使用真实 `AIMessage`/`HumanMessage`/`SystemMessage`/`ToolMessage` 类、工具绑定和
受治理往返。未使用真实 Provider 或模型端点。

### 已实现示例：Core 作为图节点

[LangGraph 节点示例](https://github.com/axisvela/praxo-core/tree/main/language/python/examples/langgraph-node)
在固定 `langgraph` `1.2.25` 中从一个 LangGraph 节点调用完整 Core 运行。图负责状态与节点顺序；
Core 节点负责工具授权、范围、执行与拒绝；独立宿主节点批准草案。这样每次运行保留一个
Core 执行边界，但外围图状态、扇出、重试和副作用仍由应用负责。

离线测试覆盖图流程与禁止工具零效果拒绝。未验证已部署图、LangGraph checkpointer 或
Streaming 运行。

### 不支持

- 自动把 Core 策略镜像到任意 LangChain 工具。
- 把 LangGraph checkpointer 当作 Core Checkpoint。
- 在两个编排层之间声称 exactly-once 效果。
- 用图替换 Core 循环，却继续保留 Core 治理声明。

## 证据与提升条件

当前证据仅限确定性测试：固定 `langchain-core` `1.9.2` 的消息转换、工具绑定、同步/异步响应、
受治理只读往返、禁止工具零效果拒绝；以及固定 `langgraph` `1.2.25` 的节点流程，宿主审阅在
Core 之外完成。未验证真实 Provider、Streaming、检索、已部署图、checkpointer 或 Checkpoint 集成。

提升为受支持适配器需要固定依赖与版本、已发布或外部消费者、工具与消息映射一致性测试、
Streaming 行为、取消、错误分类，以及隔离的打包消费者检查。在此之前，声明保持为“示例”，
并留在 Core 公共 API 之外。

受支持适配器见[适配器目录](index.md)，声明层级见[状态报告架构](../contributing/status-reporting.md)。
