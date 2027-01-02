# 契约与证据状态

**状态：** 公开规划参考，2027-01-01 核对源码默认值与发布绑定；注册表证据保留各自记录日期。根公共部分发布：`2.24.0`（根标签 `v2.24.0` 与 GitHub Release Latest）；Go 参考源码/模块发布：`2.27.0`（源码标签 `go/v2.27.0` 与已发布模块标签 `v2.27.0` 均有 GitHub Release；proxy 与隔离消费者已核验）。历史证据保留原 revision 和限制。本页定义路线图使用的状态词，并记录主要契约
领域的当前状态。它不是发布排期，也不扩大任何 API 或 Profile。

`v2.24.0` 根标签与对应 GitHub Release（Latest）已发布（2026-12-25 核验）；`v2.24.0`
是最新根公共部分发布（没有根 `v2.25.0` 或 `v2.26.0` 标签）。Go 源码与模块发布独立推进：
`go/v2.27.0`、`axisvela/praxo-core-go` 模块 `v2.27.0` 与 Go 模块代理 `v2.27.0` 均已发布，
并于 2027-01-01 通过隔离消费者检查。根 `VERSION` 与根 `vX.Y.Z` 标签表示 praxo-core 公共部分版本；
Go 源码在本单仓库中使用 `go/vX.Y.Z` 标签，Go 模块标签在
`axisvela/praxo-core-go` 上继续使用无前缀 `vX.Y.Z`。源码版本、源码标签、
Release 资产、注册表可获取性与消费者验收仍是独立声明；旧运行记录保留各自范围。活动源码契约为 `0.5.0`；参见[迁移说明](../release/migration-governance.md)与
[状态报告架构](../../contributing/status-reporting.md)。

## 相关页面

- [路线图](../planning/roadmap.md)：公开方向与当前优先级。
- [交付历史与应用状态](delivery-history.md)：记录已交付阶段与应用状态。
- [验证证据](../evaluation/verification-evidence.md)：准确的运行证据与限制。

## 状态词

| 状态 | 含义 | 最低证据 |
| --- | --- | --- |
| 已实现（Implemented） | 规范契约或公开 API 已在 Go 参考实现中存在并有自动测试 | 源码、适用时的 API 快照和测试 |
| 已验证（Verified） | 证据绑定到精确提交、产物和日期 | 该 revision 的运行或评审记录 |
| 提案（Proposed） | 仅设计或验收标准 | 设计文档；没有 API、Wire 或 Profile 保证 |
| 实验（Experimental） | 已有明确消费者可用，但可能变化，不在稳定承诺内 | 消费者和写明限制的测试 |
| 未运行 / 未开始（Not run / Not started） | 尚无结果或实现证据 | 无；不得写成通过 |

`已验证` 是限定范围的证据。后续仅文档提交不会扩展它。集成测试不证明采用，一致性测试
不证明生产安全或运行就绪。

