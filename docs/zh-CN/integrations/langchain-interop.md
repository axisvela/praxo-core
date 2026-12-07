# LangChain 与 LangGraph 互操作

**状态：** 实验性示例；未验证具体 LangChain 或 LangGraph 版本。本页定义边界与第一条
有界接缝。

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
把 LangChain 风格 chat 可调用对象适配到 Python `Model` 协议。适配器把消息与工具规格映射为
文档化 payload，再把 message-like 响应映射回来。Core 仍然授权并执行每次工具调用。

该示例使用鸭子类型并离线测试，不导入 LangChain，因此不声称兼容某个具体版本。

### 提议模式：Core 作为图节点

应用可以在一个 LangGraph 节点中调用完整的 Core 运行。这样每次运行保留一个 Core 执行边界，
但外围图状态、扇出、重试和副作用仍由应用负责。该模式仅设计，无实现或证据。

### 不支持

- 自动把 Core 策略镜像到任意 LangChain 工具。
- 把 LangGraph checkpointer 当作 Core Checkpoint。
- 在两个编排层之间声称 exactly-once 效果。
- 用图替换 Core 循环，却继续保留 Core 治理声明。

## 证据与提升条件

当前证据仅限示例的确定性测试：payload 转换、同步与异步响应、受治理只读工具往返、禁止工具
零效果拒绝。未验证真实 Provider、真实 LangChain 包、Streaming、检索、图或 Checkpoint 集成。

提升为受支持适配器需要固定依赖与版本、已发布或外部消费者、工具与消息映射一致性测试、
Streaming 行为、取消、错误分类，以及隔离的打包消费者检查。在此之前，声明保持为“示例”，
并留在 Core 公共 API 之外。

受支持适配器见[适配器目录](index.md)，声明层级见[状态报告架构](../contributing/status-reporting.md)。
