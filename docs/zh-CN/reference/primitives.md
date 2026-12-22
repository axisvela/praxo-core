# PRAXO-CORE 基础能力

| 包 | 契约 | 典型适配器 |
| --- | --- | --- |
| `pkg/model` | `Model.Generate`、`Provider.Chat/ChatStream`、`ModelRouter`、`ChatModel`、`CacheHint`、`ProviderProfile` | PRAXOVELA 提供商路由器 |
| `pkg/agent` | `Agent.Run`、`Options`、`New`、兼容别名 | PRAXOVELA Agent 循环 |
| `pkg/agent/context` | 预算、压缩、摘要、卸载、`AGENTS.md` | PRAXOVELA 上下文管理 |
| `pkg/agent/delegation` | `SubagentManager` 与模式 | PRAXOVELA 子 Agent |
| `pkg/agent/evaluation` | `Rubric`、`Evaluator`、`RubricMiddleware` | PRAXOVELA 评估 |
| `pkg/agent/hitl` | `InterruptDecision` 与处理器 | PRAXOVELA 审批 |
| `pkg/agent/middleware` | 调用限制、回退、PII、结构化输出、工具选择 | PRAXOVELA 中间件 |
| `pkg/agent/stream` | 类型化 `StreamPart` 投影 | PRAXOVELA 流式输出 |
| `pkg/agent/types` | 共享运行状态契约 | 框架使用方 |
| `pkg/checkpoint` | `Checkpoint`、`Store.Save/Load/List`、恢复报告 | PRAXOVELA 检查点存储 |
| `pkg/httpclient` | 支持重试、带认证、追踪与解码的 HTTP 传输层 | PRAXOVELA 适配器 |
| `pkg/tool` | `Tool`、`Registry`、`SpecProvider`、`Middleware`、`Retry`、`Gateway` | 产品工具网关 |
| `pkg/memory` | `Store.Put/Search`、`MemoryStore`、`ContextAssembler`、`RemoteStore` | Mnemovela |
| `pkg/event` | `Sink.Emit`、`MultiSink`、`FilterSink`、`PublisherSink` | Harmovela / 产品事件存储 |
| `pkg/policy` | `Hook.Authorize`、`PathChecker` 读写约束 | AEGIVELA / 产品策略引擎 |
| `pkg/sandbox` | `Sandbox.Run`、可选 `Interpreter.Eval` | 产品沙箱 |
| `pkg/scheduler` | `Scheduler.Add/Remove/List`；从 PRAXOVELA 提取的 cron 引擎 | PRAXOVELA 持久化调度器 |
| `pkg/toolcall` | `ParseToolCall`、`StripToolCallMarkup`、`ParseInputJSON` | 模型输出解析 |
| `pkg/tool/jsonschema` | 最小 JSON Schema 子集校验 | 工具输入/输出校验；不是完整校验器 |
| `pkg/flow` | `Runnable`、`Chain`、`Parallel` | 提示词/Agent 组合 |
| `pkg/prompt` | `Template`、`ChatTemplate` | 提示词组装 |
| `pkg/retriever` | `Document`、`Retriever` | Mnemovela/GNOSIVELA 检索 |
| `pkg/formatter` | 代码格式化器注册表 | PRAXOVELA 格式化工具 |
| `pkg/vfs` | `Backend`、受限本地后端、文件系统工具 | PRAXOVELA 文件工具 |
| `pkg/plugin` | Manifest v1、契约类型、`Host.Invoke`、`Lifecycle`、`AdapterRegistry` | PRAXOVELA 运行时插件平面 |
| `pkg/plugin/host/process` | 进程宿主、平台监督器、JSON-Lines 信封 | PRAXOVELA 进程插件 |
| `pkg/plugin/host/wasm` | 基于 wazero 的 WASM 宿主 | PRAXOVELA WASM 插件 |
| `pkg/plugin/bridge` | 从 `Host` 到 `tool`/`model`/`policy`/`memory`/`sandbox` 的适配器 | 框架使用方 |
| `pkg/plugin/tck` | 生命周期、注册表与宿主一致性断言 | 宿主/提供商实现者 |

`pkg/toolcall` 存放模型输出中的工具调用解析。`pkg/output`、`pkg/format` 和
`pkg/tool/schema` 是已在 `1.0.0` 中移除的废弃别名；新代码应导入
`pkg/toolcall`、`pkg/formatter` 和 `pkg/tool/jsonschema`。

`pkg/tool/jsonschema` 支持 `type`（object、array、string、number、integer、
boolean）、`properties`、`required`、`items`、`enum`、`minLength`、`maxLength`、
`minimum`、`maximum`、`pattern`（Go/RE2）和 `description`。不支持的关键字会被
忽略，包括 `$ref`、`allOf`、`anyOf`、`oneOf`、`not`、`additionalProperties`
和 `format`；`minimum` 或 `maximum` 为 0 时视为未设置。需要这些关键字时应使用
完整 JSON Schema 库。

