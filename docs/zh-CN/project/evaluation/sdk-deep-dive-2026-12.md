# SDK 深入分析 2026-12

主要 Core SDK 相对 Go 参考实现的逐语言工程审查。本页补充
[框架审计 2026-12](framework-audit-2026-12.md)。

- 审计日期：2026-12-10
- 契约基线：`SPEC_VERSION` `0.3.0`
- 覆盖语言：Java、Python、TypeScript、Rust、Ruby、PHP、C#、C、C++、Swift、
  Dart、Julia
- 数据来源：源码检查、`spec/parity/*.md`、`spec/languages.md` 与本地 API 快照。
  LOC 为近似非空行数，除特别说明外排除构建产物、vendored 依赖、示例、教程与应用。

## 如何阅读本页

当前源码 API 形式及迁移边界见[治理 API 指南](../../guides/governance-api.md)。
本审计是历史清单，不表示后续每项源码修改都已通过运行时检查。

`spec/languages.md` 中的 `complete` 成熟度表示该 SDK 通过其声明范围的门禁
（11 组向量、API 快照、parity 清单、CI）。它**不**表示每一行 `spec/parity` 都是
`parity`，也不表示与 Go 全量特性对等。每节区分：

- **已交付**：在声明范围内已实现并测试。
- **Parity 缺口**：parity 清单中标记为 `partial` 或 `planned` 的行。
- **风险**：采用前应核实的分歧。

## 复核更正 {#review-corrections}

- Python、TypeScript、Java、Rust 均已实现上下文 offload。原先“仅 Rust”的说法
  错误；接口存在不等于行为完全相同，也不等于新的运行时验证。
- `spec/implementation-bindings.json` 已将 Julia `julia/v0.13.0` 正确绑定到
  `0.3.0`。先前文字混淆了过时清单注释与权威绑定，不意味着需要修复绑定。
- 历史 parity 的 `planned` 行表示清单/覆盖状态，不能证明没有实现。应将历史状态
  与源码能力区分，不要将历史清单改写成仿佛已重新验证的结果。
- Java MCP 文档已更正为 stdio 与 Streamable HTTP；先前 README 问题不是尚未解决
  的文档缺口。
- Java 最终治理测试（包括 response-schema 隔离）、conformance/parity 和 API 检查
  已在 JDK 25 通过；初始超时通过现有启动器方案解决。Swift 后续证据仅为模块编译，不是 XCTest 执行或运行时
  conformance。下文“验证”命令是检查指引，不表示各 SDK 均已新近执行成功。
- 历史 `internal/spec` 计数可能含缓存结果，不是当前源码修改或打包产物的新鲜保证。

## 跨 SDK 共同发现

1. **受治默认因语言而异。** Rust 默认受治（`AgentOptions::new` 另有 `legacy()`）。
   Python/TypeScript 通过显式 `governed`/`legacy` 标志默认受治。Ruby、PHP、C、
   C++、Swift、Dart、Julia 暴露受治的“candidate/runner”路径，但普通 agent 构造器
   保持宽松。
2. **“Streaming”多为 provider 级 SSE 加 stream-kind 常量。** 没有 SDK 暴露 Go 的
   完整 agent 级类型化流投影集；`stream` 向量只校验 kind 列表。
3. **Memory 与 retriever 是 seam。** 它们被导出，但一般未接入 agent options；
   由消费方通过中间件或外部代码接入。
4. **Checkpoint 部分可移植。** Python 模型最丰富（`Checkpoint`、`RunSnapshot`、
   `EffectCursor`、`Store`）；TypeScript 与 Java 只有 `Allowlist`/`Envelope`；多数
   其他语言为 `CheckpointAllowlist`。均未提供具体持久化 store。
5. **所有语言都缺插件 WASM 宿主。** Manifest 校验接受 `wasm` 与 `container`
   入口，但只有进程宿主存在。
6. **上下文 offload 覆盖不同。** Python、TypeScript、Java、Rust 均提供 offload
   支持；其他被审查 SDK 未暴露同样的 Go 风格 seam。
