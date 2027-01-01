# 适配器状态

本页跟踪模型、MCP、Harmovela、OpenTelemetry/OTLP、委派、检索与 KELIVELA sandbox 的适配器覆盖。
2027-01-01 补齐遗漏分类；完整逐语言符号映射见[英文矩阵](https://axisvela.github.io/praxo-core/languages/adapter-status/)。
契约一致性与行为覆盖是独立维度；适配器存在不等于生产或 provider 证据。

## 三层证据

适配器行必须按以下三层之一解读，不能合并成同一个声明。

| 层级 | 证明内容 | 不证明 |
| --- | --- | --- |
| Contract complete | 该语言声明范围内的向量、parity 清单与 API snapshot 通过 | 已有适配器，或已对真实 provider/MCP/Harmovela 服务运行 |
| Adapter available | 树内、transport seam、继承或 bridge 适配器完成共享契约映射 | 已对真实 provider 或外部服务运行 |
| Integration verified | 有固定版本、环境和日期的真实模型、MCP 或 Harmovela 集成运行记录 | 生产就绪、覆盖全部 provider 或 Go 功能对齐 |

一种语言可以 contract-complete 但没有原生适配器，也可以有适配器但未做集成验证。
矩阵和支持页必须说明声明属于哪一层。

状态词：

- `native`：该实现有树内适配器。
- `native (transport seam)`：树内完成请求/响应映射，但 HTTP transport 由调用方提供。
- `inherited`：通过另一个 Core 运行时继承。
- `bridge`：通过 bridge 运行 Go Core。
- `not implemented`：没有适配器，不得声明支持。

这些标签描述实现形式，不是验证结果。默认 transport 分支、平台、注入替身/
loopback/远端测试证据和制品来源分别记录。调用方 transport seam 本身不是缺陷，
但超时、取消、响应预算与重定向的责任必须明确；映射测试不等于 live provider 验收。

## 模型（OpenAI 兼容）

| 语言 | 状态 | 说明 |
| --- | --- | --- |
| Go | native | `adapters/openaicompat` |
| Python | native | `praxo.adapters.openaicompat` |
| TypeScript | native | `src/adapters/openaicompat.ts` |
| Java | native | `adapters.OpenAICompatibleModel` |
| Rust | native | `openai_compat` |
| C# | native | `Praxo.Core.OpenAiCompatible`；成功响应上限 16 MiB，错误诊断上限 64 KiB |
| Ruby | native | `Praxo::Adapters::OpenAICompatible` |
| PHP | native | `Praxo\Core\Adapters\OpenAICompatible` |
| Elixir | native | `Praxo.OpenAICompatible` |
| Lua | native | `praxo.openai_compatible`；默认 transport 调用外部 `curl` 可执行文件（连接/总超时，普通 16 MiB / 流 64 MiB 上限），并随 SSE 行到达增量触发 delta 回调 |
| Perl | native | `Praxo::Adapters::OpenAICompatible` |
| Nim | native | `praxo/adapters/openai_compatible`；内置基于 Nim 标准 socket（`std/nativesockets`）的 HTTP/1.1 transport，单调总期限，普通 16 MiB / SSE 64 MiB 上限，并随 SSE 行到达增量触发 delta 回调；HTTPS 需要 `-d:ssl`、运行时 OpenSSL 与信任库 |
| R | native | `openai_compatible` adapter；`openai_compatible_streaming_model` 从默认 `curl` 管道随 SSE 行到达增量触发 delta 回调，并重组内容、工具调用、usage 与 finish reason |
| Erlang | native | `praxo_openai_compatible`；`streaming_model/1` 与 `generate_stream/3` 从默认 `httpc` 流式路径随 SSE 行到达增量触发 delta 回调，并重组内容、工具调用、usage 与 finish reason |
| Julia | native | `OpenAICompatibleModel` |
| V | native | `praxo.openaicompat`；已用 V 0.5.2 与 `x.json2` 验证 |
| Dart | native | `OpenAiCompatibleModel`，支持注入同步 transport 与强制超时的异步 transport；默认同步 HTTP 以 `PROVIDER_HTTP` 失败关闭 |
| Haskell | native (transport seam) | 调用方提供 `Transport`，不内置 HTTP client |
| Swift | native | `OpenAICompatibleModel`，使用 URLSession transport |
| OCaml | native (transport seam) | 调用方提供 `transport`，不内置 HTTP client |
| Delphi / Free Pascal | native | `TPraxoOpenAIAdapter`，FPC `fphttpclient` 默认传输；拒绝重定向、读取时执行预算与 30 秒连接/I/O 超时、支持 `TimeoutMs`，并重组 SSE；默认 loopback 夹具覆盖成功、重定向和超时 |
| Delphi / Free Pascal | native | `TPraxoAnthropicAdapter`；FPC HTTP transport |
| Delphi / Free Pascal | native | `TPraxoGeminiAdapter`；FPC HTTP transport |
| Objective-C | native | `PXROpenAIGenerate`，可注入 transport；默认 NSURLConnection transport 拒绝重定向、增量限制读取（普通 16 MiB，流 64 MiB），并随 SSE 行到达增量触发 delta 回调 |
| MATLAB | native | `praxo.openai_compatible`；JVM `HttpURLConnection` 拒绝重定向，配置连接/读取超时，在字节读取过程中执行普通 16 MiB / SSE 64 MiB 预算（单行上限 1 MiB、错误诊断 64 KiB），并随 SSE 行到达触发回调。无 JVM 时默认传输在发送前失败并要求注入 transport。整体请求/写入期限未确立；未记录 MATLAB 原生运行时验收 |
| GNU Octave | native | 共享 `praxo.openai_compatible`；默认 Java `HttpURLConnection` 需要 JVM，发送原始 JSON，拒绝重定向，在字节读取过程中执行普通 16 MiB / SSE 64 MiB 预算（单行上限 1 MiB、错误诊断 64 KiB），并随 SSE 行到达触发回调。整体请求/写入期限未确立 |
| Zig | native | `openaicompat.Adapter`，使用有界 `std.http` 默认传输（30 秒整体请求超时、拒绝重定向、普通 16 MiB / 流 64 MiB 预算、`timeout_ms` 选项）；SSE 流式重组；默认 loopback 夹具覆盖成功、重定向和超时 |
| C | native (transport seam) | `PxOpenAICompatible`；调用方提供 HTTP transport；支持 SSE 重组与增量 delta |
| C++ | native (transport seam) | `OpenAICompatible`；调用方提供 HTTP 与流式 transport；`OpenAICompatibleStreamTransport` 重组 SSE；`OpenAICompatibleChunkTransport` 提供可中断分块投递并增量触发 `on_delta` |
| Fortran | native (transport seam) | `openai_compatible`；调用方提供 HTTP transport；`generate_stream` 重组 SSE；`chunk_transport` 与 `openai_chunk_transport` 提供可中断分块投递并增量触发 delta 回调 |
| D | native (transport seam) | `OpenAICompatibleModel`；可注入 transport |
| COBOL | native (transport seam) | `praxo-openai`；调用方提供 transport program 和可选 delta program；SSE 流式解析重组内容、工具调用、usage 与 finish reason；从 `history.cpy` 输出逐消息 assistant `tool_calls` 历史，工具声明仍由 provider options 提供 |
| PowerShell | inherited | 使用 C# Core |
| Visual Basic / F# | inherited | C# Core 上的示例 |
| Kotlin / Scala / Groovy / Clojure | inherited | Java Core 上的示例 |
| JavaScript | inherited | TypeScript Core 上的示例 |
| Shell / Lisp / Tcl / Prolog | bridge | 通过 bridge 使用 Go Core |

基线映射见 [OpenAI 兼容模型适配器](../reference/openai-compatible-adapter.md)。

## 模型（Anthropic 原生）

| 语言 | 状态 | 说明 |
| --- | --- | --- |
| Go | native | `adapters/anthropic` |
| Python | native | `praxo.adapters.anthropic.AnthropicModel` |
| TypeScript | native | `src/adapters/anthropic.ts` |
| C# | native | `Praxo.Core.AnthropicModel` |
| R | native (transport seam) | `anthropic`；调用方可提供 `transport` |
| Elixir | native | `Praxo.Anthropic` |
| Java | native | `adapters.AnthropicModel` |
| Rust | native (transport seam) | `adapters::anthropic`；调用方提供 transport |
| Ruby | native | `Praxo::Adapters::Anthropic`；可注入 transport |
| PHP | native | `Praxo\Core\Adapters\Anthropic` |
| Lua | native | `praxo.adapters.anthropic` |
| Perl | native | `Praxo::Adapters::Anthropic` |
| Dart | native | `AnthropicModel`，同步与异步 transport |
| Erlang | native | `praxo_anthropic` |
| D | native (transport seam) | `AnthropicModel`；可注入 transport |
| C | native (transport seam) | `PxAnthropic`；调用方提供 HTTP transport；`px_anthropic_generate_stream` 重组 Anthropic SSE |
| C++ | native (transport seam) | `Anthropic`；调用方提供 HTTP transport |
| Fortran | native (transport seam) | `anthropic_compatible`；调用方提供 HTTP transport |
| Julia | native | `AnthropicModel`；可注入 transport |
| Nim | native | `newAnthropicCompatible`；可注入 transport |
| Haskell | native (transport seam) | `Praxo.Anthropic`；调用方提供 transport |
| OCaml | native (transport seam) | `anthropic_model`；调用方提供 transport |
| Swift | native | `AnthropicModel`，可注入 transport |
| V | native (transport seam) | `anthropic_compatible`；调用方提供 `ProviderTransport` |
| Zig | native | `anthropic.Adapter`；有界 `std.http` 默认传输与 `timeout_ms` 选项，可注入 transport，并重组 Anthropic SSE |
| MATLAB | native | `praxo.anthropic_compatible`；可注入 transport |
| GNU Octave | native | 共享 `praxo.anthropic_compatible` |
| 其他实现 | not implemented | 仅 OpenAI-compatible 端点使用 OpenAI 兼容适配器 |

## 模型（Gemini 原生）

| 语言 | 状态 | 说明 |
| --- | --- | --- |
| Go | native | `adapters/gemini` |
| Python | native | `praxo.adapters.gemini.GeminiModel` |
| TypeScript | native | `src/adapters/gemini.ts` |
| C# | native | `Praxo.Core.GeminiModel` |
| R | native (transport seam) | `gemini`；调用方可提供 `transport` |
| Elixir | native | `Praxo.Gemini` |
| Java | native | `adapters.GeminiModel` |
| Rust | native (transport seam) | `adapters::gemini`；调用方提供 transport |
| Ruby | native | `Praxo::Adapters::Gemini`；可注入 transport |
| PHP | native | `Praxo\Core\Adapters\Gemini` |
| Lua | native | `praxo.adapters.gemini` |
| Perl | native | `Praxo::Adapters::Gemini` |
| Dart | native | `GeminiModel`，同步与异步 transport |
| Erlang | native | `praxo_gemini` |
| D | native (transport seam) | `GeminiModel`；可注入 transport |
| C | native (transport seam) | `PxGemini`；调用方提供 HTTP transport；`px_gemini_generate_stream` 重组 Gemini SSE |
| C++ | native (transport seam) | `Gemini`；调用方提供 HTTP transport |
| Fortran | native (transport seam) | `gemini_compatible`；调用方提供 HTTP transport |
| Julia | native | `GeminiModel`；可注入 transport |
| Nim | native | `newGeminiCompatible`；可注入 transport |
| Haskell | native (transport seam) | `Praxo.Gemini`；调用方提供 transport |
| OCaml | native (transport seam) | `gemini_model`；调用方提供 transport |
| Swift | native | `GeminiModel`，可注入 transport |
| V | native (transport seam) | `gemini_compatible`；调用方提供 `ProviderTransport` |
| Zig | native | `gemini.Adapter`；有界 `std.http` 默认传输与 `timeout_ms` 选项，可注入 transport，并重组 Gemini SSE |
| MATLAB | native | `praxo.gemini_compatible`；可注入 transport |
| GNU Octave | native | 共享 `praxo.gemini_compatible` |
| 其他实现 | not implemented | 原生 generateContent 映射按采用顺序推进 |

## MCP

| 语言 | 状态 | 说明 |
| --- | --- | --- |
| Go | native | `adapters/mcp`；stdio 与 Streamable HTTP 2025-03-26 |
| Python | native | `praxo.adapters.mcp.MCPClient`；stdio 与 `mcp_http.StreamableHTTPTransport` |
| TypeScript | native | `src/adapters/mcp.ts`；stdio 与 `src/adapters/mcp-http.ts` |
| Java | native | `adapters.McpClient`；stdio 与 `McpStreamableHttpTransport` |
| Rust | native | `mcp::McpClient`；stdio 与调用方 `McpHttpTransport` seam 上的 `connect_http` |
| C# | native | `Praxo.Core.Adapters.McpClient`；stdio 与 `McpStreamableHttpTransport` |
| R | native (transport seam) | `mcp_client`；base R 的 stdio 需要调用方提供 transport |
| Elixir | native | `Praxo.Mcp`；stdio JSON-RPC，含 fake server 测试 |
| Ruby | native | `Praxo::Adapters::MCPClient`；stdio JSON-RPC，可注入 IO |
| PHP | native | `Praxo\Core\Adapters\MCPClient`；stdio JSON-RPC |
| Dart | native | `McpClient`；stdio JSON-RPC，支持同步/异步 transport seam |
| Erlang | native | `praxo_mcp`；stdio JSON-RPC，可注入 transport |
| Lua | native (transport seam) | `praxo.adapters.mcp`；调用方提供 transport |
| Perl / D / Delphi / Objective-C / Zig | native | stdio 与 Streamable HTTP 2025-03-26；测试与传输限制见英文逐语言矩阵 |
| Swift | native | `McpClient`、`StdioMcpTransport`、`HttpMcpTransport`；已做局部类型检查，完整本地 build 验证受阻 |
| C / C++ / Fortran / COBOL / Haskell / Julia / Nim / OCaml / V | native (transport seam) | 调用方提供 transport 或 transport program |
| MATLAB / GNU Octave | native (transport seam) | 共享 `praxo.mcp_client`；调用方提供 function handle |
| PowerShell | native (C# shared runtime) | 包装 C# MCP client 与 stdio/Streamable HTTP transport |
| Visual Basic / F# / Kotlin / Scala / Groovy / Clojure / JavaScript | inherited | 对应 C#、Java 或 TypeScript 运行时示例 |
| Shell / Lisp / Tcl / Prolog | bridge | 通过 Go Core |

MCP 支持指最小 client session：initialize、分页 tools/list 与 tools/call。它不代表
托管 MCP 服务、schema 晋级或生产认证。Python/TypeScript 已不只是 stdio 试点；
Elixir、Ruby、PHP、Dart、Erlang 也有 Streamable HTTP transport，Rust 使用调用方 HTTP seam。
本地 fake server/loopback 覆盖不是外部真实 MCP 服务验收。

## 插件宿主

原生进程宿主覆盖 Go、Python、TypeScript、Java、Rust、C#、PHP、Ruby、Elixir、
Erlang、D、Dart、Swift、Delphi、Objective-C、Haskell、OCaml、Julia、
Nim、V、Zig、C、C++、Fortran；部分通过 C bindings，Swift 的完整本地 build 验证受阻。
PowerShell 使用 C# 运行时。未列出的原生宿主不从 manifest 解析能力推断。
COBOL 有 Win32 C-host ABI 集成测试，不是独立原生监督 API。
MATLAB/Octave 使用共享 Java `praxo.PluginProcess` 适配器，Windows Octave 测试已有，
MATLAB 未运行验证；二进制载荷、并发调用与 cancel-before-kill 尚未实现。
进程宿主支持不代表 WASM/container 宿主支持；完整平台限制见[英文插件矩阵](https://axisvela.github.io/praxo-core/languages/adapter-status/#plugin-host)。

## Harmovela

| 语言 | 状态 | 说明 |
| --- | --- | --- |
| Go | native | `adapters/harmovela` |
| Python | native | `praxo.adapters.harmovela.HarmovelaSink` |
| TypeScript | native | `src/adapters/harmovela.ts` |
| Java | native | `adapters.HarmovelaSink` |
| Rust | native | `harmovela::Sink` |
| C# | native | `Praxo.Core.HarmovelaSink` |
| R | native | `harmovela_sink` |
| Elixir | native | `Praxo.HarmovelaSink` |
| Ruby | native | `Praxo::Adapters::HarmovelaSink` |
| PHP | native | `Praxo\Core\Adapters\HarmovelaSink` |
| Lua | native | `praxo.harmovela_sink` |
| Nim | native | `newHarmovelaSink` |
| Perl | native | `Praxo::Adapters::Harmovela` |
| Erlang | native | `praxo_harmovela` |
| Julia | native | `HarmovelaSink` |
| V | native | `harmovela_sink`；已用 V 0.5.2 与 `x.json2` 验证 |
| D | native | `HarmovelaSink` |
| Dart | native | `HarmovelaSink`；同步默认 transport 以 `HARMOVELA_HTTP` 失败关闭；需注入有界 transport |
| Haskell | native (transport seam) | `Praxo.Harmovela`；调用方提供 transport |
| Swift | native | `HarmovelaSink`，使用 URLSession transport |
| OCaml | native (transport seam) | `harmovela_sink`；调用方提供 transport |
| Delphi / Free Pascal | native | `TPraxoHarmovelaSink`；`fphttpclient` 默认传输拒绝重定向、读取时有界并设置 30 秒连接/I/O 超时，支持 `TimeoutMs`，并有 loopback 夹具 |
| Objective-C | native | `PraxoHarmovela` |
| MATLAB | native | `praxo.harmovela_sink` |
| GNU Octave | native | 共享 `praxo.harmovela_sink` |
| Zig | native | `harmovela`；有界 `std.http` 默认传输（30 秒整体请求超时、拒绝重定向、响应预算、`timeout_ms` 选项），并有 loopback 夹具 |
| C | native (transport seam) | `praxo_harmovela`；调用方提供 HTTP transport |
| C++ | native (transport seam) | `HarmovelaSink`；调用方提供 HTTP transport |
| Fortran | native (transport seam) | `harmovela`；调用方提供 HTTP transport |
| PowerShell | inherited | 使用 C# Core |
| COBOL | native (transport seam) | `praxo-harmovela`；调用方提供 transport program |
| 其他实现 | not implemented | 在有命名消费者或维护者时补齐 |

Harmovela 支持指按文档 envelope POST 事件的 HTTP sink。它不代表认证、投递保证、排序
或生产传输。各实现测试使用注入 transport 或 loopback fixture；未声明真实 Harmovela
服务。

## OpenTelemetry

OTLP 是 OpenTelemetry 导出协议，不是 OLTP。以下是实现形式，不是外部 collector 验收。

| 语言 | 状态 | 说明 |
| --- | --- | --- |
| Go | native | `adapters/otel`：`trace.Tracer` span 映射与 `metric.MeterProvider` 有界失败指标；exporter 由调用方配置 |
| Python / TypeScript / Java / Rust / C# / R | native (transport seam) | `OtelSink`/`otel_sink` 与失败指标；调用方提供 OTLP/HTTP transport |
| Ruby / PHP / Perl / Elixir / Erlang / Lua | native (transport seam) | 事件 span 与失败指标映射；调用方提供 transport |
| C / C++ / Fortran / Haskell / OCaml | native (transport seam) | 原生 span/指标映射；调用方提供 transport |
| Swift / D / Nim / V / Julia | native (transport seam) | 原生 span/指标映射；调用方提供 transport |
| MATLAB / GNU Octave | native (transport seam) | 共享 `praxo.otel_sink` 与 `praxo.otel_metrics_record_failure`；非 MATLAB 运行验证 |
| Dart | native (transport seam) | `OtelSink`、`OtelMetrics`；同步默认 transport 以 `OTEL_HTTP` 失败关闭，需注入有界 transport |
| Delphi / Free Pascal | native | `TPraxoOtelSink`、`TPraxoOtelMetrics`；有界 `fphttpclient` 默认 transport，可注入替代 |
| Objective-C | native (transport seam) | `PXROtelSink`、`PXROtelMetricsPayload`、`PXROtelMetricsSend` |
| Zig | native | `otel.Sink`、`otel.Metrics`；有界默认 OTLP/HTTP transport 与 loopback fixture |
| COBOL | native (transport seam) | `praxo-otel`、`praxo-otel-metrics`；调用方提供 transport program |
| PowerShell | inherited | 使用 C# Core；另有失败指标命令包装 |
| Visual Basic / F# | inherited | C# 共享运行时示例 |
| Kotlin / Scala / Groovy / Clojure | inherited | Java 共享运行时示例 |
| JavaScript | inherited | TypeScript 共享运行时示例 |
| Shell / Lisp / Tcl / Prolog | bridge | 通过 Go bridge |

事件数据默认排除，需显式允许字段；session/run 关联标识默认不导出。
`0.5.0` 的 `lifecycle-v1` 模式使用真实 run/policy/model/tool/attempt 生命周期 hook，
30 个活动 Core 实现有对应源码与本地注入 transport 测试；COBOL 保留 `0.4.0`，不属于该声明。
这不提供 collector、采样策略、生产 exporter 或远端后端验收；版本与制品验收另行核对。

## 委派

| 语言范围 | 状态 | 说明（入口名各语言不同，不再统一叫 `contract04`） |
| --- | --- | --- |
| Go | native (governed) | `pkg/agent/governeddelegation`；`contract04` 仅作保留别名 |
| Python / TypeScript / Java / Rust / C# / Ruby / PHP / Elixir / Dart / Swift / D / Delphi / V | native (governed) | 各语言受治理委派入口（如 `praxo.contract04.DelegationManager`、`Contract04Delegation` 等），旧 `SubagentManager` 已移除；见英文逐语言符号 |
| R / C / C++ / Fortran / Haskell / OCaml / Objective-C / Nim / Zig / Julia | native (governed) | R `governed_delegation`/`delegation04_submit`、C `px_deleg04_manager_*`、C++ `praxo::contract04::DelegationManager`、Fortran `praxo_contract04_delegation_*`、Haskell `Praxo.Contract04.Delegation.newDelegationManager`、OCaml `Praxo_contract04_delegation`、ObjC `PXRContract04DelegationManager`、Nim `newDelegation04`（需 `--mm:atomicArc`）、Zig `src/contract04/delegation.zig`、Julia `contract04.DelegationManager` |
| Perl / Lua / Erlang | native (governed) | Perl `Praxo::Contract04::Delegation`、Lua `praxo.contract04` delegation manager、Erlang `praxo_contract04_delegation` 账本与治理轨迹 |
| MATLAB / GNU Octave | native (governed) | 共享 `praxo.delegation04_manager` / `praxo.delegation04_root`（串行准入；仅 Octave 有运行证据） |
| PowerShell | native (C# shared runtime) | 继承 C# Core 治理委派 |
| COBOL | native (governed) | `praxo-contract04-delegation` / `praxo-contract04-dlg-agent`（串行，绑定 `0.4.0`，不在活动 `0.5.0` 声明内） |
| 共享运行时示例 | inherited | 继承对应 Core，不是独立框架实现 |
| Shell / Lisp / Tcl / Prolog | bridge | 通过 Go Core |

30 个活动 Core 源码绑定为 `0.5.0` 并保留 DELEG4 受治理委派组件，COBOL 绑定 `0.4.0`。
治理引擎执行策略继承、冻结并收窄的工具范围、共享预算与深度约束；部分实现是串行准入或模块函数/句柄接口，
不是所有实现都有异步 `Manager` 类。低层 DTO、裸 `subagent_run` / runner 本身不提供治理。
后续入口命名统一收敛到无版本 `governed_delegation` 族（见[roadmap P0](../project/planning/roadmap.md)）。
见[委派与检索](../reference/delegation-and-retrieval.md)；不声明远端 worker 或持久任务服务。

## 检索

| 语言范围 | 状态 | 说明 |
| --- | --- | --- |
| Go / Python / TypeScript / Java / Rust / C# / R | native | document/query/limit 接缝 |
| Ruby / PHP / Perl / Elixir / Erlang / Dart / Lua | native | 原生 document 与函数/callback 适配器 |
| C / C++ / Fortran / Haskell / OCaml / Swift / D | native | 原生文档与检索接缝 |
| Delphi / Free Pascal / Objective-C / Nim / V / Zig / Julia | native | 原生文档与检索接缝 |
| MATLAB / GNU Octave | native | 共享 `praxo.document`、`praxo.retrieve_documents` |
| COBOL | native | `praxo-retriever` callback 接缝 |
| PowerShell | inherited (wrapper) | 包装 C# `Retriever` |

不内置 embedding model、向量数据库、排序服务或搜索质量保证。

## Sandbox (KELIVELA)

可选适配器将 KELIVELA 会话映射为文件与命令工具。沙箱服务负责真实隔离和 provider；
接口、SDK 或 loopback 测试不能证明隔离强度、真实 provider 兼容性或生产清理结果。

| 语言范围 | 状态 | 说明 |
| --- | --- | --- |
| Go | native | `adapters/kelivela`；VFS、executor、sandbox 与 workspace session 映射 |
| Python / TypeScript / Rust / C# / PHP / Ruby | native | 使用各自 KELIVELA Open 客户端 |
| Elixir / Erlang / Julia / Perl / Lua / Nim / V / Zig | native | 使用各自 KELIVELA Open 客户端 |
| MATLAB / GNU Octave | native | 共享 `praxo.kelivela_*`，使用 Octave 客户端 |
| Java / Haskell / OCaml / Dart / Swift / R / D | native (transport seam) | 调用方提供 transport；Java 为会话与五个 `fs.*` 工具映射，不推断命令能力 |
| C / C++ / Fortran / COBOL | native (transport seam) | 调用方提供 transport 或 transport program |
| Delphi / Free Pascal | native (transport seam) | `TPraxoKelivela`；调用方 transport 或 `fphttpclient` |
| Objective-C | native (transport seam) | `PXRKelivelaConfigCreate`/`PXRKelivelaOpen`/`PXRKelivelaTools` |
| PowerShell | native (shared runtime) | C# Core 上的配置、会话与工具命令 |
| Kotlin / Scala / Groovy / Clojure | inherited | KELIVELA Open Java 客户端上的 JVM 示例 |

适配器校验 endpoint、token、template、TTL 与 cleanup mode；`destroy` 等待确认销毁，
`detach` 保留运行中的 sandbox。文件与命令工具仍须经过各框架实现自身的策略与最终参数授权。

## 新增原生适配器

1. 使用该语言已有的 model/tool/event 接缝；不要为了移植扩大 Go API。
2. 用注入 transport 或 loopback fixture 增加确定性测试。
3. 更新本页与语言 README 或 REGISTRY 条目。
4. 运行该语言的 conformance、API snapshot 与原生测试。
5. 明确 streaming、依赖和 provider 验证限制。
