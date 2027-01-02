# 受治理默认值迁移

**状态：** 生效源码契约，2026-12-25。`0.3.0` 引入的受治理默认值在当前 active
`SPEC_VERSION` `0.5.0` 中继续生效（保留 `0.3.0`/`0.4.0` 治理语义）；已发布包可能仍实现旧契约。升级前请固定版本。参见
[执行契约 0.4.0](../../reference/contract-0-4.md)、[执行契约演进](../../reference/contract-evolution.md)
与[执行错误](../../reference/execution-errors.md)。

迁移有两种形态：默认受治理，以及一个保留旧宽松行为的显式逃生口。逃生口是临时
迁移手段，不是目标设计。

## 0.4.0 新增内容

- **GOV4：** 公开 Agent 路径验证最终工具目标/参数、审批快照不可变、显式 HITL 编辑
  重新授权与历史一致性；策略后端异常 fail-closed 且 0 效果。全部 31 个 Core 实现均绑定
  契约 `0.4.0`；MATLAB 共享核心在 GNU Octave 11.3.0 下验证，原生 MATLAB 仍未验证。
- **CONFIG4 / MCP4：** 声明式可移植配置在声明范围内 active，31 个 Core 实现均具备公开
  release claim；Go、Python、TypeScript 与 Java 提供公开原生入口，12 个 Bridge/Sample
  快照为 `notClaimedBy`。legacy `0.3.0` loader 仍只接受 `0.3.0` 并拒绝 `0.4.0` 文档；
  present optional MCP binding 不匹配即使 optional 也拒绝；嵌套非有限数拒绝；扩展激活
  等待 preflight。
- **DELEG4：** 显式受控委派 manager 执行继承策略、收窄冻结范围、共享
  `childRuns`/`modelCalls`/`toolCalls` 预算、不可改深度与取消不退还已开始工作。
  旧版非受治理命名 `SubagentManager` 已于 2026-12-30 从 Go 及 14 个语言实现移除；各语言仍有各自的受治理委派入口（命名与串行/线程形态见委派矩阵）；共享 DTO 与裸 `subagent_run` helper 本身不自动获得治理。
- **分发：** 全部 31 个当前 Core 源码标签与 12 个 Bridge/Sample 快照标签均存在于 origin。
  Go 模块 `v2.26.0`、PyPI `0.29.0` 与 npm `0.29.0` 已发布；Java 源码标签至 `java/v0.29.0`
  已构建，Maven Central 已发布 `0.29.0`（2027-01-01 核验）。历史标签与发布说明保留各自记录版本；尚无发布绑定的
  planned 实现保持 planned。
- **2027-01-01 创建 0.5.0 源码标签：** 在最后已发布 tag 之后移除 legacy `SubagentManager` 的 14 个实现已获得下一个 0.x minor 源码版本标签，不改写任何已发布 API 快照：Python/TypeScript/Java `0.29.0`、Rust `0.28.0`、C# `0.26.0`、PowerShell `0.22.0`、PHP `0.28.0`、Swift `0.25.0`、D `0.23.0`、Dart `0.23.0`、Delphi `0.24.0`、Elixir `0.27.0`、Ruby `0.27.0`、V `0.23.0`。补丁标签 `csharp/v0.26.1`、`dart/v0.23.1`、`elixir/v0.27.1`、`lua/v0.24.1`、`perl/v0.23.1` 与 `r/v0.28.1` 在不移动任何不可变标签的前提下替代发布门禁失败版本。已发布版本快照保持不可变。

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
  2026-12-27 的源码盘点未发现其余 30 个已发布 Core 实现存在普通 provider Skill 注入
  API 或等价的 system 提升路径。Go、Python、TypeScript、Java、Rust 与 C 对
  `<skill.install>` 的解析只是通用工具调用语法，不会注册工具或提升 Skill 文本。
  任何实现若新增 provider Skill 入口，都必须采用等价的默认不受信边界；不声明跨语言
  Skill 信任保证。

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