7. **并行度各异。** Rust、Ruby、Java、C#、C（Unix）、C++ 使用真实线程/任务；
   Swift、Dart、Julia 将 `maxParallelTools` 视为顺序批量；PHP 把并行委托给调用方
   提供的批量 invoker；C 仅 Unix 用 pthread，Windows 顺序。
8. **MCP 传输覆盖各异。** Python、TypeScript、Java、C#、Swift、Dart 提供 stdio
   与 Streamable HTTP；Rust、Ruby 提供 stdio 加 HTTP 客户端；C、C++、Julia 仅暴露
   transport seam。
9. **注册表发布普遍滞后源码**（见注册表状态页）。这是采用风险，不是代码质量缺陷。

## Java

- 包：`com.axisvela:praxo-core`；源码/tag `java/v0.16.1`；Maven Central 发布
  `0.16.0`，绑定较旧契约。
- 源码约 7.3k LOC，测试约 4.2k LOC；覆盖 11 组向量。
- 入口：`com.axisvela.praxo.agent.Agent` + `AgentOptions`。默认受治（要求 policy +
  tool scope）；以 `legacy=true` 或 `AgentOptions.legacy(model)` 退出。
- 已交付：HITL（approve/edit/reject/respond）、取消（`CancellationToken`）、
   虚拟线程并行工具、上下文压缩/摘要器/offload、结构化输出、中间件、进程插件宿主、异步
  委派（`Future.cancel(true)`）、retriever、内存 memory、事件 sink/OTel、stdio +
  Streamable HTTP MCP、OpenAI 兼容/Anthropic/Gemini SSE。
- Parity 缺口（`partial`）：model、tool、jsonschema、agent、agent/types、
  agent/context、agent/middleware、event、memory、checkpoint。
  `pkg/agent/delegation`、`pkg/retriever`、`pkg/plugin`、`pkg/vfs`、`pkg/scheduler`、
  `pkg/flow` 等即使已有 seam 仍标 `planned`。
- 风险：
   - 先前 MCP README 不一致已更正，源码与文档均描述 stdio 与 Streamable HTTP。
  - `tool.SpecProvider` 通过反射（`spec()` 方法）发现，非接口；在 JPMS 强封装下脆弱。
  - Parity 把 `agent.New` 映射到并不存在的 `Agent.create`；只有构造器。
  - Checkpoint 仅 `Allowlist`；无 `Checkpoint`/`Store`。
- 验证：`mvn -q -DskipTests test-compile`、`java -cp target/classes
  com.axisvela.praxo.conformance.Run`、`ApiSnapshot --check`。

## Python

- 包：`praxo-core`；源码 `python/v0.16.0`；PyPI 发布 `0.14.0`。
- 源码约 6.5k LOC，测试约 4.0k LOC；覆盖 11 组向量。
- 入口：`praxo.Agent` + `AgentOptions`。默认受治（`governed=True`）；以
  `legacy=True`/`governed=False` 退出。
- 已交付：HITL、并行工具（`asyncio.gather` + semaphore）、上下文压缩/offload、
  结构化输出、中间件、进程插件宿主、委派、retriever、内存 memory、事件 sink/OTel、
  stdio + Streamable HTTP MCP、OpenAI 兼容/Anthropic/Gemini SSE。
- Parity 缺口：与 TypeScript 相同的包集合（见下）；delegation、retriever、插件
  宿主、vfs、scheduler 等虽已有 seam 仍标 `planned`。
- 风险：
  - **无一等取消 API**；依赖外部 `asyncio` 任务取消，provider HTTP 调用可能不能
    及时停止。
  - memory/store 与 `StreamPart` 未在顶层重新导出。
  - Checkpoint 是各 SDK 中最丰富的，但仍无具体 store。
  - 随仓库携带 `examples/live-model/.venv`，会污染递归工具。
- 验证：`python conformance/run.py`、`python -m unittest discover -s tests`、
  `python api-snapshot.py --check`、`python api-signatures.py --check`。

## TypeScript

- 包：`@axisvela/praxo-core`；源码/tag `typescript/v0.16.0`；npm 与源码一致
  （注册表状态对齐最好）。
