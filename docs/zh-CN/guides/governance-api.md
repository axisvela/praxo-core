# 治理 API

PRAXO-CORE（praxo-core、praxocore）采用共同的治理语义形状：
**policy + 显式装配工具范围 + 独立的 policy 退出开关**。
本指南映射真实源码 API，不引入新的跨语言 facade。内容包括尚未发布的源码变更；
已安装包可能落后。升级前请对照[迁移指南](../project/release/migration-governance.md)、
[注册表状态](../languages/registry-status.md)及所选发布版本的契约绑定。

同一定义切换不同实现的方案见[可移植配置设计](../reference/portable-configuration.md)。
其中配置格式与命令尚未由下列源码 API 实现。

## 共同语义

| 选择 | 含义 |
| --- | --- |
| 提供 policy | policy 仍授权模型/工具动作；范围本身不等于授权。 |
| 缺失 policy | 受治执行拒绝，除非显式开启独立的无 policy 退出开关。 |
| 缺失范围 | 受治路径下无效；缺失不等于显式空集，更不代表全部工具。 |
| None | 显式不暴露工具；纯模型执行仍需 policy 或相应退出开关。 |
| Named | 仅暴露和调用指定名称，仍受 policy 与其他限制约束。 |
| All registered | 装配时捕获已注册名称，包括空集；后续注册不能扩大该集合。 |

Go 源码还会把 provider Skills 默认视为不可信 user 数据，除非宿主提供匹配的
`agent.SkillTrust.Approvals`（`Name`/`Principal`/`Source`/`agent.SkillDigest`）；
参见[治理迁移](../project/release/migration-governance.md)。
批准 Skill 只改变指令上下文，不授予工具、不绕过 Policy 或审批。其他已发布的
Core Framework Implementation 当前不提供普通 provider Skill 注入 API；多个实现中的
`<skill.install>` 工具调用解析只是通用工具调用语法，不自动安装 Skill，也不提升为
system 指令。任何实现若新增 provider Skill 入口，都必须采用等价的默认不受信边界。

退出 policy 不会补足工具范围；选择全部已注册工具不会关闭 policy。两者都不会
关闭审批、取消、调用上限等运行时检查。选择器或 legacy allowlist 只能缩小范围，
不能扩大。要有意纳入新注册名称，请重新装配。

配置快照不等于深拷贝整个服务图。模型、工具实现、policy hook、事件 sink、回调
目标及服务状态仍按各 SDK 的所有权模型被引用。配置/列表和元数据复制保护有效
执行配置，并不让引用的服务不可变或线程安全。部分 candidate API 在运行准备时
重新读取可变 options，不能据此推断所有选项都在 runner 构造时永久冻结。

## 各语言源码形式

下表的 `read` 是调用方预先注册的示例工具名。设置范围时也应设置对应 policy。
条目是 API 片段，不是独立可运行程序。None/named/all 是语义选择，不要求各语言
具有相同类名或 wire 表示。

### 默认受治的主构造器

| SDK 与入口 | None / named / all registered | Policy 与独立退出开关 |
| --- | --- | --- |
| Go：`agent.New(opts)` 或 `agent.NewGoverned(opts)` | `opts.Scope = &agent.ToolScope{Mode: agent.ToolScopeNone}`；named：`Mode: agent.ToolScopeNamed, Names: []string{"read"}`；all：`Mode: agent.ToolScopeAllRegistered` | `opts.Policy`；`opts.AllowNoPolicy = true` |
| Python：`Agent(AgentOptions(...))` | `scope=ToolScope(ToolScopeMode.NONE)`；named：`ToolScope(ToolScopeMode.NAMED, ["read"])`；all：`ToolScope(ToolScopeMode.ALL_REGISTERED)` | `policy`；`allow_no_policy=True` |
| TypeScript：`new Agent(options)` | `scope: {mode: "none"}`；named：`{mode: "named", names: ["read"]}`；all：`{mode: "all-registered"}` | `policy`；`allowNoPolicy: true` |
| Java：`new Agent(options)`，使用 `AgentOptions` | `options.scope = ToolScope.none()`；named：`ToolScope.named("read")`；all：`ToolScope.allRegistered()` | `options.policy`；`options.allowNoPolicy = true` |
| Rust：`Agent::new(options)`，使用 `AgentOptions::new(model)` | `options.scope = Some(ToolScope { mode: ToolScopeMode::None, names: vec![] })`；named：`ToolScopeMode::Named` 配合 `vec!["read".into()]`；all：`ToolScopeMode::AllRegistered` 配合 `vec![]` | `options.policy`；`options.allow_no_policy = true` |
| C#：`new Agent(options)`，使用 `AgentOptions` | `options.Scope = ToolScope.None()`；named：`ToolScope.Named("read")`；all：`ToolScope.AllRegistered()` | `options.Policy`；`options.AllowNoPolicy = true` |

