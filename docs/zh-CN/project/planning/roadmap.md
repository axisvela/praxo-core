# 公开路线图

[100 个智能体场景目录](../../getting-started/agent-scenarios.md) 将十六大领域映射到有界切片与
全部 31 个现有 Core 条目的候选分配。这是规划覆盖，不是 100 个应用已实现或跨语言 parity
保证。Ruby SE-07 FinOps 切片本地源码测试及 `dfdfd558` 教程 CI 通过，无云写入或真实
模型验证。

根公共部分发布：`2.24.0`（根标签 `v2.24.0` 与 GitHub Release Latest 已发布）；Go 参考源码/模块发布：`2.27.0`（源码 `go/v2.27.0` 与模块 `v2.27.0` 均有 GitHub Release；2027-01-01 核验 proxy 与隔离消费者）。契约 `0.5.0` 已激活。

## 当前源码与分发

**状态核对：2027-01-01。** 活动源码契约为 `SPEC_VERSION` `0.5.0`。
Go `agent.New` 要求显式工具范围；缺少 Policy 时拒绝，除非显式设置 `AllowNoPolicy`；`NewLegacy`
在迁移期间保留旧默认值。参见[治理迁移说明](../release/migration-governance.md)。

`v2.24.0` 根标签与对应的 GitHub Release（Latest）已发布（2026-12-25 核验），仍为最新根公共部分
发布，既有标签保持不变。`go/v2.24.0` 是 2026-12-24 激活 `0.4.0` 时的 Go 源码发布，此后 Go 源码/模块
发布已独立推进到 `go/v2.27.0` 与 `axisvela/praxo-core-go` 上的模块 `v2.27.0`。Go 参考实现已移动到 `language/go/`，模块路径为
`github.com/axisvela/praxo-core-go/v2`；旧模块路径冻结在 `v2.19.1`，新的 Go 模块
发布由 `axisvela/praxo-core-go` 仓库发布。全部 30 个已发布 Core 框架实现均绑定 `0.5.0`
（当前源码元数据）；其 30 个新的 minor 源码标签已推送至 origin；此前 Core 源码
标签仍为历史绑定。COBOL 仍绑定 supported `0.4.0`。C 补丁 `c/v0.30.1` 保持不可变历史。C 另有补丁 `c/v0.30.1`，`c/v0.30.0` 保持不可变。
Go 模块 `v2.27.0` 于 2027-01-01 通过隔离公开包消费者检查；PyPI/npm `0.28.0` 消费者证据仍为历史记录，不验证所有较新包。
MATLAB 共享代码在 GNU Octave 11.3.0 下验证，原生 MATLAB 仍未验证。12 个已发布 Bridge/Sample
条目携带新 `0.4.0` 标签，旧 `0.2.0` 绑定保留为历史，六个 planned 条目尚无发布绑定。
全部 30 个活动 Core 实现对当前 0.5.0 绑定声明公开配置/MCP、受治理委派与执行关联；COBOL
与历史标签保留各自记录的较早范围。
参见[发布绑定覆盖](../status/contract-status.md#release-binding-coverage)。

版本流相互独立：根 `VERSION` 与根 `vX.Y.Z` 标签表示 praxo-core 公共部分版本；Go
源码在本单仓库中使用 `go/vX.Y.Z` 标签；Go 模块发布在 `axisvela/praxo-core-go`
上继续使用无前缀 `vX.Y.Z` 标签。各语言注册表发布仍分开处理并记录在
[语言发布索引](../../languages/registry-status.md)；Java `java/v0.29.0` 已有 JAR/Release 资产，且已记录 Maven Central `0.29.0` 发布。源码版本与注册表版本仍是独立声明。源码版本、源码标签、
Release 资产、注册表可获取性和消费者验收是独立声明。
参见[支持政策](../../languages/support.md)与[状态报告架构](../../contributing/status-reporting.md)。

本快照中的 [#30](https://github.com/axisvela/praxo-core/issues/30)、
[#31](https://github.com/axisvela/praxo-core/issues/31)、
[#32](https://github.com/axisvela/praxo-core/issues/32)、
[#33](https://github.com/axisvela/praxo-core/issues/33) 和
[#34](https://github.com/axisvela/praxo-core/issues/34) 仍开放。
下一项成果是所选框架实现通过验收的维护基线与一条完整参考应用路径，不是继续增加语言或
API 数量。独立消费者证据继续单独跟踪。

## Go 2.14 已发布

本节记录 `2.14.0` 的历史发布，不描述当前源码默认值。

1. `v2.14.0` 包含授权快照、有界上下文读取、插件限制、子 Agent 取消、有效调用历史和
   可选 KELIVELA 适配器源码。
2. workspace 与 KELIVELA 适配器 `v0.1.0` 标签已发布。无 replace 的消费者已解析标签，
   并通过 allow/deny 与清理验证。实际 provider 兼容性和隔离强度仍未验证。
3. 继续下文采用优先级，不扩张框架实现或 API 数量。

`2.14.0` 未增加根 sandbox 公开 API，保留当时的 `SPEC_VERSION` `0.2.0` 契约和治理
默认值。这是历史说明，不描述 `2.16.0` 源码默认值，也不表示提议的 Profile 已完成。

本路线图按开发者成果组织：判断是否适用、跑出有用结果、完成真实原型、嵌入应用，
最后再加固具体集成。它不是交付排期、产品路线图，也不表示所有语言实现都支持每项能力。

## 相关页面

- [交付历史与应用状态](../status/delivery-history.md)：记录已交付阶段、应用状态和采用证据。
- [契约状态](../status/contract-status.md)：记录当前契约与证据快照。
- [验证证据](../evaluation/verification-evidence.md)：记录准确运行与限制。

## 下一阶段方向

**决策：2026-12-08。** 项目进入维护导向；独立版本化的框架实现分别迈向 `1.0`，Go 继续现有
`v2` 模块线。维护优先处理安全、正确性、兼容性、依赖更新与可靠分发，不表示所有框架实现
已稳定、当前发布验收已完成，也不禁止有真实价值的新能力。

当前稳定化边界是已绑定活动 `SPEC_VERSION` `0.5.0` 的所选框架实现的声明范围维护验收、
制品验收与升级验证。
[0.4.0 契约](../../reference/contract-0-4.md)已激活审批完整性、
可移植配置/MCP 声明及受治理委派（在各自声明范围内，具名第一方消费 owner 为 `praxo-core`）；
未迁移发行版仍绑定保留的旧契约。托管外部采用与注册表发布与
[当前维护基线证据](../evaluation/maintenance-baseline.md)分开记录。
按实现应用 [Framework 1.0 准入清单](../status/compatibility-policy.md#sdk-1-0-readiness)；本决策不
批量提升版本、不新增 SLA，也不改变成熟度。外部采用与生产部署是独立里程碑，不是维护
或 `1.0` 的统一前置条件。下方早期规划更新保留为历史背景；应用扩张顺序以当前优先项为准。

**就绪更新：2026-12-27（对 `0.27.0` 的历史评审）。** [STAB-01 至 STAB-09 就绪评审](../evaluation/maintenance-baseline.md)
记录 Python `0.27.0` 与 TypeScript `0.27.0` 在其声明的 `0.4.0` 范围内已具备单独
`1.0` 发布决策条件。本次评审不提升版本号、不发布包，也不创建 SLA。Go 保持
`v2.x.y` 模块线。Java 源码门槛已完成，Maven Central `0.27.0` 分发仍延后。发布执行、
注册表抓取与独立采用仍是独立里程碑。本段保留为 2026-12-27 对 `0.27.0` 的有日期评审记录，
当前 `1.0` 规划以下方 2026-12-30 基线决定为准。

**基线决定：2026-12-30（历史决策背景）。** Python `0.27.0` 与 TypeScript `0.27.0` 的 2026-12-27 STAB
全过保留为该版本的历史“ready for a separate 1.0 release decision”评审记录，未发布 `1.0.0`。
该决策时的 `0.28.0` **不是已批准的 `1.0` 候选版本**：它在 `0.27.0` 评审后加入了只读执行关联和
策略/委派生命周期收紧，而项目紧接着将激活契约 `0.5.0`（Execution Correlation Profile）、
引入跨进程传播并移除旧 `SubagentManager`，收敛到统一受治理委派引擎；若现在发 `1.0.0`，
紧接着的公开 API 移除会立即迫使 `2.0.0` 破坏升级。因此正式决定：**下一次 `1.0` 就绪评审
放在 `0.5.0` 与统一委派引擎落地后的稳定 API 基线上**，对各实现独立评审；当前 `0.28.0`
只按维护基线做回归与已发布包消费者核验。Java 2027 年初 Maven Central 目标不再固定为
`0.27.0`（已被 `java/v0.28.0` 取代），而是发布窗口选定的稳定 Java 版本（最低 `0.28.0`
或其后已评审候选版本）；在该不可变 Central 载荷被抓取并复验前 STAB-07/08 保持 `pending`。

**当前跟进：2027-01-01。** 契约 `0.5.0`、跨进程关联与统一受治理委派基线已在声明源码范围落地。
Python/TypeScript `0.29.0` 需要按实现重新进行 STAB 评审，不能继承 `0.27.0` 的批准。
Java Maven Central `0.29.0` 已发布，但新 Central 载荷的 STAB-07/08 与从 `0.20.0` 升级的验收
必须另行记录。下一步仍是所选包及升级验收和 Spring Boot 参考路径，不是继续增加语言或契约扩张。

**规划更新：2026-11-13。** 当前首要目标是缩短从发现框架到做出有用项目的路径。
新用户不需要先理解完整规范、证据分类、跨语言矩阵或高级执行 Profile，才能开始开发。

**规划更新：2026-11-16。** 下一阶段重点是证据深度和第一条可用路径，而不是增加语言
条目。第一条路径是五分钟嵌入，治理验收是第二步。公开声明区分契约完成、Adapter 可用
和集成已验证。Go 源码提交 `73da5139` 已将记忆召回移出 system 角色，`2.9.0` 与 `2.10.0`
已包含该修复；`2.8.0` 仍使用旧角色。该修复不防止所有提示注入，也不代表全部框架实现具有相同行为。
工具参数在编辑后仍重新授权。

**规划更新：2026-11-20。** `2.10.0` 记录各声明语言的 provider SSE streaming
和进程插件宿主。C/C++ 的 vcpkg、Conan Center 和 xmake 配方已准备并提交上游；
上游 PR 不等于 registry 发布或安装证据。分发工作不追求语言数量：外部项目完成
安装并跑通 allow/deny 后，才算采用。

**规划更新：2026-11-22。** 文档现在统一为“阅读导览”中的一张任务到路径表；语言入口
按开发者今天能构建什么分组；示例目录已有第一轮源码深度审计；消费者测试模板已加入
各语言起点。这些只关闭内部文档缺口，不关闭外部证据缺口。独立五分钟计时、托管端点
验证、外部消费者选定路径和 Registry 安装验证仍然开放，分别记录在
[#30](https://github.com/axisvela/praxo-core/issues/30)、
[#31](https://github.com/axisvela/praxo-core/issues/31)、
[#32](https://github.com/axisvela/praxo-core/issues/32) 和
[#33](https://github.com/axisvela/praxo-core/issues/33)。仓库自维护 fixture 不能替代
外部证据。

PRAXO-CORE 继续定位为**可治理、可嵌入的 Agent 执行框架**。路线图优先完整可运行的
应用路径和清晰集成边界，不追求语言、Adapter、Profile 或测试数量。既有系统和受约束
运行环境是主要集成目标；新增语言 Kernel 或 Adapter 仍需要明确消费者、维护者和真实
部署路径。

### 规划原则

**规划更新：2026-11-25。** 基础场景入口已完成一轮交付；[总目录](../../getting-started/tutorial-catalog.md)
区分相关切片与完整应用。教程 CI 在 `dfdfd558`、运行 `45537631891` 通过，这是绑定 revision
的 fixture 证据，不是外部采用。下一步以生态原生参考应用为主线，选型到验证测量服务于应用路径，
不是另一轮语言数量扩张。发现材料已具备，但对无辅助选型的影响仍只有既有受限试点记录。

**规划更新：2026-11-24（基础入口阶段）。** 场景广度不能证明语言适配性。当时优先批量完成
基础场景入口、推广和吸引用户，再根据使用反馈优化。每个入口保持准确边界，
按[语言选择门槛](../../getting-started/tutorial-plan.md#language-selection-gate)
评估现有映射。优先提供准确的选型说明和可复现的起点。宿主集成的深化由明确消费者
或具体使用反馈驱动，不要求批量深化尚无使用需求的教程。
简短诚实的选型说明即可支持基础示例发布，不把深度生态集成设为前置条件。
通用脚本化 fixture 只作为 Core 集成示例，不证明该语言更适合某个行业任务。
选择依据必须区分既有运行时约束与已演示的生态能力，并说明何时不应选择该运行时。

- 先让程序产生有用结果，再解释底层契约。
- 从已发布包和常见本地或托管模型端点开始。
- 首次路径只保留一个最小拒绝检查；完整矩阵和故障演练后移到加固阶段。
- 新能力先使用示例、配方和可选 Adapter，不先扩大 Core 公共 API。
- 只有真实消费者证明可复用缺口后，才增加共享 API。
- 凭据、身份、持久状态、隔离和产品数据始终由嵌入应用负责。

### 有界递归自我改进（提议）

先用离线 Go 配方验证文档结构化抽取，对比基线与仅修改任务说明或示例的候选。复用现有
运行生命周期、显式工具范围和授权策略，以及运行结果（输出、Run ID 与用量）。Core
只负责单次运行，迭代预算、候选版本和晋升由嵌入应用负责。只有经过外部审批且已生效的
配置才能成为下一轮基线。不要用 checkpoint 充当实验账本或审批存储。

用 fake model 检查两轮基线承接、拒绝回归或越界改动，以及预算耗尽时停止。这些检查只
验证配方的控制流程，不证明质量提升。真实任务的收益需要独立评估。
[TEKMOVELA](https://github.com/axisvela/tekmovela-open) 是可选的外部独立验证集成，不是
Core 依赖。配方不需要修改公共 API 或 `spec/`；只有真实消费者证明单次运行层存在可复用
缺口时，才考虑改动框架。这不代表功能已交付、具备跨语言覆盖或已验证互操作。

## 语言范围

本路线图适用于整个 PRAXO-CORE 家族，而不只针对 Go 参考实现。Go 定义规范参考行为，
各语言 Core 以独立版本和符合本语言习惯的 API 发布。以下阶段描述共同的开发者路径；
具体语言可用性、安装方式和功能覆盖以[语言实现矩阵](../../languages/index.md)和
[支持政策](../../languages/support.md)为准。

| 范围 | 语言 | 路线图要求 |
| --- | --- | --- |
| 参考实现 | Go | 定义共享行为并引领参考示例 |
| 独立 Core 实现 | 矩阵中的 Core 框架实现 | 共享采用阶段，并在可行时提供可运行的 Provider、Tool 和集成路径；运行时和生态限制按语言记录 |
| 其他已声明实现 | 矩阵中的其他语言，以及 Bridge 和 Sample 条目 | 使用对应语言文档并明确差距；不承诺每个示例或功能都可用 |

路线图不要求所有语言同时发布所有示例，但要求面向用户的路径明确标注目标语言和包，
不能把仅在 Go 中成立的行为表述为跨语言保证。语言数量不是目标：`complete` 只表示
契约完成；Adapter 和集成层见[适配器状态](../../languages/adapter-status.md)。

这些是技术覆盖分组，不是投入优先级或支持 SLA。消费者需求可以使任一分组中的实现
获得优先投入，但不会改变其声明能力或证据等级。

长尾语言工作按市场实验评估，而不是按语言数量扩张。首批候选是用于现有 Windows
自动化的 PowerShell、用于仿真工作流的 Fortran、用于既有业务系统的 COBOL，以及
用于既有应用的 Delphi / Free Pascal。每项都需要明确消费者，并证明嵌入式 Core
比外部编排更适合真实任务。契约通过或包发布不等于采用。

### COBOL 批处理异常审阅

- 保持主批处理确定性，且不等待审阅完成。先运行[批处理异常审阅示例](https://github.com/axisvela/praxo-core/tree/main/language/cobol/examples/batch-exception-review)，
  检查 worker 慢响应或不可用时，正常输出不变、异常记录保留、审阅不提交业务写入。
- 有具名使用方后，再比较使用 Core 的独立 COBOL 审阅步骤与不在主批嵌入 Core 的外部
  worker。记录批窗口是否达标、异常积压及恢复情况、接入成本。除非将策略和工具逻辑留在
  COBOL 能解决已证实的问题，否则优先外部 worker。示例不是生产证据。

## 采用路径

| 阶段 | 开发者成果 | 当前状态 | 下一项成果 |
| --- | --- | --- | --- |
| 0. 判断 | 知道 Core 是否适合，以及该选择哪种语言和路径 | 已有概览、对比、非目标说明，以及“阅读导览”中唯一一张任务到路径表；首页与概览均链接到该表。语言入口按今天能构建什么分组 | 在外部引导中使用该表并记录断点；保持语言入口与 Registry 状态一致 |
| 1. 运行 | 安装发布包、连接模型、注册一个工具并得到有用结果 | 已有发布包确定性 Starter 和真实模型示例；五分钟完成尚未经过独立计时。注册表状态单独记录在语言支持页面。live-model 指南已覆盖端点、模型 ID、凭据、超时、Tool Schema 和平台排错。Go、Python、TypeScript、C# 与 Rust 已记录本地 Ollama 工具调用（C# 与 Rust 通过构建后的二进制），但此 starter 路径尚无托管验证记录；另有七个参考应用的托管真实模型运行，不是 starter 路径验收。本地 Java JVM 仍受阻 | 分别记录独立确定性嵌入和真实端点完成情况；starter 托管端点见 [#31](https://github.com/axisvela/praxo-core/issues/31)，独立计时见 [#30](https://github.com/axisvela/praxo-core/issues/30) |
| 2. 原型 | 完成一个包含工具、Streaming、结构化输出、MCP、Workspace 或 Telemetry 的连贯本地应用 | 十三个主题在三十一种语言中有源码入口，目录已按任务分组；第一轮源码深度审计已区分 Core 引用、机制检查和传输中立 Handler，但不证明实际执行。端到端原型教程现包括 Go Workspace Agent 和 Python 结构化输出应用；其他示例多为集成检查 | 将源码深度审计转为消费者选定路径的运行记录；外部验证见 [#32](https://github.com/axisvela/praxo-core/issues/32) |
| 3. 嵌入 | 将 Core 接入现有服务，由应用管理身份、策略、持久化、事件和退出 | 已有厂商中立的 Go/Python/TypeScript/C# 服务和认证身份/策略服务；Go、Python、TypeScript、C#、Java、Ruby、PHP 与 Rust 支持带 provider discovery 的 OIDC/JWKS（Java 示例的 OIDC/JWKS 测试已在 Linux CI 通过，本地 Windows JVM 仍受阻）；31 个已声明实现中有 30 个提供源码级 RFC 7662 introspection 与 RFC 7009 撤销，其中 29 个本地运行验证（28 个原生运行时 + Octave 覆盖 MATLAB/Octave 共享模块），原生 MATLAB 未验证，COBOL 仅记录边界；另有 Python 可选外部策略决策服务、已验证身份与持久 Checkpoint 变体、分档清单，以及连接消息历史、allowlist Store 和操作状态的 Checkpoint 续跑指南 | 将 OIDC/外部身份模式扩展到更多框架实现，为消费者选定的语言补齐 registry 发布，单独记录原生 MATLAB，并为真实消费者验证 Checkpoint Store |
| 4. 加固 | 让具体集成可升级、可失败、可取消、可恢复 | 已有负向、升级、隔离和恢复资产；Go 记忆角色修复已在 `2.9.0` 发布，重试风险测试有本地确定性覆盖。源码审计未发现其他框架实现 Agent 主路径或 Bridge `run`/`event stream` 路径的自动召回。消费者测试模板已加入两轮记忆信任、未知效果重试/对账检查和各语言起点；已对 10 个仓库自维护 fixture 中的 9 个完成运行，本地 Java 超时，这些都不是外部消费者 | 把模板应用到外部消费者；仓库 fixture 不能替代。见 [#32](https://github.com/axisvela/praxo-core/issues/32) |
| 5. 扩展 | 在需要时采用 Plugin、委派、长时操作、Workspace Provider 或具身集成 | 已有应用级委派与 Go 长时操作/Workspace/Plugin 示例；统一受治理委派在 `0.5.0` 下有 30 个活动 Core 源码声明，COBOL 保留 `0.4.0`。当前 Core 源码与分发 tag/Release 均已存在；注册表版本和制品验收单独记录于语言发布索引。旧非受治理 `SubagentManager` 已按有日期的兼容例外移除 | 验证所选实现声明的受治理路径与发布载荷；通用 subagent manager 或应用级示例不证明继承式治理 |

这些阶段表示推荐采用顺序，不是发布门禁，也不要求所有语言同步推进。

## 当前优先项

1. **P0：移除公共 API 名称中的契约版本数字（近期执行项）。**
   2027-01-01 记录决策：把 `04` 放进公共 API 名称（`contract04`、`*04*` 类型/函数）是设计失误——
   契约版本独立演进，而 `0.5.0` 源码绑定已经继续复用这些名称，给消费者升级与理解造成不必要的负担。
   立即生效：新增公共 API 名称**不得包含契约版本数字**，不得创建 `contract05` / `contract06`。近期执行：
   - **尽早提供无版本 facade：** 作为现有引擎的薄封装提供测试覆盖，不重写引擎。受治理委派统一收敛到
     无版本 `governed_delegation` 命名族（Go 为 `governeddelegation`，其他语言按惯例采用
     `governed_delegation` / `governedDelegation` / `GovernedDelegation`）；可移植配置和 MCP 迁入各自
     无版本配置/MCP 命名空间，不并入委派。其余公开 `*04*` 符号也同步映射到无版本等价入口。
   - **文档与 Starter 默认改用无版本名：** 示例、`llms.*`、`REGISTRY.md`、消费者指南和
     `agent-integration.json` 不再把 `contract04` 作为首选入口；`contract04` 仅在兼容/迁移说明中作为别名出现。
   - **按兼容政策与明确时间表退役：** 各实现按自身版本规则在下一合适版本提供无版本 facade
     （遵守 Go v2 兼容规则及 `0.x` minor 迁移规则）并宣布弃用；`contract04` 在公布的弃用窗口内作为别名保留，
     之后仅通过经兼容政策批准的计划版本移除或隔离，并附迁移指南。绝不改写已发布 tag 或不可变包。
2. **P0：建立维护基线。** 优先修复安全与正确性问题，完成所选框架实现的声明范围维护验收，
   以及候选制品 allow/deny、取消、错误与生命周期回归。发布后验证文档中的分发路径；
   标签或注册表收录本身不构成验收完成。
3. **P0：稳定一条参考路径。** 除非具名消费者选定其他既有应用，否则以 Spring Boot
   服务台为当前主线。验证发布包安装/运行/拒绝、真实 Provider 工具调用与宿主集成，记录
   失败与作者协助。Rails、Django、PHP Laravel 与其余组合维持维护，不自动扩张下一宿主。
   独立复现、持续使用和生产采用是不同证据，不是统一发布门禁。
4. **P1：框架实现分别迈向 1.0。** 按[准入清单](../status/compatibility-policy.md#sdk-1-0-readiness)
   审查所选框架实现的 API/行为范围、维护责任、已验证环境、一致性、制品与迁移证据。
   未就绪实现保留 `0.x`，不因 `complete` 标签或包已发布而晋级；Go 保持 `v2` 兼容政策。
5. **P1：维护真实分发与升级指引。** 区分源码、注册表与消费者结果，同步包说明、Coding
   Agent 映射和双语文档。验证上一已发布版本的升级路径；兼容用法保留不改消费者源码的
   检查，有意变更提供迁移说明。纯文档变更不要求重跑整个组合。
6. **P2：仅按已证实需求扩展。** 新 API、语言、Adapter、深化宿主集成与
   [选型实验](../evaluation/adoption-baseline.md)需要具体
   消费者需求和维护能力。LangChain/LangGraph 互操作不证明 Core 治理覆盖外部图。扩大
   Core 前先复用配方；安全修复不等待采用证据。

这些优先项选择少量完整路径，而不是更多孤立功能。一个 Go 示例不能证明其他语言框架实现
的开发者路径同样可用，Registry 下载量也不等于采用。

主流框架实现是基本盘；既有运行时和长尾集成是实验，不是已证实市场。候选宿主包括
Laravel/Drupal、Rails、Spring Boot、Phoenix/OTP、PowerShell 运维、Perl 存量系统、
C/C++ 嵌入、Fortran/R 分析、Rust 网关与 Go 服务。这些是选型假设，不是已交付集成或
市场份额排名。需比较原生嵌入、简单工作流和外部编排的维护/部署成本与持续使用意愿；
竞争者少不证明需求大。保留有用基础切片，不要求每条都深化成宿主集成。

外部定性评分与建议投入比例不是已测量事实或资源承诺。按用户阻力、复现结果、维护能力和
预期学习价值安排工作。共享契约是待验证的技术差异，不是已经成立的竞争壁垒。

## 配置与服务方向 {#configuration-and-service-direction}

[可配置服务设计](../../reference/configured-service.md)保留每份定义一个 Agent，提议由
宿主管理单/多服务目录、不可变 revision，并在各语言原生后端之上提供统一 HTTP 边界。
可配置服务、统一 API 和共享 UI 均为参与实现达到适用的 1.0/稳定基线并通过独立立项
评审之后的长期工作，Go 保留 v2。通过原生 API 直接嵌入并注入应用是现有主要路径，
不依赖 loader、服务或 UI。可复用 UI 属于独立 API 消费者项目，不进入 Core，也不是
后端必需依赖。安全修复优先；
共用协议、多服务验收、客户端/UI 集成和打包消费者证据仍是未完成的设计义务，不代表
服务发布或全语言 API/版本扩张。已有 HTTP 示例不是该协议。

## 参考应用顺序

已移至[交付历史与应用状态](../status/delivery-history.md#reference-application-portfolio)。

## 采用证据

已移至[交付历史与应用状态](../status/delivery-history.md#adoption-evidence)。


## 采用路径稳定后再做

- 仅为增加数量而扩展 Behavior Lab 或兼容矩阵。
- 在没有明确消费者、维护者、真实部署路径和集成证据时，新增语言 Kernel、仓库或大量
  Adapter。
- 在消费者需要崩溃步骤恢复、待处理审批、效果游标或 exactly-once 语义并提供真实恢复
  测试之前，实现 durable execution 模块。
- 每次文档变更后重跑全部历史证据记录。
- 大规模编程 Agent Skill 对比和重复采用实验。
- 为没有活跃消费者的集成补齐全部故障、负载、真实 Provider 和运行证据。
- 在没有维护者和用例时增加语言实现或 Adapter。
- 将具身仿真、硬件或机器人中间件作为通用框架实现目标。

这些仍是有价值的后期工作，但不是首次开发体验。

## 生态边界

PRAXO-CORE 是可复用 MIT 框架，不是产品平台。PRAXOVELA、AKROVELA、其他 AxisVela
产品和独立应用使用相同公开契约，同时拥有各自的状态、身份、策略服务、工作流、网络、
部署与用户体验。

Core 提供 Model、Tool、Policy、Event、Checkpoint、Plugin、Stream 和 Workspace 接口。
它不运营身份提供商、策略决策服务、工作流引擎、效果账本、网络控制平面或托管 Sandbox。
可选 AxisVela 映射见[生态集成](../../integrations/ecosystem.md)。

## 兼容承诺

- 保持 Go 公共 API 精简并维持 MIT 边界。
- 共享 Wire 变更必须显式进入 `spec/`。
- 新增公共包、模块、命名空间和类型名不得包含契约版本数字。`contract04` 计划尽早由无版本名替代，别名保留窗口有界。
- 不仅为简化语言移植或示例而扩大 Go API。
- 允许各语言保持符合本语言习惯的 API；移植不要求镜像 Go 内部实现。
- 在消费者证明可复用 Core 缺口前，优先使用示例和 Adapter。
- 保留已发布 URL，并为破坏性变更提供迁移指南。

参见[兼容政策](../status/compatibility-policy.md)、[Core 支持](../../languages/support.md)和
[语言规范](../../contributing/language-policy.md)。

## 状态与已交付内容

已移至[交付历史与应用状态](../status/delivery-history.md#status-and-delivered-work)。

## 采用阶段

阶段详情已移至[交付历史与应用状态](../status/delivery-history.md#adoption-stages)。