- 源码约 6.1k LOC（不含 conformance），测试约 3.9k LOC；11 组向量。
- 入口：`new Agent(options)`。默认受治（`governed ?? true`）；以
  `legacy: true` 退出。
- 已交付：HITL、取消（`AbortSignal`）、并行工具、压缩/offload、结构化输出、中间件、进程
  插件宿主、委派、retriever、memory、事件 sink/OTel、stdio + Streamable HTTP MCP、
  SSE 适配器。
- Parity 缺口：与 Python 相同；checkpoint 仅 `Allowlist`/`Envelope`（弱于 Python）。
- 风险：
  - `SubagentManager.cancel()` 只设置状态，不中断 runner promise，取消后工作可能
    继续。
  - 仅 CommonJS；无 ESM 构建。
  - Streaming 仅回调式；stream 向量只校验 kind 常量。
- 验证：`npm run build`、`npm run conformance`、`npm run api:check`、
  `node --test tests/all.test.js`。

## Rust

- Crate：`praxo-core`；源码/tag `rust/v0.16.0`；crates.io 一致。
- 源码约 8.8k LOC（含 conformance），测试约 3.8k LOC；11 组向量。
- 入口：`AgentOptions::new(model)`；**默认受治**，以 `AgentOptions::legacy(model)`
  走 legacy。
- 已交付：HITL、取消、线程并行工具、压缩**与 offload**、
  结构化输出、中间件、进程插件宿主、委派、retriever、memory、checkpoint、事件
  sink/OTel、MCP stdio + HTTP 客户端、OpenAI 兼容（可选 `http-ureq`）、
  Anthropic、Gemini SSE，以及 `tool.Gateway`。
- Parity 缺口：仅 `tool.SpecProvider` 为 `planned`；无 `partial` 行——本组 parity
  清单最干净。
- 风险：
  - `Registry::specs()` 硬编码 `parameters: None, risk: None`，工具无法向模型发布
    JSON-schema 参数或风险元数据。
  - `GatewayTool::invoke` 传入空 token，丢失按工具授权信号。
  - WASM 仅 manifest。
- 验证：`cargo test`、`cargo run --quiet --bin conformance`、
  `python api-snapshot.py --check`。

## Ruby

- Gem：`praxo-core`；源码/tag `ruby/v0.15.0`；RubyGems `0.14.0`。
- 源码约 3.5k LOC，测试约 2.0k LOC；11 组向量。
- 入口：默认宽松的 `Praxo::Agent::Runner`；受治路径为
  `Praxo::Candidate::Runner`（要求 policy + scope）。
- 已交付：HITL、取消、线程并行工具、压缩、结构化输出、中间件、进程插件宿主、
  异步委派、retriever、memory、checkpoint allowlist、事件 sink/OTel、MCP stdio +
  HTTP、OpenAI 兼容/Anthropic/Gemini SSE。
- Parity 缺口（均 `partial`，无 `planned`）：`event.Sink`（MultiSink）、
  `StatusCancelled`、`OnStream`、`MaxParallelTools`、jsonschema。
- 风险：
  - **`Runtime::MultiSink` 让首个抛出的异常中止后续 sink**——与 Go `MultiSink` 相同
    的短路问题。
  - 无上下文 offloader 或模型摘要器（仅预算/标记压缩）。
  - 默认走 legacy；受治安全仅存在于 `Candidate::Runner`。
  - 并行工具依赖调用方管理线程安全。
- 验证：`ruby conformance/run.rb`、`ruby api-snapshot.rb --check`、
  `ruby tests/run.rb`。

## PHP

- 包：`axisvela/praxo-core`；源码/tag `php/v0.16.0`；Packagist `0.15.0`。
- 源码约 4.8k LOC，测试约 2.5k LOC，conformance 约 0.8k LOC；11 组向量。
- 入口：宽松的单参 `new Agent($options)`；受治路径为
  `new Agent($options, new ExecutionControls(...))`，在运行期校验。
- 已交付：HITL、取消、调用方协作式并行工具、压缩、结构化输出、中间件、进程插件
  宿主、同步委派、retriever、memory、checkpoint allowlist、事件 sink/OTel、MCP
  stdio + HTTP、OpenAI 兼容/Anthropic/Gemini SSE，以及执行契约类型
  （`ExecutionFailure`、`EffectEvidence`、`ExecutionOutcome`）。