这些路径在 agent 构造时解析治理配置。显式模式有意义：未指定模式或 named 模式的
空名称列表不等于 none 模式。这些实现仍可将非空的 legacy `AllowedTools` /
`allowed_tools` / `allowedTools` 作为 named 范围；legacy 空列表不满足显式范围
要求。优先使用规范 scope 控件，不要同时提供非空 legacy allowlist。

### 现有 Candidate 与 Controls API

以下 SDK 保留各自现有的受治入口。本指南不会悄然重命名其普通 legacy agent
路径，也不会把它们声明为等效。

| SDK 与受治入口 | None / named / all registered | Policy 与独立退出开关 |
| --- | --- | --- |
| Ruby：`Praxo::Candidate::Runner.new(options)`，使用 `Praxo::Candidate::Options` | `options.allowed_tools = []`；named：`["read"]`；all：`options.all_registered_tools!`，或 `allow_all_tools = true` 配合 `allowed_tools = nil` | `options.policy`；`options.allow_no_policy = true` |
| PHP：`new Agent($options, $controls)` | `new ExecutionControls(toolScope: [])`；named：`toolScope: ['read']`；all：`new ExecutionControls(allowAllRegisteredTools: true)` | `$options->policy`；controls 的 `allowWithoutPolicy: true` |
| C：`px_candidate_agent_run`，配合 `PxCandidateControls`、`PxAgentOptions` | None：`tool_scope_provided = true` 且 count 为零；named：`tool_scope`、`tool_scope_count`；all：`allow_all_registered_tools = true` 加调用方提供的 `registered_tools`、`registered_tools_count` | `options.authorize`；`controls.allow_without_policy = true` |
| C++：`praxo::candidate::Runner(options, controls)` | `ExecutionControls(std::vector<std::string>{})`；named：`ExecutionControls(std::vector<std::string>{"read"})`；all：`ExecutionControls(std::nullopt, false, true)` | `options.policy`；controls 构造器第二参数 `allow_without_policy` |
| Swift：`CandidateRunner(options)`，使用 `CandidateOptions` | `options.allowedTools = []`；named：`["read"]`；all：`options.allRegisteredTools()`，或 `allowAllTools = true` 配合 `allowedTools = nil` | `options.policy` 或 `options.policyHandler`；`options.allowNoPolicy = true` |
| Dart：`CandidateRunner(options)`，使用 `CandidateOptions` | `scope: []`；named：`scope: ['read']`；all：`options.allRegisteredTools()`，或 `allowAllRegisteredTools: true` 且省略 `scope` | `policy`；`allowWithoutPolicy: true` |
| Julia：`Candidate.Runner(options)`，使用 `Candidate.Options(base; ...)` | `scope=String[]`；named：`scope=["read"]`；all：`Candidate.all_registered_tools!(options)`，或 `allow_all_tools=true` 配合 `scope=nothing` | `base.policy`；candidate options 的 `allow_no_policy=true` |

Ruby、Swift、Dart、Julia 的 helper 方法在调用时捕获名称，应先完成注册再调用。
其 all-tools 布尔替代形式，以及 PHP、C++ controls，在 runner/agent 装配时捕获
名称。使用布尔 all-registered 形式时应保持显式范围缺失；同时设置两者是配置冲突，
不是覆盖范围的方法。

**C 是一次性调用：** 不存在持久化 candidate runner 构造器。装配、校验及提供名称
集合的复制发生在直接调用 `px_candidate_agent_run` 时，早于执行回调。调用方提供
的 registered-name 列表不是框架注册表，也不是给予分发器的通配授权。

## 校验与 Legacy 控件

Go、Python、TypeScript、Java、Rust、C# 在构造时拒绝无效受治选项。
Ruby、Swift、Dart、Julia 在运行准备阶段校验治理。PHP、C++ 可在 controls 构造器
拒绝格式错误/冲突，再在运行准备时检查缺失 policy/scope。C 在直接运行入口检查。
应在对应边界处理错误；不承诺错误时机、异常类型或 API 字节级一致。