这些词描述契约与证据状态，不替代 [`spec/parity.md`](https://github.com/axisvela/praxo-core/blob/main/spec/parity.md)
中的 `planned`、`partial`、`parity`、`n/a` 覆盖标签，也不替代[语言总表](../../languages/matrix.md)
中的支持等级。

## 当前矩阵

| 领域 | 状态 | 范围与限制 |
| --- | --- | --- |
| Standard Embedding | 源码已实现 `SPEC_VERSION` `0.5.0`；验证仍绑定 revision | Go `agent.New` 要求 Policy，除非显式设置 `AllowNoPolicy`；要求显式 `Scope` 或旧式具名 `AllowedTools`。显式空范围只暴露零工具；`NewLegacy` 在迁移期间保留宽松默认值。旧发布包保留各自契约；不是安全认证 |
| Execution correlation `0.5.0`（COR） | 声明范围内 active；Go 参考源码候选 `go/v2.27.0` 与 29 个非 Go Core 源码实现绑定，COBOL 仍绑定 supported `0.4.0` | `spec/contract-0.5.0/` 绑定可信 snapshot/run/action/attempt 身份、因果与域引用、跨进程 HTTP/worker/MCP 传播编解码、严格 W3C traceparent/tracestate 校验与产品映射 fixture。全部 30 个活动实现通过 56 条向量与 24 条 COR 模型场景；lifecycle-v1 OTel 源码适配器存在于全部 30 个活动 Core 实现，并且各实现的本地 lifecycle 测试通过（Go、Python、TypeScript、Java、Rust、C、C++、C#、D、Elixir、Julia、MATLAB/Octave、PHP、R、Ruby、Swift、V、Dart、Delphi、Erlang、Fortran、Haskell、Lua、Nim、Objective-C、OCaml、Perl、PowerShell 与 Zig，见 Adapter Status 页面；Swift 使用定向 Windows XCTest runner，Lua 包含隔离 LuaRocks consumer，PowerShell 继承共享 C# 隐藏重试单 attempt 边界）。真实跨产品服务、sandbox、身份/策略/世界状态系统、原生 MATLAB、真实 OTLP collector 与完整 SwiftPM/macOS 验收仍为 unrun-live |
| Governance `0.4.0`（GOV4） | 声明范围内 active；绑定 `0.5.0` 的 30 个 Core 实现保留 GOV4，COBOL 仍绑定 `0.4.0` | 全部 30 个活动 Core 实现在真实公开 Agent 路径上覆盖 11 条 common 治理向量及边界（Go 专属 `on-tool-call` seam 不由其他实现声明），并在 0.5.0 源码绑定下保留 GOV4；COBOL 保留其已记录的 0.4.0 治理范围。扩展证据包括原生 CI 套件与含缺文件负控的隔离制品检查。MATLAB 与 Octave 共享核心代码并在 GNU Octave 11.3.0 下验证，原生 MATLAB 未验证。全部 30 个当前 Core 源码标签已推送；此前标签与 C 补丁 `c/v0.30.1` 保持已推送。Go 模块 `v2.27.0`、PyPI/npm `0.29.0`、crates.io `0.28.0`、NuGet `0.26.1`、Hex `0.27.1`/`0.26.0`、RubyGems `0.27.0`、Hackage `0.24.0`、LuaRocks `0.24.1-1` 与 Perl `0.23.1` 已发布；Java `java/v0.29.0` JAR/Release 资产与 Maven Central `0.29.0` 发布均已记录。历史标签保留各自原声明 |
| Portable configuration / MCP `0.4.0`（CONFIG4） | 声明范围内 active；基于 0.5.0 源码绑定的 30 个公开 release claim（保留 0.4.0 配置/MCP 表面）；COBOL 仍为 `0.4.0` | Go、Python、TypeScript 与 Java 提供公开原生配置/MCP 入口（`contract04`、`praxo.contract04`、`dist/contract04`、`portableconfig.Contract04`），全部 30 个活动 Core 为当前源码版本声明该保留组件；当前源码标签已推送。Go 模块 `v2.27.0`、PyPI/npm `0.29.0`、crates.io `0.28.0`、NuGet `0.26.1`、Hex `0.27.1`/`0.26.0`、RubyGems `0.27.0`、Hackage `0.24.0`、LuaRocks `0.24.1-1`、Perl `0.23.1` 与 Java Maven Central `0.29.0` 已发布。原生 config-manifest/configuration/MCP fixture 测试与含缺项负控的隔离制品检查覆盖；legacy `0.3.0` loader 拒绝不兼容的版本声明 |
| Governed delegation `0.4.0`（DELEG4） | 声明范围内 active；基于 0.5.0 源码绑定的 30 个公开 release claim（保留 0.4.0 受治理委派表面）；COBOL 仍为 `0.4.0` | 全部 30 个活动 Core 为当前源码绑定声明受治理委派，当前源码标签已推送。受治理委派通过各语言治理入口提供（如 Go `governeddelegation` 及兼容别名 `contract04`、R `governed_delegation`/`delegation04_submit`、C `px_deleg04_*` 等）共享预算、深度与策略继承；旧非受治理 `SubagentManager` 已于 2026-12-30 从 Go 及 14 个实现移除。低层 DTO/`subagent_run` 本身不受治理，与各实现的治理委派入口分开。MATLAB/Octave、Fortran 与 COBOL 如实记录原生串行准入与串行任务执行 |
| Execution Correctness Suite | 清单提案；已实现 EC-D 局部机制 runner；完整套件未运行 | EC-01 至 EC-14，EC-D/EC-I/EC-O 分轨；runner 覆盖 EC-01/03/04/06/08/10/14 的局部机制（EC-14 仅为恢复顺序）以及独立的 EC-11 本地 containment scope，不是完整套件或 Profile 通过。Core 的期限、副作用确定性与次级错误保留和可选 outcome ledger 属于本地观察边界；持久 outcome/effect ledger、审批恢复、lease/fencing 与 exactly-once 仍由应用负责（见[执行错误](../../reference/execution-errors.md#deadline-outcome-ledger-and-durable-execution-boundary)） |
| Go 参考 API 与共享 Wire 产物（事件、错误、JSON Schema 子集、插件） | 已实现；按发布 revision 验证 | `spec/` 中的规范文件与向量；不证明真实 provider 或产品部署 |
| Tool、Model 与 Checkpoint wire 描述 | 已实现；在 `SPEC_VERSION` 0.5.0 下为描述性 | 共享 Tool/Model 形状与 checkpoint allowlist envelope 属于 Wire；Go checkpoint 与解析后的 tool-call 投影记录为 `"wire": false`，不是冻结的跨语言契约 |
| Go、Python、TypeScript、Java 独立消费者 | 已实现；在各自标注 revision 验证 | 发布包安装、构建与确定性允许/拒绝检查；属于集成证据，不是采用证据 |
| Ruby、PHP、Elixir、Lua 独立消费者 | 已实现；四个源码模式本地检查通过；RubyGems、Hex、LuaRocks、Composer 的已发布版本安装均本地通过，PHP `0.4.1` Starter 无需 autoload 桥接 | 发布包安装、构建与确定性允许/拒绝检查；消费者 Starter，不属于四语言治理试点 |
| Python 发布包升级 | 已实现；由 CI 验证 | 安装 PyPI `0.2.4`，将不变消费者升级到 `0.3.0`，并重跑治理兼容检查；仅一个版本对，不是通用升级保证 |
| TypeScript 发布包升级 | 已实现；由 CI 验证 | 安装 npm `0.1.5`，将不变消费者升级到 `0.2.0`，并重跑 starter/治理检查；仅一个版本对，不是通用升级保证 |
| Java 发布包升级 | 已实现；由 CI 验证 | 解析 Maven Central `0.3.0`，将不变消费者升级到 `0.4.0`，并重跑 starter/治理检查；仅一个版本对，不是通用升级保证 |
| Go、Python、TypeScript 与 Java 治理负向验收 | 已实现；在各自标注 revision 验证 | 各五项应用层检查：缺少 Policy/范围、最终参数与审批编辑重授权、Policy 服务失败；不是通用 Profile |
| Go 身份/策略配方 | 已实现；在标注 revision 验证 | 应用提供已验证 principal；缺失、过期、租户不匹配与模型伪造角色均拒绝；不是身份提供商或 PDP |
| Go 记忆召回角色 | 已在 Go `2.9.0` 实现并发布；修复最初记录于 `73da5139`；2026-11-16 本地确定性检查 | Go 将召回作为带 frame/source 标签的 user 数据，而非 system 消息；assistant 写入记录带 `source`、`trust` 元数据。测试检查消息角色和拒绝零效果，不证明通用提示注入防护。`2.9.0` 包含该修复；`2.8.0` 仍使用 system 召回。源码审计未发现其他 SDK Agent 主路径的自动召回，Memory Store API 属于独立能力；对 Bridge `run` 与 `event stream` 路径的源码审计未发现记忆构造、召回注入或 system 角色提升，也没有端到端 Bridge 记忆测试；不声称跨语言修复 |
| Go provider Skill 信任 | 已在 Go `2.23.0` 实现并发布；2026-12-27 完成 31 个 Core 源码盘点 | Go 将 provider Skills 默认视为不可信 user 数据，除非 `Options.SkillTrust` 批准匹配 `Name + Principal + Source + agent.SkillDigest(skill)`；未批准 Skill 以 `praxo.skill-data/v1` user 数据进入消息，绝不进入 system 指令，批准不授予工具、不绕过 Policy。`LegacyPromoteUnapproved` 是显式迁移开关。源码审计未发现其余 30 个已发布 Core 实现存在普通 provider Skill 注入 API 或等价 system 提升路径；Go/Python/TypeScript/Java/Rust/C 的 `<skill.install>` 工具调用解析只是通用语法，不注册工具或提升 Skill 文本。不声明跨语言 Skill 信任保证；未来新增 provider Skill 面必须采用等价默认不受信边界 |
| 认证服务身份示例 | 31 个已声明实现中有 30 个提供源码级 introspection/revocation 模块。已在本地用脚本化、loopback 或文件重定向 transport 验证：Go、Python、TypeScript、C#、Ruby、PHP、Dart、Elixir、Erlang、Perl、Rust、Lua、D、C、C++、Objective-C、Delphi/FPC、Zig、Fortran、PowerShell、Java、Swift、Haskell、OCaml、Julia、Nim、V 和 R。GNU Octave 运行 MATLAB/Octave 共享认证测试；原生 MATLAB 因未安装仍未验证。COBOL 仅记录 transport 边界。 | Go、Python 和 TypeScript 默认验证应用局部 HMAC Token，配置后验证带 Provider 发现的 OIDC/JWKS JWT；C# 在设置 `PRAXO_OIDC_ISSUER` 与 `PRAXO_OIDC_AUDIENCE` 后验证带 Provider 发现的 OIDC/JWKS JWT。Java 的 OIDC/JWKS loopback 测试已在 Linux CI（GitHub Actions run 45005327661）通过；本机 Windows JVM 启动器仍挂起。Ruby 与 PHP 服务示例实现相同的 OIDC/JWKS 检查；本地测试在 Ruby 3.4.12 与启用 OpenSSL 的 PHP 8.5.12 下通过。Rust OIDC/JWKS 测试在 Linux CI（run 45012247475）通过。Introspection 模块要求 `active: true`、非空 `sub` 与 tenant claim、未来整数 `exp`；OIDC/JWKS 模块要求匹配的 issuer 与 audience，以及非空 subject 与 tenant claim。撤销失败关闭。Handler-only 示例使用调用方提供的 transport；Java、C#、Swift 包含标准客户端 transport。除 Go、Python、TypeScript、C#、Java、Ruby、PHP 与 Rust 外不包含 OIDC/JWKS。测试使用 loopback 或脚本化 transport；不是身份提供商、密钥管理器或生产撤销服务 |
| Go 长时操作配方 | 已实现；在标注 revision 验证 | L4 配方证据：文件（temp+sync+rename）、loopback HTTP、子进程重启、独立 verifier 进程与文件 fencing fixture 覆盖幂等提交、响应丢失、部分写入恢复、rename 前后确定性故障注入、损坏状态失败关闭、取消请求/确认、Run 取消、完成/效果验证区分、verifier 收据、持久 fencing、lease 过期/续期/撤销、带 health/readiness、基础 metrics、示例 Prometheus scrape/留存/告警配置（仅配置校验；无 live collector）、环境变量配置、file-based token/secret 轮换（签发属外部）与优雅退出的独立服务二进制、可配置 file/SQLite/Postgres lease 后端与 reload-modify-save（SQLite 已验证；Postgres gated 测试需 `PRAXO_POSTGRES_DSN`，本环境未验证）、rename 边界前后进程级崩溃、gated 100 提交负载/故障测试与干净检出复现脚本、使用自己 token/密钥的独立 verifier 二进制，以及静态 Bearer/TLS 拒绝；只有 Run 取消断言触及 Core 接缝。无生产密钥管理、lease 协调服务、可信时钟、OS 级断电证明、身份提供商或 exactly-once；未配置 lease 时，边界测试记录并发写入者的丢更新 |
| Go 适配器一致性配方 | 已实现；在标注 revision 验证 | 使用 `pkg/conformance` 校验 fake model、流式 model、tool 与 retriever 契约，包括不匹配失败；不是 live provider 或生产证据 |
| Go 重试安全配方 | 已实现；在标注 revision 验证 | 演示 `tool.Retry` 谓词、取消、非幂等重复效果风险，以及带状态查询的应用侧 wrapper；不提供 Core effect ledger 或 exactly-once 保证 |
| Go 事件 sink 配方 | 已实现；在标注 revision 验证 | 演示 `MultiSink`、`FilterSink`、`PublisherSink`、工具调用前 sink 失败阻断，以及终态 sink 失败不掩盖原始错误；不证明持久确认或生产遥测 |
| Go 上下文预算配方 | 已实现；在标注 revision 验证 | 演示确定性压缩、System 消息保留、超大 System 失败关闭、summary 压缩与摘要模型失败回退；不是通用 prompt-injection 过滤器或来源认证 |
| Go checkpoint 存储配方 | 已实现；在标注 revision 验证 | 实现 `checkpoint.Store` 的 temp-file + sync + rename、重开恢复、部分临时文件容忍、租户范围加载与删除；教学存储，不是并发数据库或 exactly-once 证明 |
| Go 结构化输出配方 | 已实现；在标注 revision 验证 | 使用 `pkg/tool/jsonschema` 子集校验结构化输出与工具参数，在工具效果前拒绝非法值，并把 schema 放入 `ResponseFormat`；不保证 provider 支持结构化输出或完整 JSON Schema |
| Go VFS containment 配方 | 已实现；在标注 revision 验证 | 演示 rooted `localfs`、traversal/NUL/根删除拒绝、宿主支持 symlink 时的逃逸拒绝、只读路径授权与空授权 deny-by-default；属于本地宿主控制，不是容器/VM 隔离 |
| Go provider fallback 配方 | 已实现；在标注 revision 验证 | 演示主模型选择、带谓词的回退、双失败行为、取消时不回退、空主模型回退；不是 provider SLA 或故障转移服务 |
| Go plugin lifecycle 配方 | 已实现；在标注 revision 验证 | 演示仅 ACTIVE 接受 Acquire、受保护状态转换、带超时/取消区分的 in-flight drain、Revoke 到 UNLOADED、终态 Quarantine；不是进程/WASM 隔离或 manifest 信任证据 |
| Go multi-agent 配方 | 已实现；在标注 revision 验证 | 演示 launch/完成/失败/取消、运行中更新门禁、按父 session 列出、仅清理终态任务、Wait 取消；属于本地任务协调，不是持久远程 worker |
| Go streaming 配方 | 已实现；在标注 revision 验证 | 演示有序 `OnDelta` 片段、完整最终响应、流错误传播、取消与 typed `OnStream` 投影；不保证 live provider 或工具增量聚合 |
| Workspace session 契约示例 | 评估中；使用 fake provider 离线验证 | 运行共享的 create/attach/upload/download/VFS/命令/close/可选 Pauser 一致性检查，并校验 `state`/`local`/`sandbox` 运行时 profile 的信任、隔离、能力与工具选择规则；不属于 `pkg/`，无 live provider，无隔离证据 |
| Governed Execution Profile | 提案；已有部分集成证据 | G1-G8 验收清单与消费者统一装配设计；结构化配置和依赖校验，不是已实现总开关或 Core 新 API；实际约束分层执行，配置成功不等于行为验收 |
| 编程 Agent 集成映射 | 已实现；版本由文档测试校验 | 包映射、集成契约与验证命令；不是安装渠道、自动 Skill 或采用证据 |
| 编程 Agent 发现辅助 | 已实现；`llms.txt` 存在且链接由测试校验 | 机器可读仓库入口；不保证工具发现、搜索排序、安装或采用 |
| 编程 Agent Skill 模板 | 实验；两项有范围的工具结果 | 工具中立的 `SKILL.md`。Claude Code `2.1.196` 于 2026-11-08（`bdd36d7`）在临时 home 中安装并列出 Skill 组件；该 CLI 未登录，因此未执行任务。opencode `1.18.18` 发现了项目本地副本，并用已发布 PyPI `praxo-core==0.3.2`、显式工具范围和 allow/deny 测试完成确定性 Python 任务（3/3 通过；模型 `deepseek/deepseek-flash`；2026-11-08，`7004a08`）。Codex、Copilot、自动安装、MCP 与运行时 Skill 行为仍未验证 |
| Registry 页面元数据 | 已记录发布与源码版本分开；渲染页面复审仍待完成 | 已记录 registry 版本与地址见 [Registry 发布状态](../../languages/registry-status.md)。2026-12-25 观察到 `v2.24.0` 根标签与 GitHub Release（Latest）、`go/v2.24.0` 源码标签与 Release，以及 `axisvela/praxo-core-go` 发布 `v2.24.0` 已存在；各语言注册表发布仍独立处理并记录在 [Registry 发布状态](../../languages/registry-status.md)。2026-12-25 在线核对：Java 源码 `0.26.0`、Maven Central `0.20.0`；crates.io `0.26.0`、NuGet `0.24.0`、RubyGems `0.25.0`、LuaRocks `0.22.0-1`、Packagist `0.26.0`、Octave Packages `0.15.0`。源码层对齐不证明渲染页、下载产物或外部索引已刷新。 |
| 参考应用 | 八项优先级均已有源码实现；逐应用验收仍未完成 | 两个 PHP 作业于 2026-11-25 在 `45655799714`、`92ba764c` 通过；该运行因 C++ 失败而整体失败，其他应用跳过。`45720963270`、`f8242fb3` 仅通过 C++ 静态库构建，其他应用全部跳过。Java `java-ai-commerce` 于 2026-11-28 在 `46018135957`、attempt 2、`b531f6ab` 通过托管确定性 CI：首次 Maven 解析 `0.12.3` 失败后仅重跑失败作业，其他应用跳过。本地 Windows JVM 对较早的电商套件仍阻塞；Spring Boot 服务台于 2026-12-24 使用 Maven Central `com.axisvela:praxo-core:0.20.0` 本地通过 8/8 测试。没有 Java 真实模型或整个组合验收。Go/Rust 使用本地源码依赖，不是 registry 安装。七个托管真实模型参考应用运行不验证单独的托管 starter 路径，也不证明独立采用。运行时和效果限制见[验证证据](../evaluation/verification-evidence.md) |
| 每语言 Registry 与编程 Agent 入口 | 已实现；生成并由链接测试校验 | 每个 `language/<language>/` 目录都有 `REGISTRY.md`、`llms.txt` 与 `llms.md`，并提供中央索引和 README 链接。npm、Python sdist、Cargo、NuGet、RubyGems、Hex、CPAN 与 Hackage 的允许清单已包含这些文件；Maven Central 仍以 POM 元数据为主。这是源码证据，不证明 Registry 页面已刷新 |
| 编程 Agent 采用实验 | 已运行试点；完整基线未运行 | [采用基线协议](../evaluation/adoption-baseline.md)定义轨道、任务、指标与证据。一次 opencode `1.18.18` 与 `deepseek/deepseek-flash` 试点记录：指定集成在有无 Skill 时各通过一次；自由选型无 Skill 时 3/3 次未发现 PRAXO-CORE，有 Skill 时 3/3 次选择它；原不适用 workflow 任务超时且未计分，受限后续任务 3/3 次推荐非 Core workflow/sandbox 组合，并在有 Skill 时 3/3 次明确排除 PRAXO-CORE。预注册的 held-out 任务一次超时、每种条件三次完成：两种条件在全部完成试验中都选择 PRAXO-CORE，与无 Skill 时 3/3 regression 未发现的结果不一致；有 Skill 时一次试验需要一次修复。一次受限升级试点在源码不变的情况下安装 0.3.2 并通过 8/8 测试；后续任务将 `requirements.txt` 更新为 0.3.2，源码不变且 8/8 测试通过。后续变更后的留存仍未观察；不是采用证据 |
| Embodied Integration Profile | 设计提案；AKROVELA P1/F5 与 E1-E8 确定性/本地组件矩阵已通过；G1-G8 适用门禁通过（G2/G6 仿真不适用）；P2/P3 未运行 | 治理之上增加远程动作、绑定/新鲜观测、取消确认和效果验证；分开实验证据、Mission 权威、运行世界状态、独立保障与本地安全；AKROVELA 像 PRAXOVELA 一样嵌入 Core；产品侧适配器、确定性 P1 切片、F5 本地 process/API 仿真（模拟观测源与 bridge 后端）以及 bridge/verifier 持久状态快照已存在于 AKROVELA 仓库。产品 E1-E8 确定性/本地组件矩阵在 `f8fd4d7` 通过；这不是 P2 验收。G1-G8 矩阵在 `907b1eb` 的适用确定性/本地组件门禁全部通过；G2/G6 仿真不适用。真实 ROS 2/Gazebo/Linux 执行、独立观测/验证者、硬件效果、PEIRAVELA 与 E1-E8 试点验收仍待定 |
| 具身试点计划 | 提案；2026-11-22 修订；AKROVELA P1/F5 与 E1-E8 确定性/本地组件矩阵已通过；G1-G8 适用门禁通过；Core `v2.10.0` 升级已合并 | 复用治理装配，以 G1-G8 加 E1-E8 和允许端到端路径验收。AKROVELA 已选定为消费者并明确维护者和安全负责人；产品适配器、精确操作工具、治理运行时装配、PostgreSQL 日志、公开 v1 操作/回执契约、F5 adapter/API 仿真范围、模拟 verifier 源、带 `simulated` 与 `rclpy` 后端的 ROS 2 bridge，以及 bridge/verifier 持久状态快照已存在于 AKROVELA 仓库。E1-E8 确定性/本地组件矩阵在 `f8fd4d7` 通过；G1-G8 矩阵在 `907b1eb` 适用门禁通过，G2/G6 仿真不适用。真实 ROS 2/Gazebo/Linux 执行、独立观测源/验证者、硬件效果、PEIRAVELA 与 E1-E8 试点验收仍待定；产品未记录已接受的 P2 试点运行 |
| AKROVELA / DIDACTOVELA 集成 | AKROVELA 0.13.0 组件发布；P1/F5 与 E1-E8 确定性/本地组件证据；G1-G8 适用门禁通过；Core `v2.10.0` 升级已合并；DIDACTOVELA 提案 | AKROVELA 像 PRAXOVELA 一样通过产品侧适配器嵌入 PRAXO-CORE；现已有精确操作工具、治理运行时装配、PostgreSQL Run/对账日志、公开 v1 操作/回执与卫星命令契约、F5 本地组件/adapter 证据，以及 E1-E8 确定性/本地组件矩阵，并已在本地验证；G1-G8 适用门禁通过，G2/G6 仿真不适用。DIDACTOVELA 仍为可选学习边界。AKROVELA 为 0.13.0 组件发布，嵌入 PRAXO-CORE `v2.10.0`；DIDACTOVELA 仍为未发布 0.1.0 产品。尚无真实 ROS 2/Gazebo/Linux 执行、硬件效果、独立观测/验证者、live KINETOVELA 集成、PEIRAVELA 运行或 E1-E8 试点验收 |
| 语言一致性、功能覆盖与运行证据 | 参见 `spec/parity.md`、语言总表与 Behavior Lab | 分开的维度；源码标签不提供运行证据 |

## 公开能力与快照扩展

2026-12-27 的当前源码版本 Go `2.25.0`、Python `0.27.0`、TypeScript `0.27.0`、Java `0.27.0`
在原生实现之上提供公开配置/MCP 与受治理委派入口。仅经公开入口的测试覆盖 40 个配置案例、
8 个 MCP 配置场景、17 条委派轨迹、真实 Agent 允许/拒绝与并发、有界清理，以及真实
stdio/HTTP MCP fixture 调用；隔离 Go 源码归档、Python wheel、npm tarball 与 Java JAR
消费者另有必需文件/类缺失负控。新源码标签 `go/v2.25.0`、`python/v0.27.0`、
`typescript/v0.27.0`、`java/v0.27.0` 均存在于 origin；Go 模块 `v2.25.0`、PyPI
`praxo-core==0.27.0` 与 npm `@axisvela/praxo-core@0.27.0` 已发布；Java 源码标签
`java/v0.27.0` 已由 `release-java.yml` 构建，当时 Maven Central 仍为 `0.20.0`。历史标签保留
较早声明。公开 contract04 表面使用独立于不可变逐版本快照的 API 快照。

十二个 Bridge/Sample 快照以更新后的宿依赖和治理允许/拒绝样例携带新的 0.4.0 源码标签：
Shell `0.2.0`、Lisp `0.2.0`、TCL `0.2.0`、Prolog `0.2.0`、Visual Basic `0.10.0`、
JavaScript `0.9.0`、Kotlin `0.11.0`、Scala `0.11.0`、F# `0.10.0`、Clojure `0.11.0`、
OpenCL `0.11.0`、Groovy `0.11.0`。Bridge runtime 现声明 `SPEC_VERSION` `0.4.0`。
12 个快照标签均存在于 origin；原 `0.2.0` 快照绑定保持不变。这些源码快照不声明独立包注册表
发布或独立采用。

## 发布绑定覆盖 {#release-binding-coverage}

2026-12-30 清单核对了当前矩阵发布、源码契约声明、绑定、runner 与能力声明，并保留 37 个历史
绑定。此前 31 个 Core 标签与 12 个 Bridge/Sample 标签存在于 origin；30 个当前 Core 源码标签（含 C#、Dart、Elixir、Lua、Perl 与 R 补丁标签）及 C 补丁 `c/v0.30.1` 均已推送。不代表重跑所有运行时或已安装的注册表包。
PowerShell 是 C# 共享运行时 Core wrapper，不是独立 Agent loop。

| 范围 | 契约 | 当前条目数 |
| --- | --- | ---: |
| 已发布 Core 框架实现 | `0.5.0` | 30 |
| 已发布 Bridge/Sample 快照 | `0.4.0` | 12 |
| 无发布绑定的 planned 条目 | none | 6 |
| 治理公开 release claim | `0.5.0` | 30 |
| 配置/MCP 公开 release claim | `0.5.0` | 30 |
| 受治理委派公开 release claim | `0.5.0` | 30 |
| 执行关联公开 release claim | `0.5.0` | 30 |

四个 Bridge 是 Shell、Lisp、TCL、Prolog；八个 Sample 是 Visual Basic、JavaScript、
Kotlin、Scala、F#、Clojure、OpenCL、Groovy。新快照绑定位于 0.4.0 且不声明 Core 能力；
旧 `0.2.0` 标签保持不可变历史绑定。Ada、Mojo、Kotlin/Native、Gleam、Odin、Solidity 仍为
planned，不是已实现发布。全部 31 个 Core 实现均声明治理、配置/MCP 与受治理委派；早于该扩展的
历史标签保留各自记录的较窄声明。

因此 30 个已发布 Core 条目绑定活动 `0.5.0`，COBOL 与 12 个 Bridge/Sample 条目绑定 `0.4.0`，6 个 planned 条目没有发布标签，也没有契约绑定。新源码标签与已发布注册表包不是同一项声明。绑定只表示声明范围的一致性，不等于全部可选能力、原生 MATLAB 验证、稳定 `1.0` 验收或生产就绪。

## 引用证据

引用状态时写明 revision、产物和结果，并说明证据属于哪一层：

1. 契约一致性；
2. 已发布包消费者检查；
3. 真实本地服务或 provider 集成；
4. 硬件、仿真或生产观察。

不得用一层暗示另一层。L1-L6 与 consumer/长时操作测试的映射见
[测试与证据分层](../evaluation/test-and-evidence-taxonomy.md)。特别是长时操作套件属于 L4 应用配方证据，不是
Core 能力声明。

采用实验中明确指定框架属于指定集成证据，不是自由选型证据。正确排除不适用框架是成功的
选型决策，不是采用失败。

共享 Wire 变更分类见 [`spec/README.md`](https://github.com/axisvela/praxo-core/blob/main/spec/README.md)
规范规则与[兼容政策](compatibility-policy.md)。可选 Profile 不能绕过 Wire、parity 或
conformance 审查。