- Parity 缺口（均 `partial`）：toolcall parse/strip/input、jsonschema、manifest、
  `agent.New`、`Result`、`StructuredOutput`、`Options`、`ToolRegistry`、`Agent.Run`。
- 风险：
  - 仅当调用方传 `ExecutionControls` 时受治保证才生效；单参构造器宽松，policy/scope
    错误在 `run` 而非构造期出现。
  - 两段式构造（提前返回，再由 `runInternal` 重建已配置 agent）较微妙；candidate
    实例存在未初始化类型属性，仅因从不直接使用才安全。
  - 并行工具与线程安全由调用方负责。
  - 无 offloader；同步委派。
- 验证：`php conformance/run.php`、`conformance/run.php --check-api`、
  `php tests/run.php`、`php tests/candidate.php`。

## C#

- 包：`Praxo.Core`；源码 `csharp/v0.15.1`；NuGet `0.14.0`。
- 源码约 5.9k LOC，测试约 3.8k LOC，conformance 约 1.0k LOC；11 组向量。
- 入口：`new Agent(AgentOptions)`。默认受治（要求 policy + scope）；以
  `AgentOptions.Legacy(model)` 退出。
- 已交付：HITL、`CancellationToken`、并行工具（`SemaphoreSlim` + `Task.Run`）、
  压缩/摘要器、结构化输出、中间件、进程插件宿主、异步委派、retriever、memory、
  checkpoint allowlist、事件 sink/OTel、stdio + Streamable HTTP MCP、三家 provider
  及 SSE。
- Parity 缺口（均 `partial`，无 `planned`）：toolcall parse/strip/input、jsonschema、
  manifest、`agent.New`、`Result`、`StructuredOutput`。
- 风险：
  - 无 Go 式 offloader（仅摘要器）。
  - 适配器是 `HttpClient` 之上的同步 `IModel`；无原生异步模型 API。
  - 版本漂移 csproj `0.15.1` vs 文档 NuGet `0.14.0`。
  - WASM 仅 manifest。
- 验证：`dotnet run --project Praxo.Conformance`、
  `dotnet run --project Praxo.Tests`、`-- --check-api`。

## C

- 包：静态库；源码/tag `c/v0.18.0`；xmake `praxo-core 0.16.0`。
- 源码约 8.3k LOC + 0.3k 公共头，测试约 4.4k LOC；11 组向量。
- 入口：基于 arena 的 `px_` 函数 API。Legacy `px_agent_run`；受治
  `px_candidate_agent_run` + `PxCandidateControls`（默认要求 policy + scope）。
- 已交付：HITL、取消回调、压缩、结构化输出、中间件、进程插件宿主（Windows +
  POSIX）、retriever、memory、checkpoint allowlist、事件 sink/OTel、带 SSE 的
  provider 适配器、同步委派、有界并行工具。
- Parity 缺口（均 `partial`）：model message/request/response/usage、tool/registry、
  path checker（仅词法）、context budget/estimate、agent/options/new、stream kinds、
  toolcall input、jsonschema、call-limit middleware。
- 风险：
  - **无框架工具注册表**；`allowed_tools` 是调用方提供的名称快照，`invoke` 是唯一
    分发器。
  - 上下文消息仅文本；拒绝富内容块。
  - **并行工具仅 Unix pthread；Windows 顺序。**
  - 路径策略为词法，无符号链接/真实路径限制。
  - Parity prose 称“无取消”，但代码实现了 `cancelled`——文档过时。
  - `VERSION`、parity 头与矩阵注释之间版本不一致。
- 验证：`cmake -S . -B build && cmake --build build`、`ctest`、
  `python api-snapshot.py --check`。

## C++

- 包：静态库；源码/tag `cpp/v0.14.0`；xmake `0.12.0`。
- 源码约 2.4k 头 + 约 2.4k 实现，测试约 3.5k LOC；11 组向量。
- 入口：`praxo::Agent`（宽松）与受治 `praxo::candidate::Runner` +
  `ExecutionControls`。
