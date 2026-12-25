# 受治理默认值迁移

**状态：** 生效源码契约，2026-12-25。`0.3.0` 引入的受治理默认值在当前 active
`SPEC_VERSION` `0.4.0` 中继续生效；已发布包可能仍实现旧契约。升级前请固定版本。参见
[执行契约 0.4.0](../../reference/contract-0-4.md)、[执行契约演进](../../reference/contract-evolution.md)
与[执行错误](../../reference/execution-errors.md)。

迁移有两种形态：默认受治理，以及一个保留旧宽松行为的显式逃生口。逃生口是临时
迁移手段，不是目标设计。

## 0.4.0 新增内容

- **GOV4：** 公开 Agent 路径验证最终工具目标/参数、审批快照不可变、显式 HITL 编辑
  重新授权与历史一致性；策略后端异常 fail-closed 且 0 效果。本分支有 19 个实现绑定
  契约 `0.4.0`：原有十个加上 Dart、Elixir、Perl、R、Erlang、Julia、PowerShell、
  MATLAB 与 Octave（MATLAB 在 GNU Octave 11.3.0 下验证）。
- **CONFIG4 / MCP4：** 声明式可移植配置在声明范围内 active，17 个声明方（15 个公开
  release claim；Go/Python 为第一方内部 host claim；TypeScript/Java 为 `notClaimedBy`）。
  legacy `0.3.0` loader 仍只接受 `0.3.0` 并拒绝 `0.4.0` 文档；present optional MCP
  binding 不匹配即使 optional 也拒绝；嵌套非有限数拒绝；扩展激活等待 preflight。
- **DELEG4：** 显式受控委派 manager 执行继承策略、收窄冻结范围、共享
  `childRuns`/`modelCalls`/`toolCalls` 预算、不可改深度与取消不退还已开始工作。
  它与通用 `SubagentManager` 分开，后者不会自动获得受控委派。
- **分发：** 本分支列出的 21 个目标实现具备暂存源码版本；暂存源码标签未创建未推送，
  注册表仍为已记录发布版本。其余实现仍在 `0.3.0`，等待可执行验收条件。

## Go

- `agent.New` 默认受治理：未设置 `AllowNoPolicy` 时要求 Policy，并要求显式
  `Scope *agent.ToolScope`。
- `agent.NewLegacy` 保留旧的宽松行为。
- `ToolScopeAllRegistered` 在组装时快照名称；`ToolScopeNone` 暴露零工具；
  `ToolScopeNamed` 必须引用已注册工具。
- 运行入口拒绝直接构造的 `agent.Agent`。
- `internal/governance.ClassifyError` 是内部参考分类器，不是公开 API。
- `agent.ErrPolicyDenied` 标识 Policy 拒绝决定；`agent.ClassifyError` 将其归类为
  `AGENT_POLICY_DENIED`。

### Skill 信任（Go 源码，已于 `2.23.0` 范围发布）

- provider `Skills` 默认不受信。未批准 Skill 以 `praxo.skill-data/v1` 来源标签的
  user 数据进入消息（`trust: untrusted`、source `skills-provider`、id/name），绝不进入
  system 指令。
- `agent.SkillTrust.Approvals` 以 `Name + Principal + Source + agent.SkillDigest(skill)`
  绑定精确 Skill 内容（对以长度前缀编码的 UTF-8 Name/Description/Content 做 SHA-256）；
  只有匹配且非空的绑定才进入 system 区块。
- `LegacyPromoteUnapproved: true` 是旧 system 提升行为的显式迁移开关；它不改变工具
  范围、Policy 或审批。
- 批准条目在每次运行时快照；移除 `Agent.SkillTrust` 中的批准会作用于下一次运行。
  其他 Framework Implementation 在完成映射前保持各自现有 Skill 路径。

## Python

- 除非 `legacy=True`，`AgentOptions` 默认受治理。
- `scope=ToolScope(ToolScopeMode.NONE | NAMED | ALL_REGISTERED)` 与
  `allow_no_policy=True` 选择范围与独立的 Policy 退出项。
- `praxo.classify_error` / `ErrorClass` 对类型化异常分类。

## TypeScript

- 除非 `legacy: true`，`AgentOptions` 默认受治理。
- `scope: { mode: "none" | "named" | "all-registered", names }` 与
  `allowNoPolicy` 选择范围与 Policy 退出项。
- `classifyError` / `ErrorClass` 对已知编码与边界降级分类。

## Rust

- `AgentOptions::new` 默认受治理；`AgentOptions::legacy(model)` 保留旧行为。
- `ToolScope { mode, names }` 与 `allow_no_policy` 选择范围与 Policy 退出项。
- `classify_error` / `ErrorClass` 对清单编码与边界分类。

## Java

- `AgentOptions` 默认受治理；`AgentOptions.legacy(model)` 保留旧行为。
- `ToolScope.none()`、`ToolScope.named(...)` 或 `ToolScope.allRegistered()` 与
  `allowNoPolicy` 选择范围与 Policy 退出项。
- `ErrorClassifier.classify` / `ErrorClass` 对已知编码与边界分类。

## C#

- `AgentOptions` 默认受治理；`AgentOptions.Legacy(model)` 保留旧行为。
- `ToolScope.None()`、`ToolScope.Named(...)` 或 `ToolScope.AllRegistered()` 与
  `AllowNoPolicy` 选择范围与 Policy 退出项。
- `ErrorClassifier.classify` / `ErrorClass` 对已知编码与边界分类。

## 规则

- 设置 Policy 退出项后，已配置的 Policy 仍会被调用；退出项只允许缺省。
- `none` 表示零工具；`named` 要求已注册工具；`all-registered` 在组装时快照。
- 不要同时使用旧 `AllowedTools` / `allowed_tools` 与新范围。
- 直接构造与 legacy 构造器是迁移逃生口，不是目标设计。
- 错误分类保留身份，不声称各 SDK 原生异常行为一致。
