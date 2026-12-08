# Tutorial 整体规划

按行业、语言、场景和能力浏览[教程与场景总目录](tutorial-catalog.md)。总目录统一收录
原有主题、100 个候选目标、应用教程、指南、recipes 和机制示例，分别计数。
本页记录交付标准与限定验证，不再重复维护一套库存和各条目的 CI 待运行标签。

**状态：** 公开规划参考，2026-11-25。候选语言/场景分配均已有基础切片。
教程 CI 在 `dfdfd558`、[运行 45537631891](https://github.com/axisvela/praxo-core/actions/runs/45537631891)
通过，取代之前的待运行状态，但不改变本地工具链限制。这不是发布排期、独立采用，
也不承诺全部语言具备全部能力。100 个完整目标仍无已记录的端到端参考应用；
切片按自身有界范围独立验收。

[参考应用组合](../project/status/delivery-history.md#reference-application-portfolio)记录早期 PHP、Java、
Elixir/Erlang、Go、C++/Rust、COBOL、Julia、Ruby 的选择顺序，不是当前扩展排期。
当前方向以维护为主；新增仍可按既有贡献门禁推进。复用有用切片，证明宿主生态和运行时集成，
而非再次证明该语言能实现通用 Agent Loop。

## 规划位置

| 层级 | 位置 | 用途 |
| --- | --- | --- |
| 公开方向 | [路线图](../project/planning/roadmap.md)；本页记录教程标准 | 当前方向、限定标准与证据链接 |
| 唯一库存 | [教程总目录](tutorial-catalog.md) | 生成的场景、语言与源码入口 |
| 各语言入口 | `language/<language>/Tutorial/README.md` | 运行时依据、命令和逐教程限制 |
| 参考应用 | `language/<language>/application/README.md` | 宿主集成、安装/运行命令、证据与限制 |
| 执行细节 | 内部 `PRAXOVELA-EE/docs/praxo-core/planning/shared-business-tutorials.md` | 顺序、验收、运行记录和产品事项 |
| 共享业务 API | [agent-tutorial-services](https://github.com/axisvela/agent-tutorial-services) | 合成契约、fixture 和本地服务测试 |
| 证据 | [验证证据](../project/evaluation/verification-evidence.md) | 准确 revision、范围和限制 |

`Tutorial/` 与 `language/go/examples/` 并列。参考应用统一放在
`language/<language>/application/`，不进入生成的教程目录；它们以宿主集成为目标，
不是教程切片。目录存在仅证明源码覆盖，不代表完整宿主集成或验收。既有机制示例保持发布路径。业务 API 留在 Core 和 `spec/` 之外，
属于教学契约，不是框架兼容性承诺。

## 语言选择门槛 {#language-selection-gate}

[语言适配教程设计](runtime-scenario-design.md)记录 V、D、Haskell、OCaml、Erlang、Julia、
Octave、COBOL 和 Zig 的有界路径。这些可供参考应用复用，不等于完整应用。

基础入口已交付一轮。保留准确、有用的示例，用复现和实际反馈选择深化方向。
基础示例不以具名消费者或已证明的生态优势为发布前提；参考应用则必须实际使用宿主或依赖，
不能由通用回调宣称生态价值。

每个新增或实质修改的教程必须包含 `Why this language and runtime?` 小节，回答：

- **选择依据：** 什么既有宿主、依赖、部署约束或消费者支持保留此运行时？
- **已演示适配：** 哪条可执行代码与测试实际使用该集成，而非未来设想？
- **适用条件：** 什么应用条件下值得参考？
- **不适用条件：** 何时简单工作流、其他运行时或外部编排更合适？
- **证据边界：** Core 集成、已运行的生态集成，还是独立消费者复现？

语言说明描述运行时、并发、类型、工具链、平台或库的权衡，而非只有 Core 接线。
将语言特点与集成说明分开，不编造性能比较或绝对优势。缺少该小节的既有教程仍未完成
运行时适配评估。

固定 JSON、通用回调和脚本模型只证明 Core 集成。编译不证明低延迟、小体积、安全、
形式正确性或受监管场景适用性。既有宿主可解释示例价值，但不证明语言独特优势。
不为填满矩阵复制第二语言，需先有不同宿主、依赖或部署问题与可测试成果。
OTP 需要故障恢复测试，Flutter 需要真实入口，规则语言需要解析/求值和反例，而非预置结论。
这是声明质量门槛，不要求批量深化无人使用的教程。

## 场景地图

[参考应用组合](../project/status/delivery-history.md#reference-application-portfolio)记录历史宿主选择与
剩余验收缺口；现有源码、能力和范围由[总目录](tutorial-catalog.md)索引。八项历史选择均已有源码，
不代表已完成完整 Laravel、Spring Boot、Rails 等宿主集成。后续工作由实际消费者需要与复现反馈选择，
不按早期组合顺序推进，也不要求扩充语言矩阵。

## 扩展场景目录

[100 个智能体场景](agent-scenarios.md)涵盖十六大领域、稳定 ID 与候选语言。
100 个目标均有相关切片，但完整目标无已记录端到端参考应用，也无普遍跨语言 parity 保证。
原有主题仍作为发现分组，不另建交付 backlog；源码与限定范围以生成目录为准。

| 场景 | 主语言/生态 | 选型问题 |
| --- | --- | --- |
| 知识问答与文档助手 | Python、TypeScript | 检索、引用和结构化回答 |
| 客服与联络中心 | TypeScript、C# | Web/SSE、服务身份和审计 |
| 营销内容与分群 | Python、R | 内容工作流与原生分群统计 |
| 办公效率 | Python、C# | 既有文档或办公宿主 |
| 销售 / CRM | C#、TypeScript | 应用认证与业务 API |
| 理财 / 零售金融 | Java、R | 服务边界和计算风险证据 |
| 保险理赔 | Python、Java | 文档证据与人工复核边界 |
| 采购 / ERP | Java、C# | 既有企业服务与权限 |
| 工厂 / 制造 | C++、Rust | 实际设备 SDK 或边缘 transport |
| 工业自动化 | C++、Rust、Octave | 设备接入与信号分析 |
| 消费电子 | Lua、C、Rust、Zig | 既有宿主和资源限制 |
| 机器人 | C++、Rust、Julia | 仿真器、设备 transport 与数值依赖 |
| 物流 | Go、Java | 事件服务和应用自有恢复 |
| 能源 / 电网 | Rust、C++、Julia | 边缘接入与可执行优化 |
| 安全 / SOC | Go、Perl、PowerShell | 服务、原生日志与 Windows 运维 |
| 医疗排班 | C#、Java | 身份、复核和预约边界 |
| 法律 / 合规 | Python、R | 引用与证据，不是法律结论 |
| 教育 / 辅导 | TypeScript、Python | Web 入口与有界教学内容 |
| 媒体 / 内容 | TypeScript、Python | 流式与明确发布权限 |
| 旅行 / 预订 | TypeScript、C# | 库存、复核和预订效果 |
| 零售 / 电商 | TypeScript、Java | 既有店面与订单 API |
| 数据平台 | Python、R、Julia | 原生计算和附证据报告 |

### 场景选择规则

- 按宿主/运行时、工具与具体任务选型，不按示例数量。
- 基础切片保持有界、确定性、无凭据，并有拒绝或失败测试。
- 业务契约与合成数据留在 Core 和 `spec/` 外。
- 身份、持久状态、审批和效果对账由应用负责。
- 消费者证明可复用缺口前不增加 Core API。
- 教程通过只是集成证据，不是采用或生产就绪。

## 当前状态

统一使用绑定 revision 的快照，不逐条重复 CI 待运行状态。`dfdfd558` 的教程运行
`45537631891` 全部作业通过，包含新 Java、Swift、Objective-C、原生编译语言切片、
语言适配路径与共享服务集成。[固定版本工作流](https://github.com/axisvela/praxo-core/blob/dfdfd55873368c921fed29ad201d20986a935866/.github/workflows/ci-tutorials.yml)
定义命令和 runner；通过不延伸到任意后续 revision。

| 证据 | 当前范围 | 仍有限制 |
| --- | --- | --- |
| 基础场景批次 | 源码入口与 `dfdfd558` 教程 CI 通过 | 不是 100 个完整应用、真实模型或独立消费者 |
| 语言适配路径 | V 预检、D 解析、Haskell 规则、OCaml 诊断、OTP 恢复、Julia 调度、Octave 振动、COBOL 对账和 Zig 预算作业通过 | 有界 fixture，不证明生产可用性、求解器认证或硬件安全 |
| Java、Swift、Objective-C | 对应教程在配置的托管 runner 运行通过 | 本地 Windows JVM/Swift 限制仍在，Apple 证据不延伸至所有源码路径 |
| MATLAB/Octave | 共享教程使用 Octave 执行 | 原生 MATLAB 仍未验证 |
| Delphi / Free Pascal | 教程使用 Free Pascal | 商业 Delphi 仍未验证 |
| 共享订单服务 | Python/TypeScript/Java/C# CLI 与 C# Web 接入 loopback 教学后端 | 确定性模型；不建立 Java Web 对真实后端、生产身份或外部采用 |
| 生态原生参考应用 | 八项优先级均在 `language/<language>/application/` 下有源码。PHP Laravel 前驱（7/7）与 AI-native 工作室（9/9）使用 Core 0.8.1，应用 CI 也已在 `45655799714`、`92ba764c` 通过。PHP、Elixir、Erlang、Go、Rust、Julia、Ruby 共有七个托管 DeepSeek `deepseek-flash` 运行。详细本地检查与真实 trace 保留在[验证证据](../project/evaluation/verification-evidence.md) | 源码覆盖不等于整个组合验收。Java 已在 `46018135957`、attempt 2（2026-11-28）限定范围通过托管确定性检查，仅重跑失败作业，其他应用跳过；无本地编译/测试或真实运行。C++ 在 `45655799714` 失败，仅静态库构建在 `45720963270`、`f8242fb3` 通过，其他应用作业全部跳过；无 C++ 运行时/真实模型证据。其他应用在早先两次运行中均被跳过，不能视为已验证。Go 使用本地 module replace，Rust 使用本地 path 依赖，不是 registry 安装。Elixir Hex 本地受 CA 阻塞；Erlang/COBOL/Julia/Ruby 使用源码运行时；COBOL 无捆绑 live transport。无 Drupal、真实支付、生产身份、独立消费者或生产部署 |

七个托管参考应用运行不验证 #31 单独跟踪的发布包 starter 托管端点路径。
应用 CI 按路径过滤，`45720963270` 整体成功不是全部应用通过。

之前本地记录与 CI 失败保留为历史证据，后续通过不抹去失败。
准确运行和范围见[验证证据](../project/evaluation/verification-evidence.md)。CI 不证明真实 Provider、
公共托管业务服务、生产就绪或独立采用。

## 共享业务服务

公开 MIT 后端 [agent-tutorial-services](https://github.com/axisvela/agent-tutorial-services)
在 loopback 运行，无托管端点。Python、TypeScript、Java 和 C# 共享合成订单契约，
保留各自原生 Core、工具、策略和模型 Adapter。CI 固定公开后端提交，不需要私有 token。
原 `demo-repository` 保持私有，不将业务服务代码复制进 Core 或 `spec/`。

## Tutorial 交付标准

1. 明确任务、非目标和运行时选型依据。
2. 不需 Provider 凭据或公共服务的确定性模式。
3. 复用相同工具的可选真实模型路径；缺失时明确说明，不暗示已验证。
4. 拒绝或依赖失败检查，无意外副作用。
5. 应用自有身份、持久化、审批和效果对账边界。
6. 准确安装/运行命令、预期输出和非零失败行为。
7. CI 可执行测试入口与固定依赖版本。
8. 源码、本地、CI、真实 Provider、独立复现分别记录。

参考应用额外要求真实宿主入口、有用端到端任务和独立可运行的真实模型路径，
按路线图验收。不为应用专属逻辑扩大 Core 或 wire API。

## 下一步

维护既有路径；后续宿主深化由消费者需要驱动，不承诺执行历史组合顺序。

1. 维护既有路径，按消费者需要与复现反馈选择宿主/验收缺口。保留已记录的 PHP Laravel 与 Java 结果；Java 的限定范围通过不是真实模型或整个组合验收。
2. 使用宿主真实服务、身份和业务边界，分别公开确定性与真实模型命令。
3. 验证拒绝、依赖失败和运行时行为，再获取消费者复现和持续使用证据。
4. 用有界选型基准发现路径阻力，不把基准作为参考应用交付的前置条件。

保留有用基础切片。新增宿主深度用于验证生态价值，不增加语言数量，也不要求重写所有教程。
