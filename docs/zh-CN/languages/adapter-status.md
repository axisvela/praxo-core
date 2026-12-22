# 适配器状态

本页跟踪 Model provider、MCP tool session 与 Harmovela 事件投递的原生适配器覆盖。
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
| C | native (transport seam) | `PxOpenAICompatible`；调用方提供 HTTP transport；`px_openai_generate_stream` 重组 SSE 内容、工具调用、usage 与 finish reason；`px_openai_generate_stream_chunks` 提供可中断的分块 transport 并增量触发 `on_delta` |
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
| C | native (transport seam) | `PxOpenAICompatible`；调用方提供 HTTP transport；`px_openai_generate_stream` 重组 SSE 内容、工具调用、usage 与 finish reason；`px_openai_generate_stream_chunks` 提供可中断的分块 transport 并增量触发 `on_delta` |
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
| C | native (transport seam) | `PxOpenAICompatible`；调用方提供 HTTP transport；`px_openai_generate_stream` 重组 SSE 内容、工具调用、usage 与 finish reason；`px_openai_generate_stream_chunks` 提供可中断的分块 transport 并增量触发 `on_delta` |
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
| Go | native | `adapters/mcp` |
| Python | native | `praxo.adapters.mcp.MCPClient`；stdio JSON-RPC，含 fake server 测试 |
| TypeScript | native | `src/adapters/mcp.ts`；stdio JSON-RPC，含 fake server 测试 |
| Java | native | `adapters.McpClient`；stdio JSON-RPC，含 fake server self-test |
| Rust | native | `mcp::McpClient`；stdio JSON-RPC，含 fake server 测试 |
| C# | native | `Praxo.Core.Adapters.McpClient`；stdio JSON-RPC，含 fake server 测试 |
| R | native (transport seam) | `mcp_client`；base R 的 stdio 需要调用方提供 transport |
| Elixir | native | `Praxo.Mcp`；stdio JSON-RPC，含 fake server 测试 |
| Ruby | native | `Praxo::Adapters::MCPClient`；stdio JSON-RPC，可注入 IO |
| PHP | native | `Praxo\Core\Adapters\MCPClient`；stdio JSON-RPC |
| Dart | native | `McpClient`；stdio JSON-RPC，支持同步/异步 transport seam |
| Erlang | native | `praxo_mcp`；stdio JSON-RPC，可注入 transport |
| Lua | native (transport seam) | `praxo.adapters.mcp`；调用方提供 transport |
| 其他实现 | not implemented | 按采用顺序补齐原生 MCP client |

MCP 支持指最小 client session：initialize、分页 tools/list 与 tools/call。它不代表
托管 MCP 服务、schema 晋级或生产认证。Python/TypeScript 是 stdio 试点；未声明真实
MCP 服务或远端 transport。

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
| C | native (transport seam) | `PxOpenAICompatible`；调用方提供 HTTP transport；`px_openai_generate_stream` 重组 SSE 内容、工具调用、usage 与 finish reason；`px_openai_generate_stream_chunks` 提供可中断的分块 transport 并增量触发 `on_delta` |
| C++ | native (transport seam) | `HarmovelaSink`；调用方提供 HTTP transport |
| Fortran | native (transport seam) | `harmovela`；调用方提供 HTTP transport |
| PowerShell | inherited | 使用 C# Core |
| COBOL | not implemented | 无 HTTP transport；无 event sink 集成 |
| 其他实现 | not implemented | 在有命名消费者或维护者时补齐 |

Harmovela 支持指按文档 envelope POST 事件的 HTTP sink。它不代表认证、投递保证、排序
或生产传输。各实现测试使用注入 transport 或 loopback fixture；未声明真实 Harmovela
服务。

## 新增原生适配器

1. 使用该语言已有的 model/tool/event 接缝；不要为了移植扩大 Go API。
2. 用注入 transport 或 loopback fixture 增加确定性测试。
3. 更新本页与语言 README 或 REGISTRY 条目。
4. 运行该语言的 conformance、API snapshot 与原生测试。
5. 明确 streaming、依赖和 provider 验证限制。
