# 何时使用 PRAXO-CORE

PRAXO-CORE（praxo-core、praxocore）是可嵌入、MIT 许可的 Agent 框架。
当你希望给应用加入模型推理和受控工具执行，而不想自行实现 Agent 循环时，就可以使用。
按语言选择 Framework Implementation（框架实现）；Go 是参考实现，不是其他原生实现的必需运行时。

## 适合直接采用

| 你的任务 | 为什么适合 | 起点 |
| --- | --- | --- |
| 本地助手或第一个 Agent 原型 | 从模型、小工具集和显式策略开始，无需独立 Agent 平台 | [快速开始](quickstart.md) |
| 给既有 Web 服务加入 Agent | 复用应用服务、认证和持久化作为工具边界 | [参考应用总目录](reference-applications.md) |
| 起草工单处置、内容更新或维护建议 | Agent 准备工作，工具与审批控制实际可执行的操作 | [Web 与业务应用](reference-applications.md#web-and-business-applications) |
| 知识助手或结构化报告 | 将检索/工具、模型输出、校验与事件追踪组合 | [示例目录](examples.md)、[结构化输出](../guides/structured-output-tutorial.md) |
| 给原生、科学计算或遗留应用加入 AI | 计算与领域工具留在现有运行时，无需迁移整个应用 | [框架实现](../languages/index.md)、[原生与科学应用](reference-applications.md#native-scientific-and-existing-hosts) |
| 接入不同服务的模型与工具 | 提供商中立契约与可选适配器让宿主自主选择集成 | [适配器目录](../integrations/index.md) |
| 构建可复用的产品底座 | MIT 许可和显式执行边界支持应用自有部署与领域逻辑 | [采用指南](adoption.md) |

不必使用全部功能。只读助手可以只有一个模型和一个工具；按需要再增加流式、检索、委派
或持久化。所需能力与包版本以选定的[框架实现](../languages/index.md)为准。

## 也可以组合使用

需要更大的系统，并不意味着不能使用本框架：

| 已有系统 | PRAXO-CORE 可以放在哪里 | 外部系统继续负责什么 |
| --- | --- | --- |
| 工作流或图引擎 | 在某个步骤中执行有界 Agent 任务 | 图状态、调度与工作流恢复 |
| 搜索、向量库或记忆服务 | 通过业务工具/检索适配器查询 | 索引、数据生命周期与服务运营 |
| MCP server 或业务 API | 将选定操作暴露为策略控制工具 | 远程服务运营与业务授权 |
| 沙箱/工作区 provider | 通过已有适配器或宿主绑定连接隔离执行 | 隔离基础设施与部署控制 |
| Web 应用或内部平台 | 在既有路由和服务后嵌入 Agent | 用户界面、身份、领域数据与运维 |

边界很直接：框架控制自己的执行路径，外部系统保留自己的权限和行为。见
[集成指南](../guides/integration.md)与[何时从其他方案开始](when-not-to-use.md)。

## 小步开始，按风险加固

首次运行选择确定性 Starter，注册一个低风险工具，验证一次允许和一次拒绝即可。
不需要先建设向量库、沙箱集群、审批服务或分布式恢复系统。

面向真实用户或敏感效果时，再补齐任务所需的身份、审批、持久化与运行控制。
[应用嵌入清单](../guides/application-integration-checklist.md)帮助按需选择，
并不要求每个项目实现所有平台功能。

## 下一步

- [快速开始](quickstart.md)：运行第一个 Agent。
- [参考应用总目录](reference-applications.md)：查看应用形态的源码路径和实际范围。
- [框架对比](../project/evaluation/comparison.md#compare-within-your-language)：在自己的语言生态内比较。
- [何时不应选择](when-not-to-use.md)：主要需求不在这里时，选择其他起点。
