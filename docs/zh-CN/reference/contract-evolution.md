# 执行契约演进

**状态：** 下一版目标架构提案，2026-12-04。当前生效契约仍是
`SPEC_VERSION 0.2.0`。本文不会立即改变 Go v2 默认值、发布 SDK，或证明生产就绪。

## 设计决策

PRAXO-CORE（praxo-core、praxocore）先收敛执行语义，再冻结各 SDK 的稳定 API。
目标为默认治理、独立且显式的退出选项、稳定错误分类以及逐实现的稳定性验收。
Go 保留参考实现地位，但共享行为由规范定义，不能由实现中的偶然行为决定。

参见[执行错误设计](execution-errors.md)、[SDK 稳定性验收](../contributing/sdk-stability.md)
和[候选要求](https://github.com/axisvela/praxo-core/blob/main/spec/proposals/execution-contract.md)。
候选要求不代表当前全部 SDK 已经支持。

## 架构

```text
应用配置
  -> 规范化显式治理选择
  -> 校验能力与 Policy
  -> 固定有效工具范围
  -> 运行入口再次校验
  -> 流式与非流式共用模型中间件边界
  -> 准备工具批次：提议、中间件、HITL、最终授权
  -> 将最终调用写入对话历史
  -> 有界执行批次
  -> 观察全部已启动调用的结果，保留主错误
  -> 单次收尾，统一错误返回、事件与监控分类
```

核心负责执行不变量；应用负责身份、授权决策、凭据、存储、副作用核验和幂等；
适配器负责供应商协议转换。监控使用统一分类，不解析错误消息推断错误类型。

## 默认治理

工具范围必须区分未配置与显式空集合。语言零值无法表达时，使用范围对象或类型标识，
不要求所有语言依赖 null 与空数组的差别。

| 输入 | 目标行为 |
| --- | --- |
| 缺少 Policy | 在模型或工具访问前拒绝 |
| 显式允许无 Policy | 仅跳过 Policy，不关闭其他检查 |
| 未配置工具范围 | 在模型或工具访问前拒绝 |
| 显式空工具范围 | 禁止全部工具，支持纯模型运行 |
| 指定工具名称 | 只展示和执行指定工具 |
| 显式允许全部已注册工具 | 组装时快照，后续注册不能自动扩大权限 |

空值不是退出治理的意图。允许全部工具不跳过 Policy；允许无 Policy 不关闭工具范围。
两者均不关闭参数校验、HITL、取消和宿主隔离。已配置 Policy 的拒绝必须失败关闭。
框架只能保证授权链存在，不能保证应用 Policy 正确或工具内部资源权限正确。

运行入口也必须校验，防止直接构造或修改公开字段绕过工厂。每次运行的有效配置固定；
变更需要新组装或新运行，回调不能异步修改保留的配置。
诊断不能为了记录治理模式而导出 Policy、凭据、原始参数或身份声明。

### 候选范围与退出治理形状

本小节为上文表格给出具体形态，属 E6 评审的候选设计，不是已生效契约，名称可能调整。

| 关注点 | 候选表示 | 默认 |
| --- | --- | --- |
| Policy 要求 | 必需，除非显式退出 | 必需 |
| Policy 退出 | 显式 `allow-no-policy` 标志 | 关闭 |
| 工具范围 | scope 对象：`unspecified`、`none`、`named`、`all-registered` | `unspecified` |

- `unspecified` 范围与缺少 Policy 在模型或工具访问前拒绝；这是错误，不是跳过检查。
- `none` 合法，暴露零工具；纯模型运行仍有效。
- `all-registered` 在组装时快照名称；后续注册不能扩大。
- 不再提供独立范围退出开关：选择 `all-registered` 本身已是显式配置。
- 退出项相互独立。允许无 Policy 不扩大工具范围；允许全部已注册工具不跳过 Policy、
  参数校验、HITL、取消或宿主隔离。
- 运行入口重新校验冻结的有效配置。直接构造或零值实例不能绕过必需控制。
- 诊断只报告所选模式，不导出 Policy 内容、凭据、参数或身份声明。

候选 Go 形态：

```go
type ToolScopeMode int

const (
    ToolScopeUnspecified ToolScopeMode = iota
    ToolScopeNone
    ToolScopeNamed
    ToolScopeAllRegistered
)

type ToolScope struct {
    Mode  ToolScopeMode
    Names []string
}
```

`Options` 将携带 `Scope *ToolScope` 与 `AllowNoPolicy bool`。
`agent.New` 校验并冻结，`Run` 重新校验冻结值。
`Scope` 为 nil 表示 `unspecified`，绝不表示“全部”。

配置解析原型位于 `internal/governance`，私有字段与防御性复制的访问器保护解析后的名称集合。
`PolicyPresent` 是合成测试输入，不证明真实 Agent 持有或执行 Policy。
该原型不实现运行入口校验或运行时授权，不能作为 GOV-04 验收。

Go 已把目标接入默认构造器：`agent.New` 在未设置 `AllowNoPolicy` 时要求 Policy，
要求显式 `ToolScope`，组装时快照 `AllRegistered` 名称，并同时过滤展示与可执行
工具；命名范围必须引用已注册工具。`agent.NewLegacy` 保留旧的宽松默认供迁移。
运行入口拒绝直接构造 Agent 仍待完成。

Python 现在同样是默认治理：除非设置 `legacy=True`，`AgentOptions` 采用受治理模式。
`ToolScope` 选择 `none`/`named`/`all-registered`，`allow_no_policy` 是独立的 Policy
退出项。

TypeScript 现在同样是默认治理：除非设置 `legacy: true`，`AgentOptions` 采用受治理
模式。`scope` 选择 `none`/`named`/`all-registered`，`allowNoPolicy` 是独立的 Policy
退出项。

Rust 现在同样是默认治理：`AgentOptions::new` 采用受治理模式，
`AgentOptions::legacy` 保留旧的宽松行为。`ToolScope` 选择
`none`/`named`/`all-registered`，`allow_no_policy` 是 Policy 退出项。

Java 现在同样是默认治理：除非使用 `AgentOptions.legacy(model)`，
`AgentOptions` 采用受治理模式。`ToolScope` 选择
`none`/`named`/`all-registered`，`allowNoPolicy` 是 Policy 退出项。

### 依赖绑定与迁移

目标 Agent 从实际依赖判断 Policy 是否存在，不接受调用者提供的布尔证明。
`AllowNoPolicy` 只允许缺省；已配置 Policy 仍必须执行，拒绝或错误均阻止执行。
纯模型应用可显式选择 `none` 并允许无 Policy，无需提供空壳授权器。

组装时将获准名称绑定到已注册工具实例，后续同名替换不得静默改变执行目标。
新增注册或重新绑定需要新组装。内部原型以 `Effective.Bind(registered)` 返回
`RunScope` 表示该步骤；绑定会拒绝已不存在的注册名称，`RunScope.Allows` 只授权
已绑定名称。冻结只复制框架配置并保留依赖引用，不能冻结
应用自己维护的 Policy 内部状态，也不提供操作系统隔离。回调修改不能扩大本次运行范围。

迁移期同时使用旧 `AllowedTools` 和新 `Scope` 应拒绝，不静默求交集、合并或择优。
显式旧 `RequirePolicy=true` 与 `AllowNoPolicy=true` 冲突；启用
`RequireToolScope` 不得把 `none` 误判为未配置。Go 旧布尔字段无法区分未指定和
显式 false，因此 false 不能成为新的退出项。激活后，旧空 `AllowedTools` 不再表示
全部工具，调用者必须选择显式范围。激活前需版本化迁移指南与未修改消费者测试，
不能长期保留宽松回退。内部原型以 `ValidateMigration` 编码这些冲突检查。

## 执行不变量

原始模型提议可以由应用保留用于审计。后续模型看到的历史必须记录最终有效工具名称、
ID 和参数，并与工具结果配对。人工编辑不意味着审批后还能再次修改。
任何工具启动前完成整个批次的最终授权。

流式和非流式具有相同的模型中间件顺序。各语言可使用不同并发机制，但有界执行、
结果顺序与结果观察遵守相同的已声明行为。

批次启动后，即使前面的结果回调失败，也观察所有已启动结果。保留首个主错误，
后续清理错误不能覆盖它。取消不回滚外部副作用，也不能强制终止任意进程内回调。
取消与终态提交必须有明确的原子先后关系，完成终态不能事后改成取消。

完成事件发送不构成多 sink 原子事务。开始发送完成后，某个 sink 失败不能自动转换为
相反的无条件运行终态；投递失败与执行结果应分开表达。这是目标要求，不是当前
所有 SDK 已统一的声明。

## 规范边界

规范分为共享执行语义、版本化数据协议、条件能力契约。所有 Core 满足基础契约；
声明支持某个可选能力时，必须满足其完整要求。能力不是安全等级，不能豁免基础治理。

源 API 保持语言习惯。本地扩展应使用命名空间，不冒充共享一致性能力。
共享能力需要参考实现、负向用例及受影响 SDK 的验证证据。
Go 测试用于验证规范，不能替代规范裁决。

历史续接、checkpoint 序列化与持久执行是独立能力。本提案不增加持久步骤恢复、
副作用账本、分布式事务、exactly-once 或自动重试许可。

## 兼容性 {#compatibility}

项目所有者于 2026-12-04 明确选择 Go 保留 v2，其他独立 SDK 准备进入 1.0。
Go 默认治理迁移属于有限的、有意的行为兼容性例外，不宣称向后兼容。
必须指定 v2 minor 版本，提供迁移说明、显式退出选项和候选消费者验证。
激活前保留当前默认值；该例外不授权无关源 API、wire 或生命周期破坏。

独立 0.x SDK 在 1.0 前通过 minor 和迁移说明完成破坏性变更。
其他稳定版本仍遵守 major 升版或显式兼容路径要求。
共享 wire 增字段也必须审查未知字段/错误码处理，不自动视为兼容。

spec 和软件包版本独立。例如未来 Go v2 与 Python 1.0 可以实现同一个 spec 版本。
每个发行版必须绑定确切 spec 版本和能力范围，不能因为提高包版本就宣称支持新契约，
也不能追溯修改旧制品的绑定。本提案不会立即修改 `SPEC_VERSION` 或发行版本。

## 验收

覆盖缺失控制时零副作用、独立退出、空工具范围、组装后注册、直接运行入口、
最终调用与历史、流式中间件、部分失败、取消竞争、原始原因保留与监控脱敏。
候选要求 ID 关联测试、实现、提交、运行时、最终制品和结果；未验证必须记录待完成。
