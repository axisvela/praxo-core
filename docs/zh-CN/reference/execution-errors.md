# 执行错误设计

**状态：** 已在 `SPEC_VERSION` 0.3.0 生效。现有哨兵错误码的身份仍以
`spec/wire/errors.json` 为准。

确切清单为
[`spec/execution/errors.json`](https://github.com/axisvela/praxo-core/blob/main/spec/execution/errors.json)，
标记 `status: active`、`baseSpecVersion: 0.3.0`。它定义契约使用的执行分类。
各 SDK 清单覆盖执行边界与核心错误工厂，不覆盖全部适配器领域。

分类规则由语言中立的
[`spec/execution/error-vectors.json`](https://github.com/axisvela/praxo-core/blob/main/spec/execution/error-vectors.json)
和参考分类器 `scripts/validation/execution_error_classify.py` 执行。向量覆盖取消、
分类保留、隐私投影、deadline、优先级和未知远端降级。向量通过本身不是 SDK
一致性验收结果。

这里的原因覆盖只指分类传播，不证明原生原因链保留。参考分类器只选择主错误分类，
不保存次级异常，也不测试真实事件或指标导出。原生包装、cause 身份、次级错误留存和
运行时隐私仍是独立验收工作。

## 稳定分类

比较错误码，不比较人类可读消息或异常类名称。保留 `AGENT_MAX_STEPS`、
`AGENT_APPROVAL_DENIED` 等已存在编码。各语言使用原生异常、错误链和取消机制，
统一分类操作供返回值、事件、bridge 与监控投影使用。

| 字段 | 含义 |
| --- | --- |
| `code` | 稳定、有限的机器可读原因 |
| `category` | configuration、governance、model、tool、resource、transport、lifecycle、internal |
| `operation` | 有限执行阶段，如 model.generate、tool.invoke |
| `message` | 人类可读说明，不作为兼容性判断键 |
| 本地 cause | 原始错误链，默认不序列化 |
| 受限 details | 白名单诊断字段，默认省略 |

run/session/tool-call ID 是关联上下文，配置错误不必携带它们。
不要求序列化任意异常、堆栈和原因对象。

## 分类边界

覆盖配置缺失、Policy 拒绝、工具越界、审批、模型失败和响应无效、工具不存在和参数
无效、工具执行失败、步数/token/上下文限额、取消/deadline、中间件/hook、事件投递、
流输出、清理与内部不变量错误。

已有明确编码优先于通用包装。用户工具任意异常映射为工具执行失败并保留本地原因；
已知框架错误包装后保留 code。在知道 operation 的边界映射原生取消与超时，不能
因无关嵌套原因误判取消。上游 HTTP 状态与供应商 code 独立于框架编码。
未知远端 code 采用文档化降级，不能把失败改成成功。

目录的 `boundaries` 给出确切 code/operation，`codes` 保留全部 19 个已生效
sentinel。限额归 `resource`；审批拒绝、无效决定、rubric 不通过、工具选择排除、
checkpoint 类型拒绝归 `governance`；缺少审批 handler 归 `configuration`；
结构化输出校验归 `model`；子代理和插件状态及 drain 归 `lifecycle`；插件 inflight
下溢归 `internal`。`HTTP_BODY_TOO_LARGE` 是资源限额，不是通用传输失败。

### 有限新增编码

仅以下 15 个字符串是新增编码。其他边界复用已有 sentinel 或 SDK 编码，不新增同义别名。

| 新增 code | category | 所属 operation / 原因 |
| --- | --- | --- |
| `AGENT_MODEL_REQUIRED` | configuration | run.validate：缺少框架模型 |
| `AGENT_POLICY_REQUIRED` | configuration | run.validate：缺少 Policy 且未独立显式退出 |
| `AGENT_TOOL_SCOPE_REQUIRED` | configuration | run.validate：省略 scope；显式空 scope 有效 |
| `AGENT_POLICY_FAILED` | governance | policy.authorize：授权器执行失败，不是拒绝决定 |
| `AGENT_MODEL_FAILED` | model | model.generate/model.stream：未分类的调用失败 |
| `MODEL_OPERATION_UNSUPPORTED` | model | model.generate/model.stream：请求操作不受支持 |
| `TOOL_ARGUMENTS_INVALID` | tool | tool.validate：调用前参数验证失败 |
| `TOOL_INVOCATION_FAILED` | tool | tool.invoke：未分类异常或已恢复的 panic |
| `AGENT_DEADLINE_EXCEEDED` | lifecycle | run.execute/model.generate/model.stream/tool.invoke：所属 deadline 到期 |
| `MIDDLEWARE_FAILED` | internal | middleware.invoke：回调自身失败 |
| `HOOK_FAILED` | internal | hook.invoke：生命周期回调自身失败 |
| `SINK_DELIVERY_FAILED` | transport | sink.emit：事件投递失败 |
| `STREAM_DELIVERY_FAILED` | transport | stream.deliver：消费者投递失败 |
| `EXECUTION_CLEANUP_FAILED` | lifecycle | run.cleanup：其他未分类的资源清理失败 |
| `EXECUTION_INTERNAL` | internal | run.execute：不变量失败或未知远端框架原因 |

### 已有 SDK 编码

机器目录以 `sdkMappings` 显式列出映射，`evidence` 标出源码路径。这些是已观察到的
编码及保留规则，不声称各语言原生行为一致。范围是核心错误工厂和执行边界，
不是所有可选适配器的领域编码。

| 已有编码 | 证据与处理 |
| --- | --- |
| `AGENT_ABORTED` | Rust `PraxoError::aborted()`、TS `AbortError`、Java `PraxoException.aborted()` 已定义。原样保留，不改名为取消或 deadline；存在工厂不证明所有取消路径使用它。 |
| `AGENT_CANCELLED` | Rust 执行取消已有编码。作为原生取消目标，与 legacy abort 分开。 |
| `AGENT_INVALID_OPTIONS` | Java/Rust 必需控制检查使用的宽泛编码。保留；未来检查可发出具体缺失编码，不解析消息。 |
| `AGENT_POLICY_DENIED` | Python/TS 已定义，Java/Rust 授权路径发出。是 Policy 拒绝决定，不是授权器失败或审批拒绝。 |
| `POLICY_ERROR` | Python/TS/Java/Rust 保留配置/评估的 legacy 编码，不映射为拒绝，也不从文本推断细分原因。 |
| `AGENT_TOOL_NOT_ALLOWED` | Rust scope 拒绝；不是 `AGENT_TOOL_NOT_SELECTED`、`TOOL_NOT_FOUND` 或缺少 scope。 |
| `TOOL_NOT_FOUND` | Python/TS/Java/Rust 已有查找编码，复用于工具未注册。 |
| `AGENT_MIDDLEWARE` | Rust 跳过模型但未提供响应的契约错误，与回调自身 `MIDDLEWARE_FAILED` 分开。 |
| `AGENT_STREAM` | Rust 当前同时用于不支持流与接收端关闭。保留模糊 legacy 编码；新的检测点才区分不支持操作与投递失败。 |
| `MODEL_CONFIG`、`MODEL_HTTP`、`MODEL_RESPONSE`、`MODEL_STREAM` | Rust 模型适配器已有配置、legacy HTTP、响应无效、供应商流编码。HTTP 也可能包括空响应，流包括读取/解码失败；不按消息拆分，不改成消费者投递失败。 |
| `TOOL_RESULT`、`AGENT_OFFLOAD` | Rust 调用后的结果序列化/offload 错误，不映射为工具调用失败。 |
| `PRAXO_ERROR`、`CHECKPOINT_ERROR`、`PLUGIN_INVALID_MANIFEST`、`MCP_*` | 显式保留清单中的 SDK 编码。MCP timeout/cancellation 是请求局部原因，不自动成为执行 deadline/cancellation。 |

Go 当前还有普通配置/拒绝错误，并转发模型、工具、hook、中间件错误，不是所有边界
都有稳定 sentinel。Python OpenAI-compatible 适配器可能抛出无框架编码的原生异常。
这些缺口是映射的动机，不声称已经补齐。当前插件 call-envelope 编码仍属于
独立命名空间，不是 sentinel 别名。

### 原因映射规则

优先保留可信框架编码，再应用通用边界降级。用户异常任意 `code` 属性不自动成为
可信框架编码。中间件转发的模型/工具失败保留原分类；中间件自身异常归其自身边界。
清理过程中的 hook/中间件自身失败仍归回调分类，不变成通用清理失败。

目录 `origin` 记录来源，不代表信任。框架产生的新分类与历史身份一样可被保留。
SDK 必须通过框架拥有的原生类型或内部记录建立信任，不能相信工具提供的任意字符串。
参考夹具的 `known-framework-code` 与 `middleware-forward` 输入是假定可信来源，
不是信任判断实现。

`operation` 是最初所属失败阶段，不是当前包装者或观察者位置；转发时必须保留。
多个 operation 的编码需要显式上下文，不允许选择列表首项。boundary 标签本身不能
证明取消或 deadline 归属；矛盾输入应拒绝，不能借通用降级生成取消或 deadline 编码。

Go `context.Canceled`、Python `asyncio.CancelledError`、TypeScript 已取消 signal、
Java cancellation/interruption、Rust 取消状态，只有在所属执行接受取消时才映射为
`AGENT_CANCELLED`。Java interruption 本身不足为证；已有 `AGENT_ABORTED` 原样保留。
Go `context.DeadlineExceeded` 或执行自身 deadline 到期映射为
`AGENT_DEADLINE_EXCEEDED`；任意 `TimeoutError`、`TimeoutException`、HTTP 或 MCP
timeout 不证明执行 deadline 到期。

未知远端框架编码降级为 `EXECUTION_INTERNAL`、operation 为 `run.execute`，原编码
只保存在受限本地诊断。供应商 HTTP/RPC code 独立保留。原生错误链在支持时本地保留；
Rust 当前 `PraxoError` 仅保存 code/message，不保存原生原因链。补充原因链与版本化
投影仍是后续独立证据。可生成各语言常量与映射测试，不生成原生控制流。

## 错误优先级

首个执行失败为主错误，其他结果回调、清理和报告失败为次级错误，不能替换主错误。
没有执行错误时，可以返回单独分类的清理或投递错误。报告错误失败不能无限递归报告。
某些 sink 可能已接受完成通知，因此投递错误不意味着执行回滚。

## 副作用与重试

错误原因、运行终态、副作用确定性相互独立。超时可能是写入成功但响应丢失，取消也不
证明没有副作用。任何错误码都不单独授权工具或整个 run 重放。
不提供通用 `retryable=true` 保证；应用还必须建立幂等性或核验上次效果。
逻辑调用与实际 attempt 分开计数。

## 期限、结果账本与持久执行边界 {#deadline-outcome-ledger-and-durable-execution-boundary}

Core 负责 run 作用域的执行期限与取消检查，应用可以挂接 `OutcomeLedger` 观察器为每次
run 记录有界终态结果。这些是本地的观察与控制边界，不是持久执行系统：

- 期限由仍存活的 run/操作执行；过期产生 `AGENT_DEADLINE_EXCEEDED`，不会跨进程重启
  持久化。取消在本地被接受，不证明外部效果已经停止，也不证明没有产生任何效果。
- `EffectCertainty`（`committed`、`no-effect`、`unknown`）与 `RetryAuthorized` 描述证据。
  取消或期限失败保持 `unknown` 且绝不授权重试；只有应用的显式证据可以确立
  `committed`/`no-effect` 并授权重试。
- Core 保留的次级错误仅限本地返回的错误/结果，绝不替换主错误；不会自动序列化到共享
  wire 字段或持久化。
- 内存与文件结果账本是有界观察存储，不是 effect ledger、事务、审批存储、lease/fencing
  服务或 exactly-once 机制。文件账本追加记录，不保证多写者并发事务安全；调用方负责唯一
  run ID、持久性、保留和恢复。
- 审批恢复由应用负责：Core 不会从 checkpoint 或结果记录恢复待处理审批、恢复进行中的
  工具调用或对账未知外部效果。消息历史与 checkpoint 等级见
  [checkpoint 继续](../guides/checkpoint-continuation.md)；lease、fencing、幂等键、验证器
  回执与取消确认属于应用侧
  [长时运行操作模式](../guides/long-running-operations.md)。

应用模式：在应用存储中保存业务幂等键和操作状态；响应丢失重试前先向执行权威查询；把审批
决策和 lease/fencing epoch 放在 Core 之外；将 Core 结果记录作为审计观察；在声称完成前用
独立回执核验外部效果。测试必须覆盖负向方向：unknown 确定性不能授权重试、取消/期限 run
不能证明 `no-effect`、新进程不能继承内存账本或待处理审批。

## 监控与隐私

不同语言共用 code/category/operation。指标只使用有限分类；run ID、session ID、
参数、URL、消息、供应商响应不能作为指标标签。用户工具名也不能假定为低基数。
日志和追踪关联 ID 遵守应用隐私策略。

默认不导出参数、凭据、原始 cause 和供应商响应体，先脱敏再投影。
默认投影只允许 `code`、`category`、`operation`；消息、堆栈、任意 details、
远端 code 默认仅本地保存。可选诊断导出需单独白名单和脱敏。
OTel 使用支持的语义约定，但异常名称不等于框架稳定错误码。
给现有事件、流和插件 envelope 增字段，必须经过共享 wire 兼容性审查与制品消费者测试。