- 已交付：HITL、取消、`std::async` 并行工具、压缩、结构化输出、中间件、进程宿主
  （桥接 C）、retriever、memory、checkpoint allowlist、事件 sink/OTel、OpenAI 兼容/
  Anthropic/Gemini SSE。
- Parity 缺口（均 `partial`）：`StatusCancelled`、`OnStream`、`MaxParallelTools`、
  jsonschema，以及 `SPEC-01` 能力声明。
- 风险：
  - **`ProcessPluginHost` 为 header-only 并桥接 C 库，但 C++ CMake target 不链接 C
    core，且 `tests/plugin_process.cpp` 未注册**——除非消费方显式链接 C，否则该路径
    可能未测试/符号未解析。
  - header-heavy 适配器增加编译时间，并把行为暴露为头文件 ABI。
  - 委派同步；MCP 仅 transport seam；无 WASM/offloader。
  - 直接 `Agent` 路径的受治默认是 opt-in。
- 验证：`cmake -S . -B build && cmake --build build`、`ctest`、
  `python api-snapshot.py --check`。

## Swift

- 包：SwiftPM；源码/tag `swift/v0.13.0`；split SPM tag `0.11.0`；Swift Package
  Index `0.9.0`。
- 源码约 4.6k LOC，测试约 2.3k LOC，conformance 约 0.4k LOC；11 组向量。
- 入口：受治 `CandidateRunner(CandidateOptions)`（要求 policy + scope）；legacy
  `Agent(AgentOptions)` 宽松。
- 已交付：HITL、取消（candidate 回调）、压缩、结构化输出 helper、中间件、进程
  插件宿主、委派、retriever、memory、checkpoint allowlist、事件 sink/OTel、
  stdio + Streamable HTTP MCP、三家 provider 及 SSE。
- Parity 缺口（`partial`）：`StreamPart`、jsonschema、`StatusCancelled`、
  `MaxParallelTools`。
- 风险：
  - **三个版本面**（源码 `0.13.0`、split `0.11.0`、SPI `0.9.0`），SPI 重索引待办。
  - `Package.swift` 仅声明 `.macOS(.v13)`；macOS 运行期未验证。
  - `StructuredOutput`/PII/call-limit/tool-selection 已导出但未自动接入循环。
  - **`maxParallelTools` 是顺序批量观察**，不是调度器。
  - 无 offloader/WASM。
- 验证：`swift test`、`swift run praxo-conformance`、
  `python3 api-snapshot.py --check`。

## Dart

- 包：`praxo_core`；源码/tag `dart/v0.11.0`；pub.dev `0.11.0`（一致）。
- 源码约 5.6k LOC，测试约 2.6k LOC，conformance 约 0.5k LOC；11 组向量。
- 入口：受治 `CandidateRunner(CandidateOptions)`；legacy `/`runAgent` 宽松。
- 已交付：HITL、取消（candidate）、压缩、结构化输出 helper、中间件、进程插件宿主、
  **异步**委派与 retriever、memory、checkpoint allowlist、事件 sink/OTel、stdio +
  Streamable HTTP MCP、三家 provider 及 SSE。
- Parity 缺口（`partial`）：`StreamPart`、jsonschema。
- 风险：
  - **SSE 为整体体**：`parseSseResponse` 切分已接收的完整 body，真正逐 token 流依赖
    transport 契约。
  - `maxParallelTools` 为顺序批量。
  - `StructuredOutput`/PII/call-limit 是 helper，未自动合并。
  - pub.dev 发布与 tag 模式/admin 配置是运营风险。
- 验证：`dart run conformance/run.dart`、`dart run test/run.dart`、
  `python api-snapshot.py --check`。

## Julia

- 包：`PraxoCore`；源码/tag `julia/v0.13.0`；**未注册**（General Registry PR 待办）。
- 源码约 3.8k LOC，测试约 1.8k LOC，conformance 约 0.5k LOC；11 组向量。
- 入口：受治 `Candidate.Runner(Candidate.Options(base; scope=...))`；legacy
  `Agent(AgentOptions)` 宽松但自动合并中间件。
- 已交付：HITL、取消信号（candidate）、压缩、**自动接入**结构化输出/PII/call-limit/
  fallback、进程插件宿主、同步委派与 retriever、memory、checkpoint allowlist、
  事件 sink/OTel、三家 provider 及 SSE，以及最富的中间件生命周期。
- Parity 缺口（`partial`）：`StreamPart`、jsonschema。
- 风险：
   - **清单文字漂移，而非绑定漂移**：权威 `spec/implementation-bindings.json` 已将
     `julia/v0.13.0` 正确映射到 `0.3.0`；较旧的 `languages.md`/parity 文字不是该
     绑定。待办 PR 号不一致（`#176393` vs `#178224`）。
  - **MCP 仅 transport 函数 seam**；无内置 stdio/HTTP 客户端。
  - 通用 `generate_stream` 先缓冲再一次性发出；candidate 将通用 fallback 标记为
    不支持的 streaming。
  - **无并行工具调度**（顺序推导）。
  - 测试布局拆分（`test/` 与 `tests/plugin_process.jl`）。