Legacy `RequirePolicy` / `require_policy` / `requirePolicy` 及对应的
`RequireToolScope` / `require_tool_scope` / `requireToolScope` 仍是真实源码控件。
受治路径不需要它们来开启默认检查。不要把 require-policy 与无 policy 退出开关
混用，也不要用 require-scope 与 all-registered 替代形式相互矛盾。各 SDK 可能在
不同边界拒绝这些组合。应选择一种明确的治理形式。

有意保留的 legacy 入口包括 Go `NewLegacy`、Python `legacy=True` 或
`governed=False`、TypeScript `legacy: true` 或 `governed: false`、Java
`AgentOptions.legacy(model)`、Rust `AgentOptions::legacy(model)`、C#
`new AgentOptions.Legacy(model)`、Ruby `Praxo::Agent::Runner`、PHP 单参数
`new Agent($options)`、C `px_agent_run`、C++ `praxo::Agent`、Swift
`Agent(AgentOptions)`、Dart `runAgent`、Julia `Agent(AgentOptions)`。
其宽松行为是有意保留的迁移行为，不是受治默认，也不建议用它替代明确选择 policy
与范围。

## 迁移与证据

1. 先确认实际入口与已安装发布版本，不能仅凭语言判断。
2. 注册工具、提供 policy，并选择 none、named 或 all registered。
3. 仅在有意承担责任时使用独立无 policy 退出开关。移除冲突的 legacy 控件，不要
   依赖优先级。
4. 要纳入新名称就重新装配。在消费方测试缺失与显式空集、policy 拒绝、后续注册及
   回调期间的修改。
5. 单独验证打包发布产物。这些源码变更尚未发布；本页不宣称生产环境 API 或已发布
   产物全面一致。

报告的运行时证据比源码审查范围窄：Java 最终治理回归（包括 response-schema 隔离）、
conformance/parity 和 API 快照检查已在 JDK 25 通过；初始启动器超时通过现有本机
启动器方案解决。Swift 证据仅覆盖模块编译，
不覆盖 XCTest 执行或运行时 conformance。历史 `internal/spec` 计数可能包含缓存
结果，不是当前工作树的新鲜保证。文档构建只验证文档，不验证 SDK 运行行为。
另见[复核更正](../project/evaluation/sdk-deep-dive-2026-12.md#review-corrections)及
[测试证据分层](../project/evaluation/test-and-evidence-taxonomy.md)。

## 本轮验证

下表只针对当前工作树，不代表已发布包。对于 SDK 不支持的审批后 hook，现有测试
仍显式跳过相应向量，不能将跳过算作已验证。

| SDK | 定向回归入口 | 结果 |
| --- | --- | --- |
| Go | `go test -count=1 ./pkg/agent/... ./internal/spec/...`、定向 `-race` | 通过；运行入口策略验证、配置快照与定向竞态检查 |
| Python | `tests/test_governance.py` 及相邻运行时测试 | 通过；原始 options 与公开 options 的修改隔离 |
| TypeScript | `tests/governance.test.js` 及相邻运行时测试 | 通过；私有执行配置与后注册工具拒绝 |
| Java | `AgentGovernanceSelfTest`、`conformance.Run`、`ApiSnapshot --check` | JDK 25 通过，包含嵌套响应 schema 隔离 |
| Rust | `agent_governance_tests`、`tests/governance.rs`、`tests/governance_candidate.rs` | 通过；真实装配后注册不能执行 |
| C# | `Praxo.Tests`、`Praxo.Conformance`、API 检查 | 通过；冲突、空注册表、旧列表归一化及配置隔离 |
| Ruby | `tests/candidate_test.rb`、`tests/candidate_metadata_test.rb` | 通过；装配范围与捕获异常分类 |
| PHP | `tests/candidate.php`、native/conformance/API 检查 | 通过；必需范围与显式空范围独立生效 |
| C | candidate/core/execution/conformance CTest 目标、API 检查 | Windows 通过；正数长度空指针拒绝及 controls 复制 |
| C++ | candidate/core/execution/conformance CTest 目标、API 检查 | Windows 通过；验证已有装配快照 |
| Swift | 模块编译、API 检查 | 通过；本机未运行 XCTest/运行时 conformance |
| Dart | `test/run.dart`、candidate 回归、conformance/API 检查 | 通过；装配范围与捕获异常分类 |
| Julia | `test/runtests.jl`、conformance/API 检查 | 通过；装配范围与捕获异常分类 |
