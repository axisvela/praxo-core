# 嵌入方式与执行 Profile

**设计起点：2026-11-08；源码边界核对：2027-01-01。** 一个 Agent Execution Kernel，一条 Core 版本线，三个集成层次。
它们不是三个 Kernel、发行包、构造器开关或新增公共 API；本设计不改变默认行为、Wire schema
或语言支持承诺。

各框架实现和适配器独立版本化，不新增 Profile 专属发行线。

| 层次 | 当前状态 | 选型 |
| --- | --- | --- |
| Standard Embedding | 现有嵌入方式。当前 30 个活动 Core 源码绑定默认执行 `0.5.0` 的 `GOV-01..05`（可按实现规则显式 `legacy`/`AllowNoPolicy` 退出）；COBOL 绑定 `0.4.0` 治理 | 嵌入循环并显式配置所需控制；可选控制仍取决于应用 |
| Governed Execution Profile | 验收设计提案；已有部分集成证据 | 要求显式授权、操作绑定和故障处理 |
| Embodied Integration Profile | 设计提案；AKROVELA 已选定；P1/F5 与 E1-E8 已通过；G1-G8 适用门禁通过（G2/G6 仿真不适用）；尚无已接受 P2/P3 运行 | 为已选定具身消费者增加远程动作与观测要求 |

Go 参考实现是行为起点，其他语言需分别声明控制能力与证据；同名层次不代表语言能力对齐。
参见[契约与证据状态](../project/status/contract-status.md)。

## Standard Embedding

活动共享源码契约为 `0.5.0`，COBOL 保留 `0.4.0`。已实现的策略、审批完整性、
关联与受治理委派不是提案；下方更广的部署验收 Profile 仍是设计要求，
不是认证产品、新 API 或全语言验收。消费者证据保留原版本和日期。

Standard Embedding 命名现有普通嵌入方式，不是新的认证 Profile。应用使用现有 Agent、Model、
Tool 接口，配置预算和可选控制，负责部署与外部效果。

| Core 实现什么 | 测试验证什么 | 消费者必须提供什么 |
| --- | --- | --- |
| 局部模型/工具循环、已配置的 Policy/HITL、事件与取消 | 声明范围的单元/向量行为及发布包消费者 fixture | 模型适配器、工具、凭据和任务所需控制 |
| Session/Checkpoint 与 Sandbox 契约 | 指定测试的序列化、恢复/适配器行为 | 持久存储、效果对账与真实执行隔离 |

### 跨语言默认治理 vs 部署 Profile（不是一回事）

**“默认治理”已在跨语言规范中生效，但 Governed Execution Profile（G1–G8）绝不是默认开启的。**
在活动 `SPEC_VERSION` `0.5.0`（`spec/execution/requirements.md`）下，`GOV-01..05` 跨语言规定：
缺 Policy 默认拒绝（除非显式独立退出）、必须显式工具范围（未配置拒绝、显式 None 为 0 工具）、
AllRegistered 在组装时快照、直接运行入口强制冻结配置，且 Policy 与范围退出互不影响。
`0.5.0` 新增的 Execution Correlation Profile（`spec/contract-0.5.0/`）提供 run/action/attempt/revision
关联，不证明身份真实性或审批有效性。

当前 31 个 Core 实现中，30 个源码绑定为 `0.5.0`（PowerShell 通过共享 C# Core 继承，Swift、OCaml 保留各自平台/运行器范围限制），
COBOL 绑定受支持的 `0.4.0`。**源码中没有统一的 `contract05` 包/命名空间**：规范 ID 用版本号，
实现入口按语言惯例分布——Go `agent.New`/`NewGoverned` + `ToolScope`（或具名 `AllowedTools`；`Policy == nil` 单独出现不算显式退出，须显式 `AllowNoPolicy`，只有 legacy 路径把空 `AllowedTools` 当作不限制），Python 受治理 `AgentOptions`（`legacy=True` 退出），
TypeScript `legacy: true`，Java/Rust `AgentOptions.legacy` 等，见[契约演进](contract-evolution.md)和各语言矩阵。
已发布注册表包可能落后于源码，消费者必须核对所安装包的契约绑定与构造器默认值。
`GOV-01..05` 默认治理只覆盖 Core 局部强制点，不等于完整 Governed Execution Profile（G1–G8）验收，也不等于部署安全。

从[消费者 Starter](../getting-started/index.md)和[采用指南](../getting-started/adoption.md)
开始，固定实际包版本；接入真实 Provider 后仍保留确定性允许/拒绝测试。

## Governed Execution Profile

这是叠加在 Standard Embedding 上的集成验收契约，不是另一套循环。详细要求见
[Governed Execution Profile](governed-execution.md)：必需 Policy 与显式范围、可信调用者与资源绑定、
最终操作及审批绑定、必需依赖故障处理、上下文信任、效果恢复。