- 验证：`julia --project=language/julia language/julia/conformance/run.jl`、
  `.../test/runtests.jl`、`.../api-snapshot.jl --check`。

## 跨 SDK 能力矩阵

| 能力 | Java | Python | TS | Rust | Ruby | PHP | C# | C | C++ | Swift | Dart | Julia |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 主构造器默认受治 | 是 | 是 | 是 | 是 | 否 | 否 | 是 | 否 | 否 | 否 | 否 | 否 |
| HITL 四种动作 | 是 | 是 | 是 | 是 | 是 | 是 | 是 | 是 | 是 | 是 | 是 | 是 |
| 一等取消 | 是 | 否 | 是 | 是 | 是 | 是 | 是 | 是 | 是 | Cand. | Cand. | Cand. |
| 真实并行工具 | 是 | 是 | 是 | 是 | 是 | 调用方 | 是 | Unix | 是 | 顺序 | 顺序 | 否 |
| 上下文 offload | 是 | 是 | 是 | 是 | 否 | 否 | 否 | 否 | 否 | 否 | 否 | 否 |
| 进程插件宿主 | 是 | 是 | 是 | 是 | 是 | 是 | 是 | 是 | 桥接 | 是 | 是 | 是 |
| WASM 插件宿主 | 否 | 否 | 否 | 否 | 否 | 否 | 否 | 否 | 否 | 否 | 否 | 否 |
| 异步委派 | 是 | 是 | 弱 | 同步 | 是 | 同步 | 是 | 同步 | 同步 | 同步 | 是 | 同步 |
| MCP stdio + HTTP | 是 | 是 | 是 | HTTP 客 | HTTP 客 | 是 | 是 | Seam | Seam | 是 | 是 | Seam |
| Checkpoint 模型 > Allowlist | 否 | 是 | 否 | 否 | 否 | 否 | 否 | 否 | 否 | 否 | 否 | 否 |
| 11 组向量 | 是 | 是 | 是 | 是 | 是 | 是 | 是 | 是 | 是 | 是 | 是 | 是 |

## 建议

1. 统一受治默认叙事：明确记录 Ruby、PHP、C、C++、Swift、Dart、Julia 需要
   candidate/runner 路径才有安全默认，并考虑在下一个 minor 将安全路径设为默认。
2. 决定是否把 agent 级类型化流投影纳入范围；若纳入，增加一个能实际运行的向量，
   使 parity 名副其实。
3. 修复 Rust `SpecProvider` 缺口，使工具能发布参数 schema 与风险，与 Go 及其他
   SDK 对齐。
4. 统一 C、C++、Julia 的 MCP 传输覆盖（提供 stdio + HTTP，或在语言页记录 seam
   预期）。
5. 在下一次发布审计前解决 Swift 版本漂移、Julia 清单文字漂移，以及 C/C++ 源码 tag
   不一致。
6. 在 CMake 中注册 C++ 进程宿主测试（并链接 C core），或记录该桥接由消费方链接。
7. 按支持政策跟踪各语言注册表滞后；优先在宣称能力前发布源码 tag。