Python、TypeScript、Java、Rust、C#、C++、Swift、Dart、Elixir、Ruby、OCaml、Perl、C、Erlang、Haskell、Julia、PHP、R、Objective-C、MATLAB、Octave、Delphi、Fortran、PowerShell 和 COBOL 执行更严格的已版本化 `praxo-re2-portable-v1` 模式子集并显式拒绝不支持的语法；参见 [`spec/wire/jsonschema.json`](https://github.com/axisvela/praxo-core/blob/main/spec/wire/jsonschema.json)。Go/RE2 与 Rust 的 `regex` crate 在线性时间内执行；其他实现在调用匹配器前，额外拒绝嵌套重叠变量量词、可空或含歧义分支的量词组、序列段中无强制不相交分隔符时超过 3 个重叠变量量词，以及超过 32 层的组嵌套。回溯引擎上的模式和输入长度限制仍由调用方负责。`enum` 在无 `type` 时仍检查成员，并对 JSON null、数组、对象和数字使用 JSON 语义相等比较。

### JSON Schema 子集边界

共享校验器只覆盖工具输入/输出校验，不是完整 JSON Schema。共享向量
（`spec/vectors/jsonschema.json`）与描述清单（`spec/wire/jsonschema.json`）构成契约边界：

- 支持的关键字为 `type`、`properties`、`required`、`items`、`enum`、
  `minLength`、`maxLength`、`minimum`、`maximum`、`pattern` 与 `description`。
- `$ref`、`allOf`、`anyOf`、`oneOf`、`not`、`additionalProperties`、`format` 与未知关键字会被忽略：
  既不执行也不拒绝。被忽略的关键字不能证明对应约束成立；需要这些能力时应使用完整 JSON Schema 库。
- `type` 接受 `object`、`array`、`string`、`number`、`integer`、`boolean`，支持无 `type` 的
  `enum` 成员检查。带类型 schema 拒绝 JSON null；`integer` 拒绝小数。
  `minLength`/`maxLength` 按 Unicode 码点计数。
- Go 参考行为将取值为 0 的 `minimum`/`maximum` 视为未设置；需要零边界的调用方必须另行执行或使用完整校验器。
  共享向量保留这一既有行为，不会静默收紧。
- 拒绝分类是明确的：schema 形状错误（JSON 节点类型错误、关键字类型错误、schema 嵌套过深或非法
  portable pattern）属于数据求值前抛出的 schema 错误；数据不匹配返回校验错误路径；二者都不等于
  被忽略的关键字，也不是共享 wire 错误码。`praxo-re2-portable-v1` 的拒绝情形（lookaround、反向引用、
  数字转义、内联标志/命名组、占有量词、重复次数超过 1000、POSIX/Unicode 属性类、宿主专有转义、
  可匹配空串或重叠的量化组、序列段中缺少强制不相交分隔符时超过 3 个重叠可变数量词，以及组嵌套超过 32）
  是显式 schema 拒绝，而不是匹配失败。在回溯引擎上，模式和输入长度上限仍由调用方负责。

MATLAB 与 GNU Octave 共享同一实现表面和 portable pattern profile。本机验证运行时为 GNU Octave；
原生 MATLAB 仍未验证，Octave 结果不能等同于 MATLAB 运行时验收。共享校验器将模式和模式输入限制为
4096 UTF-8 字节，schema 形状与模式失败使用原生 `praxo:schema` 标识，不宣称完整 JSON Schema 或 RE2 行为。

`pkg/memory.MemoryStore` 在 `Put` 和 `Search` 时复制 `Record.Metadata`。它递归隔离 `map[string]any`、`[]any`、`map[string]string`、`[]string` 和 `[]byte`；其他可变值类型按原样保留，调用方不得跨 goroutine 共享或在存储后继续修改。

Manifest v1、进程/WASM 宿主协议以及一致性测试套件参见
[插件编写](../guides/plugins.md)。

## 语言无关契约

`pkg/...` 中的 Go 声明是参考表面。所有 Core 的规范契约位于 `spec/`：

- `spec/wire/` 冻结 JSON 字段名、事件、错误和插件信封。
- `spec/vectors/` 定义每个 Core 必须复现的可观察行为。
- `spec/parity.md` 将每个 Go 符号映射到 Python、TypeScript 和 Java 对应符号。

wire 名称保留现有大小写，包括 `model.ContentBlock` 中的 `image_url` 以及
`runId` 等 camelCase 标识符。源码 API 按语言惯例实现，但保持一对一映射。参见
[多语言 Core 设计](../contributing/core-design.md)。

## 工具契约

工具包含名称、描述和 `Invoke(ctx, args)`。工具规格通过注册表暴露给模型。
参数是 JSON 兼容的 map。

## 记忆契约

记忆按帧类型化：事件、决策、经验、过程、工作区状态、约束、意图。框架不规定
保留或准入策略；由适配器决定。

`memory.Store` 是存储与检索接口，不是自动提示词注入。仅提供 Store 不会让 Agent
召回记录。Go 需要显式设置 `agent.Options.Recall`；其他 Core SDK 目前只提供 Memory
Store 与 `MemoryFiles`/`AGENTS.md` 加载，不做自动召回。启用召回时，记录会以不可信
历史数据呈现，并带帧/来源标签，不得变成 system 指令。若某 SDK 增加召回，必须保持
同样的边界并补两轮负向回归。

## 事件契约

事件是生命周期事实，不是日志。使用方可以将它们发布到 Harmovela 或持久化到
产品事件存储。

## 策略契约

每次模型生成和工具调用都可以被授权。拒绝时默认失败关闭。框架不实现策略；
它执行钩子的结果。

## 调度器契约

框架定义调度。运行时负责持久化触发和执行。调度契约有意与 Agent 循环分离。