Core 执行已配置的 Hook 与生命周期检查；消费者拒绝缺失必需配置，并提供身份验证、按需持久审批/
证据、执行隔离和权威业务状态查询。Policy Hook 不能限制同进程恶意代码。必需证据故障必须有明确
策略；业务提交后的证据失败不得导致盲目重做效果。

发布包治理测试、身份和长时操作配方只证明各自断言，不证明通用 Profile 已实现、生产身份真实、
审批持久或完整部署安全。没有 `Profile: Governed` 开关或认证。

改进提案是消费者拥有的统一装配入口、结构化配置和依赖校验，而不是布尔安全承诺。
入口选择 G1-G8 义务，在暴露或执行前拒绝不完整装配，不回退更弱的装配或旧宽松默认值。
Core、Effect PEP、远程权威和部署仍各自执行约束；配置校验与集成行为验收分别记录。
见[统一装配设计](governed-execution.md)，它不是已实现的复用包或 Core 新构造器。

## Embodied Integration Profile

这一领域集成提案增加治理验收要求，不替换或弱化它们。
[Embodied Integration Profile](embodied-integration.md)定义远程提交、反馈、观测新鲜度、
取消确认与效果验证。AKROVELA 已选定为消费者，并像 PRAXOVELA 一样将 PRAXO-CORE 作为产品
组件嵌入；本地 ROS 2 bridge、F5 仿真范围与 E1-E8 确定性/本地组件矩阵已通过，G1-G8 适用门禁通过
并存在 G2/G6 仿真不适用。真实 ROS 2/Gazebo 执行、独立验证者与已接受的 P2 运行仍待就位，之后才可称为
实验性实现。

[试点计划](../project/planning/embodied-pilot.md)拟通过既有接缝交付消费者示例、单个中间件实验适配器和
消费者局部操作/观测协议，复用治理装配并要求 G1-G8 加 E1-E8。新集成协议不自动成为
Core API 或共享 Wire；晋级依赖消费者证据与兼容审查。

工具今天就能调用机器人服务，但不表示满足该提案。调用成功或仿真通过均不证明硬件安全、实时控制、
认证隔离或急停行为。

## 选型与组合

| 需求 | 起点 |
| --- | --- |
| 本地助手或确定性工具循环原型 | Standard Embedding，显式选择控制 |
| 受保护企业工具或租户敏感操作 | 治理验收设计，加消费者提供的执行与证据 |
| 机器人或具身服务集成 | 治理要求，加具身设计和有边界的消费者试点 |
| 持久分布式工作流或安全控制器 | 外部工作流/执行/安全权威；三个层次均不提供这些服务 |

这些层次不是互斥运行模式或安全评分。更强名称不会自动产生外部控制。明确缺失要求与不支持能力，
不得静默退回 Standard Embedding；同时保留普通嵌入路径。

## 声明与兼容性

[Execution Correctness Suite 提案](../project/planning/execution-correctness-model.md)按 EC-D、EC-I、EC-O
轨道定义失败边界验收。它是清单，不证明任一 Profile 已实现或已通过。

限定集成评估需记录层次/设计 revision、包版本与工件哈希、消费者场景、各要求的执行组件、配置、
实际测试结果和剩余缺口；区分已实现控制、fixture、提案与未验证部署属性。记录不是新 Wire 格式或证书。

Go 的 `agent.Profile` 只是可选的非安全运行默认值结构（`SystemPrompt`、`ToolChoice`、`MaxSteps`、
`MaxTokens`、重试/上下文默认），只有显式赋给 `Options.Profile` 才生效，不包含 Policy 或工具范围字段，
更不是 Governed Execution Profile 开关。`model.ProviderProfile` 描述模型能力，workspace runtime profile
描述适配器能力；它们均不是执行 Profile 证明。

### `contract04` 是历史命名，不是契约版本门禁

`contract04`（以及各语言 `*04*` 符号名）源于 `0.4.0` 引入的治理/配置/委派组件；在 `0.5.0` 下这些组件被保留并绑定到
当前 `0.5.0` 源码版本，而 `0.5.0` 的执行关联通过普通 `Agent`/correlation API 提供，没有 `contract05` 命名空间。
因此看到 `contract04` 不代表该实现只支持 `0.4.0`。把 `04` 写进公开 API 名称是设计失误；无版本入口
（统一 `governed_delegation` 命名族，以及独立的配置/MCP 无版本命名空间）和尽早替代 `contract04` 已列入
[roadmap 当前优先项 P0](../project/planning/roadmap.md)。

优先复用接口。未来晋级共享 API/Wire 仍需明确消费者、负向测试、兼容评审、适用的规范性 `spec/`
更新、parity/conformance 与消费者验证。Profile 名称不能绕过要求，也不产生独立发行线。
