# Adapter Status

This page tracks native adapter coverage for Model providers, MCP tool sessions,
Harmovela event delivery, and KELIVELA sandbox sessions. Contract conformance
and behavior coverage are separate; an adapter is not production or provider
evidence.

## Three Evidence Layers

Read adapter rows at one of three layers. Do not collapse them into one claim.

| Layer | What it proves | What it does not prove |
| --- | --- | --- |
| Contract complete | Declared vectors, parity inventory, and API snapshot pass for the language's declared scope | That an adapter exists or that a real provider/MCP/Harmovela service was exercised |
| Adapter available | An in-tree, transport-seam, inherited, or bridge adapter maps the shared contract | That the adapter was run against a live provider or external service |
| Integration verified | A recorded run used a real model endpoint, real MCP service, or Harmovela integration with a fixed version, environment, and date | Production readiness, all-provider coverage, or Go feature parity |

A language can be contract-complete without a native adapter, and can have an
adapter without integration verification. The matrix and support pages must say
which layer a claim uses.

Status words:

- `native`: an in-tree adapter for this implementation.
- `native (transport seam)`: request/response mapping is in-tree, but the caller
  supplies the HTTP transport.
- `inherited`: the implementation uses another Core runtime that provides the
  adapter.
- `bridge`: the implementation runs the Go Core through the bridge.
- `not implemented`: no adapter exists; do not claim support.

These labels describe implementation form, not verification results. Record the
default transport branch, platform, injected/loopback/remote test evidence, and
artifact source separately. A caller-supplied seam is not inherently a defect,
but its timeout, cancellation, response-budget and redirect responsibilities
must be explicit. Do not infer live-provider acceptance from mapping tests.

## Model (OpenAI-Compatible)

| Language | Status | Notes |
| --- | --- | --- |
| Go | native | `adapters/openaicompat` |
| Python | native | `praxo.adapters.openaicompat` |
| TypeScript | native | `src/adapters/openaicompat.ts` |
| Java | native | `adapters.OpenAICompatibleModel` |
| Rust | native | `openai_compat::OpenAICompatible` behind optional `http-ureq`; `parse_stream` always available |
| C# | native | `Praxo.Core.OpenAiCompatible`; 16 MiB success responses, 64 KiB bounded error diagnostics |
| Ruby | native | `Praxo::Adapters::OpenAICompatible`; `generate_stream` reassembles SSE content, tool calls, usage, and finish reason |
| PHP | native | `Praxo\Core\Adapters\OpenAICompatible`; implements `StreamingModel` and reassembles SSE content, tool calls, usage, and finish reason |
| Elixir | native | `Praxo.OpenAICompatible`; `streaming_model/1` and SSE reassembly cover content, tool calls, usage, and finish reason |
| Lua | native | `praxo.openai_compatible`; default transport invokes external `curl` executable (connect/total timeouts, 16 MiB normal / 64 MiB stream caps) and delivers SSE deltas incrementally as lines arrive |
| Perl | native | `Praxo::Adapters::OpenAICompatible`; `generate_stream` reassembles SSE content, tool calls, usage, and finish reason |
| Nim | native | `praxo/adapters/openai_compatible`; built-in HTTP/1.1 transport over Nim std sockets with monotonic total deadline and 16 MiB normal / 64 MiB SSE limit, delivering SSE deltas incrementally as lines arrive; HTTPS requires `-d:ssl`, runtime OpenSSL, and a trust store |
| R | native | `openai_compatible` adapter; `openai_compatible_streaming_model` delivers SSE deltas incrementally from the default `curl` pipe and reassembles content, tool calls, usage, and finish reason |
| Erlang | native | `praxo_openai_compatible`; `streaming_model/1` and `generate_stream/3` deliver SSE deltas incrementally from the default `httpc` stream path and reassemble content, tool calls, usage, and finish reason |
| Julia | native | `OpenAICompatibleModel`; `generate_stream` reassembles SSE content, tool calls, usage, and finish reason |
| V | native | `praxo.openaicompat`; verified with V 0.5.2 and `x.json2`; SSE streaming reassembly |
| Dart | native | `OpenAiCompatibleModel` with injected synchronous transport and timeout-enforcing async transport; default synchronous HTTP fails closed with `PROVIDER_HTTP`; `generateStream` reassembles SSE content, tool calls, usage, and finish reason |
| Haskell | native (transport seam) | Caller supplies `Transport`; no bundled HTTP client; SSE streaming reassembly |
| Swift | native | `OpenAICompatibleModel` with URLSession transport; SSE streaming reassembly |
| OCaml | native (transport seam) | Caller supplies `transport`; no bundled HTTP client; SSE streaming reassembly |
| Delphi / Free Pascal | native | `TPraxoOpenAIAdapter` with FPC `fphttpclient` default transport; rejects redirects, bounds response reads and 30-second connect/I/O timeouts, supports `TimeoutMs`, and reassembles SSE; default loopback fixtures cover success, redirect, and timeout |
| Objective-C | native | `PXROpenAIGenerate` with injectable transport; default NSURLConnection transport rejects redirects, bounds reads incrementally (16 MiB regular, 64 MiB streams), and delivers SSE deltas incrementally as lines arrive |
| MATLAB | native | `praxo.openai_compatible`; JVM `HttpURLConnection` rejects redirects, configures connect/read timeouts, applies the 16 MiB normal / 64 MiB SSE budget during byte reads with a 1 MiB single-line cap and 64 KiB bounded error diagnostics, and calls SSE handlers as lines arrive. Without a JVM, the default transport fails before sending and requires an injected transport. Whole-request/write deadlines are not established; native MATLAB runtime acceptance is not recorded |
| GNU Octave | native | Shared `praxo.openai_compatible`; default Java `HttpURLConnection` requires a JVM, sends raw JSON, rejects redirects, applies the 16 MiB normal / 64 MiB SSE budget during byte reads with a 1 MiB single-line cap and 64 KiB bounded error diagnostics, and calls SSE handlers as lines arrive. Whole-request/write deadlines are not established |
| Zig | native | `openaicompat.Adapter` with bounded `std.http` default transport (30-second whole-request timeout, redirect refusal, 16 MiB normal / 64 MiB stream budgets, `timeout_ms` option); SSE streaming reassembly; default loopback fixtures cover success, redirect, and timeout |
| C | native (transport seam) | `PxOpenAICompatible`; caller supplies HTTP transport; `px_openai_generate_stream` reassembles SSE content, tool calls, usage, and finish reason; `px_openai_generate_stream_chunks` adds an interruptible chunked transport with incremental `on_delta` callbacks |
| C++ | native (transport seam) | `OpenAICompatible`; caller supplies HTTP and streaming transports; `OpenAICompatibleStreamTransport` reassembles SSE content, tool calls, usage, and finish reason; `OpenAICompatibleChunkTransport` adds interruptible chunked delivery with incremental `on_delta` callbacks |
| Fortran | native (transport seam) | `openai_compatible`; caller supplies HTTP transport; `generate_stream` reassembles SSE content, tool calls, usage, and finish reason; `chunk_transport` with `openai_chunk_transport` adds interruptible chunked delivery and incremental delta callbacks |
| D | native (transport seam) | `OpenAICompatibleModel`; caller may inject transport; SSE streaming reassembly |
| COBOL | native (transport seam) | `praxo-openai`; caller supplies a transport program and an optional delta program; SSE streaming reassembles content, tool calls, usage, and finish reason; per-message assistant tool-call history is emitted from `history.cpy`, while tool declarations remain in provider options |
| PowerShell | inherited | Uses the C# Core |
| Visual Basic / F# | inherited | Samples over the C# Core |
| Kotlin / Scala / Groovy / Clojure | inherited | Samples over the Java Core |
| JavaScript | inherited | Sample over the TypeScript Core |
| Shell / Lisp / Tcl / Prolog | bridge | Uses the Go Core through the bridge |

Streaming-capable OpenAI-compatible adapters reassemble SSE content, fragmented
tool calls, usage, and `finish_reason`: Go, Python, TypeScript, Java, Rust, C#,
R, C, C++, Fortran, Erlang, COBOL, Ruby, PHP, Elixir, Lua, Dart, Perl, Julia, MATLAB, GNU Octave, Nim, V, Zig, Delphi, Swift, OCaml, Objective-C, Haskell, and D. C provides `px_openai_generate_stream_chunks`, C++ provides `OpenAICompatibleChunkTransport`, and Fortran provides `openai_chunk_transport` for chunked delivery, while COBOL uses its caller-supplied delta program; MATLAB without a JVM fails before sending and requires an injected transport. All declared Core OpenAI-compatible adapters now have streaming coverage.

The baseline mapping is documented in the
[OpenAI-compatible model adapter](../reference/openai-compatible-adapter.md).
OpenAI, DeepSeek, Kimi/Moonshot, OpenRouter, Groq, and Together use this adapter
with different base URLs; the Python and TypeScript implementations expose
provider presets.

## Model (Anthropic Native)

| Language | Status | Notes |
| --- | --- | --- |
| Go | native | `adapters/anthropic` |
| Python | native | `praxo.adapters.anthropic.AnthropicModel`; SSE streaming reassembly |
| TypeScript | native | `src/adapters/anthropic.ts`; SSE streaming reassembly |
| C# | native | `Praxo.Core.AnthropicModel`; SSE streaming reassembly |
| R | native (transport seam) | `anthropic`; caller may supply `transport`; `anthropic_streaming_model` reassembles SSE |
| Elixir | native | `Praxo.Anthropic`; `streaming_model/1` reassembles Anthropic SSE |
| Java | native | `adapters.AnthropicModel`; SSE streaming reassembly |
| Rust | native (transport seam) | `adapters::anthropic`; caller supplies transport; `StreamingModel` via `send_stream` |
| Ruby | native | `Praxo::Adapters::Anthropic`; injectable transport; `generate_stream` reassembles Anthropic SSE |
| PHP | native | `Praxo\Core\Adapters\Anthropic`; implements `StreamingModel` with Anthropic SSE |
| Lua | native | `praxo.adapters.anthropic`; `stream` reassembles Anthropic SSE |
| Perl | native | `Praxo::Adapters::Anthropic`; `generate_stream` reassembles Anthropic SSE |
| Dart | native | `AnthropicModel` with sync and async transport paths; `generateStream` reassembles Anthropic SSE |
| Erlang | native | `praxo_anthropic`; `streaming_model/1` reassembles Anthropic SSE |
| D | native (transport seam) | `AnthropicModel`; caller may inject transport; SSE streaming reassembly |
| COBOL | native (transport seam) | `praxo-anthropic`; caller supplies a transport program; maps system messages, tools, tool choice, text, tool use, and usage |
| C | native (transport seam) | `PxAnthropic`; caller supplies HTTP transport; `px_anthropic_generate_stream` reassembles Anthropic SSE |
| C++ | native (transport seam) | `Anthropic`; caller supplies HTTP and streaming transports; Anthropic SSE reassembly |
| Fortran | native (transport seam) | `anthropic_compatible`; caller supplies HTTP transport; `generate_stream` reassembles Anthropic SSE |
| Julia | native | `AnthropicModel`; injectable transport; `generate_stream` reassembles Anthropic SSE |
| Nim | native | `newAnthropicCompatible`; injectable transport; `generateStream` reassembles Anthropic SSE |
| Haskell | native (transport seam) | `Praxo.Anthropic`; caller supplies transport; `generateAnthropicStream` reassembles Anthropic SSE |
| OCaml | native (transport seam) | `anthropic_model`; caller supplies transport; `anthropic_generate_stream` reassembles Anthropic SSE |
| Swift | native | `AnthropicModel` with injectable transport; `generateStream` reassembles Anthropic SSE |
| V | native (transport seam) | `anthropic_compatible`; caller supplies `ProviderTransport`; `generate_stream` reassembles Anthropic SSE |
| Zig | native | `anthropic.Adapter`; bounded `std.http` default transport with `timeout_ms`, injectable transport, and `generateStream` SSE reassembly |
| MATLAB | native | `praxo.anthropic_compatible`; injectable transport; `onDelta` reassembles Anthropic SSE |
| GNU Octave | native | Shared `praxo.anthropic_compatible`; `onDelta` reassembles Anthropic SSE |
| Delphi / Free Pascal | native | `TPraxoAnthropicAdapter`; FPC `fphttpclient` default transport with redirect refusal, bounded reads, 30-second connect/I/O timeouts, and `TimeoutMs`; `GenerateStream` reassembles Anthropic SSE |
| Objective-C | native | `PXRAnthropicGenerate` with injectable transport; `PXRAnthropicGenerateStream` reassembles Anthropic SSE |
| PowerShell | inherited | Uses the C# Core |
| Visual Basic / F# | inherited | Samples over the C# Core |
| Kotlin / Scala / Groovy / Clojure | inherited | Samples over the Java Core |
| JavaScript | inherited | Sample over the TypeScript Core |
| Shell / Lisp / Tcl / Prolog | bridge | Uses the Go Core through the bridge |
| All other implementations | not implemented | Use the OpenAI-compatible adapter only for OpenAI-compatible endpoints |

Anthropic SSE streaming reassembles `message_start`, text deltas, tool-use JSON
deltas, `message_delta`, and `message_stop` for Go, Python, TypeScript, Java, Rust,
C#, R, Elixir, Ruby, PHP, Lua, Perl, Dart, Erlang, D, C++, C, Fortran, Julia, Nim, Haskell, OCaml, Swift, V, Zig, MATLAB, GNU Octave, Delphi, Objective-C, and COBOL. Other Anthropic adapters remain non-streaming.

## Model (Gemini Native)

| Language | Status | Notes |
| --- | --- | --- |
| Go | native | `adapters/gemini`; SSE streaming reassembly |
| Python | native | `praxo.adapters.gemini.GeminiModel`; SSE streaming |
| TypeScript | native | `src/adapters/gemini.ts`; SSE streaming |
| C# | native | `Praxo.Core.GeminiModel`; SSE streaming |
| R | native (transport seam) | `gemini`; caller may supply `transport`; SSE streaming |
| Elixir | native | `Praxo.Gemini`; `streaming_model/1` reassembles Gemini SSE |
| Java | native | `adapters.GeminiModel`; SSE streaming |
| Rust | native (transport seam) | `adapters::gemini`; caller supplies transport; `StreamingModel` via `send_stream` |
| Ruby | native | `Praxo::Adapters::Gemini`; injectable transport; `generate_stream` reassembles Gemini SSE |
| PHP | native | `Praxo\Core\Adapters\Gemini`; implements `StreamingModel` with Gemini SSE |
| Lua | native | `praxo.adapters.gemini`; `stream` reassembles Gemini SSE |
| Perl | native | `Praxo::Adapters::Gemini`; `generate_stream` reassembles Gemini SSE |
| Dart | native | `GeminiModel`; `generateStream` reassembles Gemini SSE |
| Erlang | native | `praxo_gemini`; `streaming_model/1` reassembles Gemini SSE |
| D | native (transport seam) | `GeminiModel`; caller may inject transport; SSE streaming |
| COBOL | native (transport seam) | `praxo-gemini`; caller supplies a transport program; maps system instructions, tools, tool choice, text, function calls, usage, and Gemini SSE streaming |
| C | native (transport seam) | `PxGemini`; caller supplies HTTP transport; `px_gemini_generate_stream` reassembles Gemini SSE |
| C++ | native (transport seam) | `Gemini`; caller supplies HTTP and streaming transports; Gemini SSE reassembly |
| Fortran | native (transport seam) | `gemini_compatible`; caller supplies HTTP transport; `generate_stream` reassembles Gemini SSE |
| Julia | native | `GeminiModel`; injectable transport; `generate_stream` reassembles Gemini SSE |
| Nim | native | `newGeminiCompatible`; injectable transport; `generateStream` reassembles Gemini SSE |
| Haskell | native (transport seam) | `Praxo.Gemini`; caller supplies transport; `generateGeminiStream` reassembles Gemini SSE |
| OCaml | native (transport seam) | `gemini_model`; caller supplies transport; `gemini_generate_stream` reassembles Gemini SSE |
| Swift | native | `GeminiModel` with injectable transport; `generateStream` reassembles Gemini SSE |
| V | native (transport seam) | `gemini_compatible`; caller supplies `ProviderTransport`; `generate_stream` reassembles Gemini SSE |
| Zig | native | `gemini.Adapter`; bounded `std.http` default transport with `timeout_ms`, injectable transport, and `generateStream` Gemini SSE reassembly |
| MATLAB | native | `praxo.gemini_compatible`; injectable transport; `onDelta` reassembles Gemini SSE |
| GNU Octave | native | Shared `praxo.gemini_compatible`; `onDelta` reassembles Gemini SSE |
| Delphi / Free Pascal | native | `TPraxoGeminiAdapter`; FPC `fphttpclient` default transport with redirect refusal, bounded reads, 30-second connect/I/O timeouts, and `TimeoutMs`; `GenerateStream` reassembles Gemini SSE |
| Objective-C | native | `PXRGeminiGenerate` with injectable transport; `PXRGeminiGenerateStream` reassembles Gemini SSE |
| PowerShell | inherited | Uses the C# Core |
| Visual Basic / F# | inherited | Samples over the C# Core |
| Kotlin / Scala / Groovy / Clojure | inherited | Samples over the Java Core |
| JavaScript | inherited | Sample over the TypeScript Core |
| Shell / Lisp / Tcl / Prolog | bridge | Uses the Go Core through the bridge |
| All other implementations | not implemented | Native generateContent mapping follows adoption order |

Gemini SSE streaming reassembles `:streamGenerateContent?alt=sse` text deltas,
complete function calls, usage metadata, and finish reasons for every Gemini
adapter listed above.

## Plugin Host

| Language | Status | Detail |
| --- | --- | --- |
| Go | native | `pkg/plugin/host/process`; process, WASM, TCK, containment tests |
| Python | native | `ProcessHost`; JSON-Lines, token auth, health, timeout, cancel |
| TypeScript | native | `ProcessHost`; JSON-Lines, token auth, health, timeout, cancel |
| Rust | native | `plugin_process::ProcessHost`; JSON-Lines, timeout, cancel |
| C# | native | `PluginProcessHost`; JSON-Lines, timeout, cancel |
| Dart | native | `PluginProcessHost`; JSON-Lines, timeout, cancel |
| Ruby | native | `Praxo::PluginProcessHost`; JSON-Lines, timeout, cancel |
| Elixir | native | `Praxo.PluginProcess`; JSON-Lines, timeout, cancel |
| Erlang | native | `praxo_plugin_process`; JSON-Lines, timeout, cancel |
| Haskell | native | `Praxo.PluginProcess`; JSON-Lines, timeout |
| V | native | `PluginProcessHost`; JSON-Lines, timeout |
| OCaml | native | `start_plugin_process`; JSON-Lines, timeout, cancel |
| Fortran | native (C bindings) | `plugin_process_start`; JSON-Lines, timeout |
| Zig | native (C bindings) | `plugin_process.start`; JSON-Lines, timeout |
| Julia | native | `ProcessHost`; JSON-Lines, token auth, timeout |
| D | native | `ProcessHost`; JSON-Lines, token auth |
| C | native (Windows/POSIX) | `PxPluginProcess`; JSON-Lines, configurable start/invoke timeout that terminates the child (no cancel-before-terminate) |
| Swift | native (parse-only locally) | `PluginProcessHost`; full build blocked by local SDK |
| Java | native | `plugin.ProcessHost`; JSON-Lines, token auth, timeout, cancel |
| Delphi | native | `praxo_plugin_process`; JSON-Lines, token auth |
| PHP | native | `PluginProcessHost`; JSON-Lines, token auth |
| Objective-C | native (C bindings) | `PXRPluginProcess`; JSON-Lines, token auth, configurable start/invoke timeout that terminates the child (no cancel-before-terminate) |
| Nim | native (C bindings) | `plugin_process.start`; JSON-Lines, token auth |
| C++ | native (C bindings) | `ProcessPluginHost`; JSON-Lines, token auth |

Manifest parsing, lifecycle states, and registry validation remain available in
every listed Core. Process host conformance does not imply WASM or container
hosting. COBOL now has a locally verified Win32 C-host ABI integration test
(`tests/run_plugin_process.py`), not a separate native supervision API.
The shared MATLAB/Octave `praxo.PluginProcess` Java adapter passes Windows
Octave echo, denial, timeout, and stop tests; MATLAB is not runtime-verified.
This adapter remains partial: binary payloads, concurrent calls, and
cancel-before-kill are not implemented.
## MCP

| Language | Status | Notes |
| --- | --- | --- |
| Go | native | `adapters/mcp`; stdio and Streamable HTTP 2025-03-26 |
| Python | native | `praxo.adapters.mcp.MCPClient`; stdio, plus `mcp_http.StreamableHTTPTransport` for Streamable HTTP 2025-03-26 |
| TypeScript | native | `src/adapters/mcp.ts`; stdio, plus `src/adapters/mcp-http.ts` for Streamable HTTP 2025-03-26 |
| Java | native | `adapters.McpClient`; stdio, plus `McpStreamableHttpTransport` for Streamable HTTP 2025-03-26; loopback self-test covers handshake/list/call/DELETE, SSE, redirect refusal, response budget, pagination limit, header/body timeouts and cleanup |
| Rust | native | `mcp::McpClient`; stdio, plus `McpClient::connect_http` over a caller-supplied `McpHttpTransport` seam for Streamable HTTP 2025-03-26 |
| C# | native | `Praxo.Core.Adapters.McpClient`; stdio, plus `McpStreamableHttpTransport` for Streamable HTTP 2025-03-26 |
| R | native (transport seam) | `mcp_client`; base R needs caller-supplied transport for stdio |
| Elixir | native | `Praxo.Mcp`; stdio, plus `Praxo.McpHttp.transport` for Streamable HTTP 2025-03-26; loopback coverage includes redirect refusal, empty non-2xx rejection and timeout mapping |
| Ruby | native | `Praxo::Adapters::MCPClient`; stdio, plus `HttpMCPTransport` for Streamable HTTP 2025-03-26; loopback coverage includes session/protocol headers, SSE, DELETE, redirect refusal, empty non-2xx rejection and timeout mapping |
| PHP | native | `Praxo\Core\Adapters\MCPClient`; stdio, plus `HttpMCPTransport` for Streamable HTTP 2025-03-26 |
| Dart | native | `McpClient`; stdio, plus `McpStreamableHttpTransport` for Streamable HTTP 2025-03-26; loopback coverage includes session/protocol headers, SSE, DELETE, redirect refusal, 8 MiB response bound and header/body timeouts |
| Erlang | native | `praxo_mcp`; stdio, plus `praxo_mcp_http:transport/2` for Streamable HTTP 2025-03-26 |
| Perl | native | `Praxo::Adapters::MCP`; stdio, plus `Praxo::Adapters::MCPHTTP` for Streamable HTTP 2025-03-26 |
| D | native | `praxo.mcp.McpClient`; stdio, plus `HttpMcpTransport` for Streamable HTTP 2025-03-26 |
| Delphi / Free Pascal | native | `TPraxoMcpClient`; stdio and `TPraxoHttpMcpTransport` for Streamable HTTP 2025-03-26 with redirect refusal, bounded reads, timeout classification (`MCP_TIMEOUT`), and loopback success/redirect/timeout fixtures |
| Objective-C | native | `PXRMcpClient`; stdio and `PXRHttpMcpTransport` for Streamable HTTP 2025-03-26 |
| Zig | native | `mcp.Client`; stdio and curl-backed `HttpTransport` for Streamable HTTP 2025-03-26 |
| Swift | native | `McpClient`, `StdioMcpTransport`, `HttpMcpTransport`; typechecked locally, full build blocked |
| Lua | native (transport seam) | `praxo.adapters.mcp`; caller supplies transport |
| C | native (transport seam) | `PxMcpClient`; caller supplies `PxMcpTransport` |
| C++ | native (transport seam) | `McpClient`; caller supplies `McpTransport` |
| Fortran | native (transport seam) | `mcp_client`; caller supplies transport |
| COBOL | native (transport seam) | `praxo-mcp`; caller supplies a transport program |
| PowerShell | native (C# shared runtime) | `Connect-PraxoMcp`, `Get-PraxoMcpTools`, `Invoke-PraxoMcpTool`; wraps the C# MCP client and stdio/Streamable HTTP transports |
| Haskell | native (transport seam) | `Praxo.Mcp`; caller supplies `McpTransport` |
| Julia | native (transport seam) | `mcp_client`; caller supplies transport |
| MATLAB | native (transport seam) | `praxo.mcp_client`; caller supplies a function handle |
| GNU Octave | native (transport seam) | Shared `praxo.mcp_client` implementation |
| Nim | native (transport seam) | `praxo/adapters/mcp`; caller supplies transport |
| OCaml | native (transport seam) | `mcp_client`; caller supplies transport |
| V | native (transport seam) | `praxo.mcp`; caller supplies `McpTransport` |
| Visual Basic / F# | inherited | Samples over the C# Core |
| Kotlin / Scala / Groovy / Clojure | inherited | Samples over the Java Core |
| JavaScript | inherited | Sample over the TypeScript Core |
| Shell / Lisp / Tcl / Prolog | bridge | Uses the Go Core through the bridge |
| All other implementations | not implemented | MCP clients follow the model baseline in adoption order. Missing clients are not yet implemented, not a documented language limitation: a native stdio client or a caller-supplied request/response transport seam is feasible wherever the runtime can provide the transport. |

MCP support means a minimal client session that can initialize, list tools with
pagination, and call a tool. It does not imply a hosted MCP service, schema
promotion, or production authentication. The Go reference provides stdio and
Streamable HTTP 2025-03-26. Streamable HTTP clients also exist for Python,
TypeScript, C#, Java, Rust (caller-supplied seam), Ruby, PHP, Elixir, Erlang,
Dart, Perl, D, Delphi, Objective-C, and Zig; Swift defines an HTTP transport but
its full local build verification is blocked. R, Lua, C, C++, Fortran, COBOL,
Haskell, Julia, MATLAB, GNU Octave, Nim, OCaml, and V provide caller-supplied
transport seams; PowerShell wraps the C# client and transports. No live MCP
server or remote-service evidence is claimed.

COBOL now uses a caller-supplied transport program and the existing native JSON
utilities; MCP is JSON-RPC, so a native stdio child process is not required.
COBOL's OpenAI-compatible model callback now carries per-message assistant
tool-call history through `history.cpy`; tool declarations remain supplied
through the provider options record.

## Harmovela

| Language | Status | Notes |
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
| V | native | `harmovela_sink`; verified with V 0.5.2 and `x.json2` |
| D | native | `HarmovelaSink` |
| Dart | native | `HarmovelaSink`; synchronous default transport fails closed with `HARMOVELA_HTTP`; inject a bounded transport |
| Haskell | native (transport seam) | `Praxo.Harmovela`; caller supplies transport |
| Swift | native | `HarmovelaSink` with URLSession transport |
| OCaml | native (transport seam) | `harmovela_sink`; caller supplies transport |
| Delphi / Free Pascal | native | `TPraxoHarmovelaSink`; `fphttpclient` default transport rejects redirects, bounds reads and 30-second connect/I/O timeouts, supports `TimeoutMs`, and has loopback fixtures |
| Objective-C | native | `PraxoHarmovela` |
| MATLAB | native | `praxo.harmovela_sink` |
| GNU Octave | native | Shared `praxo.harmovela_sink` |
| Zig | native | `harmovela`; bounded `std.http` default transport with 30-second whole-request timeout, redirect refusal, response budget, `timeout_ms` option, and loopback fixtures |
| C | native (transport seam) | `praxo_harmovela`; caller supplies HTTP transport |
| C++ | native (transport seam) | `HarmovelaSink`; caller supplies HTTP transport |
| Fortran | native (transport seam) | `harmovela`; caller supplies HTTP transport |
| PowerShell | inherited | Uses the C# Core |
| Visual Basic / F# | inherited | Samples over the C# Core |
| Kotlin / Scala / Groovy / Clojure | inherited | Samples over the Java Core |
| JavaScript | inherited | Sample over the TypeScript Core |
| Shell / Lisp / Tcl / Prolog | bridge | Uses the Go Core through the bridge |
| COBOL | native (transport seam) | `praxo-harmovela`; caller supplies a transport program |
| Other implementations | not implemented | Add with a named consumer or maintainer |

Harmovela support means an HTTP event sink that posts the documented envelope.
It does not imply authentication, delivery guarantees, ordering, or production
transport. Each implementation uses an injected transport or loopback fixture in
tests; no live Harmovela service is claimed.

## OpenTelemetry

| Language | Status | Notes |
| --- | --- | --- |
| Go | native | `adapters/otel` maps events to spans through a `trace.Tracer`; `Metrics` projects bounded failure labels through a `metric.MeterProvider` |
| Python | native (transport seam) | `praxo.adapters.otel.OtelSink` and `OtelMetrics`; caller supplies OTLP/HTTP transport |
| TypeScript | native (transport seam) | `src/adapters/otel.ts` `OtelSink` and `OtelMetrics`; caller supplies OTLP/HTTP transport |
| Java | native (transport seam) | `adapters.OtelSink` and `OtelMetrics`; caller supplies OTLP/HTTP transport |
| Rust | native (transport seam) | `adapters::otel::Sink` and `Metrics`; caller supplies OTLP/HTTP transport |
| R | native (transport seam) | `otel_sink` and `otel_metrics_record_failure`; caller supplies OTLP/HTTP transport |
| C# | native (transport seam) | `Praxo.Core.OtelSink` and `OtelMetrics`; caller supplies OTLP/HTTP transport |
| Ruby | native (transport seam) | `OtelSink` and `OtelMetrics`; caller supplies OTLP/HTTP transport |
| PHP | native (transport seam) | `OtelSink` and `OtelMetrics`; caller supplies OTLP/HTTP transport |
| Perl | native (transport seam) | `Praxo::Adapters::Otel` and `Praxo::Adapters::OtelMetrics`; caller supplies transport |
| Elixir | native (transport seam) | `Praxo.OtelSink` and `Praxo.OtelMetrics`; caller supplies OTLP/HTTP transport |
| Dart | native (transport seam) | `OtelSink` and `OtelMetrics`; caller supplies `OtelTransport`; synchronous default transport fails closed with `OTEL_HTTP` |
| Lua | native (transport seam) | `adapters.otel_sink`; caller supplies OTLP/HTTP transport |
| C | native (transport seam) | `PxOtelSink` and `PxOtelMetrics`; caller supplies `PxOtelTransport` |
| C++ | native (transport seam) | `OtelSink` and `OtelMetrics`; caller supplies `OtelTransport` |
| Fortran | native (transport seam) | `otel_sink` and `otel_metrics`; caller supplies transport |
| Haskell | native (transport seam) | `Praxo.Otel` (`OtelSink`, `OtelMetrics`); caller supplies `OtelTransport` |
| OCaml | native (transport seam) | `otel_sink_new`/`otel_emit` and `otel_metrics_new`/`otel_metrics_record_failure`; caller supplies OTLP/HTTP transport |
| Swift | native (transport seam) | `OtelSink` and `OtelMetrics`; caller supplies `OtelTransport` |
| D | native (transport seam) | `OtelSink` and `OtelMetrics`; caller supplies OTLP/HTTP transport |
| Delphi / Free Pascal | native | `TPraxoOtelSink` and `TPraxoOtelMetrics`; `fphttpclient` default transport rejects redirects, bounds reads and 30-second connect/I/O timeouts, supports `TimeoutMs`, and allows caller-supplied `TPraxoOtelTransport` |
| Objective-C | native (transport seam) | `PXROtelSink`, `PXROtelMetricsPayload`, `PXROtelMetricsSend`; caller supplies `PXROtelTransport` |
| Nim | native (transport seam) | `newOtelSink` and `newOtelMetrics`; caller supplies OTLP/HTTP transport |
| V | native (transport seam) | `new_otel_sink` and `new_otel_metrics`; caller supplies `OtelTransport` |
| Zig | native | `otel.Sink` and `otel.Metrics`; bounded `std.http` default OTLP/HTTP transport with 30-second whole-request timeout, redirect refusal, response budget, `timeout_ms` option, loopback fixtures, and caller-supplied transport |
| Julia | native (transport seam) | `otel_sink` and `otel_metrics`; caller supplies OTLP/HTTP transport |
| MATLAB | native (transport seam) | `praxo.otel_sink` and `praxo.otel_metrics_record_failure`; caller supplies OTLP/HTTP transport |
| GNU Octave | native (transport seam) | Shared `praxo.otel_sink` and `praxo.otel_metrics_record_failure`; caller supplies OTLP/HTTP transport |
| Erlang | native (transport seam) | `praxo_otel` and `praxo_otel_metrics`; caller supplies transport |
| COBOL | native (transport seam) | `praxo-otel` and `praxo-otel-metrics`; caller supplies an OTLP/HTTP transport program |
| PowerShell | inherited | Uses the C# Core plus `New-PraxoOtelMetricsOptions`, `New-PraxoOtelMetrics`, and `Send-PraxoOtelFailureMetric` |
| Visual Basic / F# | inherited | Samples over the C# Core |
| Kotlin / Scala / Groovy / Clojure | inherited | Samples over the Java Core |
| JavaScript | inherited | Sample over the TypeScript Core |
| Shell / Lisp / Tcl / Prolog | bridge | Uses the Go Core through the bridge |
| All other implementations | not implemented | Candidate transport-seam sinks; no OpenTelemetry SDK dependency is required |

OpenTelemetry support means mapping Core events to OTLP spans over a
caller-supplied transport. It does not imply a collector, sampler, SDK,
production exporter, or vendor backend. Event data is excluded by default;
selected keys must be allowlisted explicitly. Session/run correlation
identifiers are omitted unless explicitly enabled.

The separate 0.5.0 `lifecycle-v1` observation mode uses explicit Core lifecycle
hooks and real run/policy/model/tool/attempt spans. Source lifecycle adapters
exist in all 30 active Core implementations (Go, Python, TypeScript, Java, Rust,
C, C++, C#, D, Elixir, Julia, MATLAB/Octave, PHP, R, Ruby, Swift, V, Dart,
Delphi, Erlang, Fortran, Haskell, Lua, Nim, Objective-C, OCaml, Perl,
PowerShell and Zig); local lifecycle tests run for them with injected
transports. Swift uses the targeted Windows XCTest runner; Ruby includes an
isolated built-gem consumer and a local OTLP HTTP receiver; Lua includes an
isolated LuaRocks consumer. OCaml's full gate including its lifecycle test
passes with the existing VS 2022 BuildTools environment; PowerShell inherits
the shared C# Core hidden-retry attempt boundary. COBOL remains bound to 0.4.0
and is not in the active claim. No live external collector is claimed.

## Delegation

| Language | Status | Notes |
| --- | --- | --- |
| Go | native (governed) | `pkg/agent/governeddelegation` and `contract04` governed manager; shared `pkg/agent/delegation` DTOs; legacy `SubagentManager` removed |
| Python | native (governed) | `praxo.contract04.DelegationManager`; shared DTOs in `praxo.delegation`; legacy `SubagentManager` removed |
| TypeScript | native (governed) | `src/contract04.ts` `DelegationManager`; shared DTOs in `src/delegation.ts`; legacy `SubagentManager` removed |
| Java | native (governed) | `portableconfig.Contract04Node`, `portableconfig.Contract04Manager`; shared `agent.delegation` DTOs; legacy `SubagentManager` removed |
| Rust | native (governed) | `contract04::delegation::DelegationManager`, `contract04::delegation::Node`; shared `delegation` DTOs; legacy `SubagentManager` removed |
| C# | native (governed) | `Praxo.Core.Delegation.GovernedDelegation04`; shared request/result/task DTOs; legacy `SubagentManager` removed |
| R | native (governed) | `governed_delegation` and `delegation04_submit` (DELEG4-01..06; synchronous queue admission) |
| Ruby | native (governed) | `Praxo::Contract04::DelegationManager`; shared delegation DTOs; legacy `Delegation::SubagentManager` removed |
| PHP | native (governed) | `Praxo\Core\Contract04\DelegationManager`; shared request/result/task DTOs; legacy `SubagentManager` removed |
| Perl | native (governed) | `Praxo::Contract04::Delegation` (`new`, `launch`, `run_agent`, `cancel`, `task`) |
| Elixir | native (governed) | `Praxo.Contract04.Delegation`; shared `SubagentRequest`/`SubagentResult`/`SubagentTask`; legacy `Praxo.SubagentManager` removed |
| Dart | native (governed) | `Contract04Delegation` inherited policy, frozen scope, depth and shared budgets; legacy `SubagentManager` removed |
| Lua | native (governed) | `praxo.contract04` delegation manager (`praxo/contract04/delegation_manager.lua`) |
| C | native (governed) | `praxo_delegation04.h` (`px_deleg04_manager_create`/`launch`/`cancel`/`wait`) |
| C++ | native (governed) | `praxo::contract04::DelegationManager`, `DelegationHandle` in `praxo/contract04_delegation.hpp` |
| Fortran | native (governed) | `praxo_contract04_delegation` and `praxo_contract04_delegation_agent` (serial admission/task execution) |
| Haskell | native (governed) | `Praxo.Contract04.Delegation.newDelegationManager` |
| OCaml | native (governed) | `Praxo_contract04_delegation` / `Praxo_contract04_delegation_agent` (native thread admission) |
| Swift | native (governed) | `Contract04Delegation` inherited policy, frozen scope, depth and shared budgets; legacy `SubagentManager` removed |
| D | native (governed) | `praxo.contract04.delegation.Contract04Delegation` inherited policy, frozen scope, depth and shared budgets; legacy `SubagentManager` removed |
| Delphi / Free Pascal | native (governed) | `TPraxoContract04Delegation` inherited policy, frozen scope, depth and shared budgets; legacy `TPraxoSubagentManager` removed |
| Objective-C | native (governed) | `PXRContract04DelegationManager` (`spec04.m` evidence) |
| Nim | native (governed) | `newDelegation04` / worker manager in `adapters/delegation`; external builds need `--mm:atomicArc` |
| V | native (governed) | `contract04_new_delegation_config`, `Contract04Delegation` launch/wait/cancel; legacy `SubagentManager` removed |
| Zig | native (governed) | `src/contract04/delegation.zig` (`init`, `initFromRoot`, `admit`, `reserve`, `dispatch`, `release`) |
| Julia | native (governed) | `contract04.DelegationManager` (`src/contract04/DelegationState.jl`, `DelegationAgent.jl`) |
| MATLAB | native (governed) | Shared `praxo.delegation04_manager` / `praxo.delegation04_root` (serial admission); Octave-verified, MATLAB unverified |
| GNU Octave | native (governed) | Shared `praxo.delegation04_manager` / `praxo.delegation04_root` over Octave (serial admission) |
| Erlang | native (governed) | `praxo_contract04_delegation` process-owned ledger and governed delegation traces |
| PowerShell | native (C# shared runtime) | Governed 0.4.0 `New-PraxoGovernedDelegation` and helpers; shared C# request/result/task seam; legacy `SubagentManager` removed |
| COBOL | native (governed) | `praxo-contract04-delegation`, `praxo-contract04-dlg-agent` (serial `0.4.0` binding, not in active `0.5.0` claim) |
| All other implementations | not implemented | Add with a named consumer or maintainer |

Governed delegation claims follow the DELEG4 ledger/policy/scope rules; not every
implementation exposes an asynchronous named `Manager` object, and serial admission
or native-thread execution is documented per row. None of them implies durable remote
workers, cross-process scheduling, or exactly-once execution. 
## Retriever

| Language | Status | Notes |
| --- | --- | --- |
| Go | native | `pkg/retriever.Document` and `Retriever` |
| Python | native | `praxo.retriever.Document` and `Retriever` |
| TypeScript | native | `src/retriever.ts` `Document` and `Retriever` |
| Java | native | `retriever.Document` and `Retriever` |
| Rust | native | `retriever::Document` and `Retriever` |
| C# | native | `Praxo.Core.Retriever.Document` and `Retriever` |
| R | native | `document`, `func_retriever`, `retriever_retrieve` |
| Ruby | native | `Document`, `FuncRetriever` |
| PHP | native | `Document`, `Retriever`, `FuncRetriever` |
| Perl | native | `document`, `func_retriever`, `retrieve_documents` |
| Elixir | native | `Praxo.Document`, `Praxo.FuncRetriever` |
| Dart | native | `Document`, `FuncRetriever`, `retrieveDocuments` |
| Lua | native | `document`, `func_retriever`, `retriever_retrieve` |
| C | native | `PxDocument`, `PxRetriever`, `px_retrieve` |
| C++ | native | `Document`, `Retriever`, `retrieve` |
| Fortran | native | `document`, `retriever`, `retrieve_documents` |
| Haskell | native | `Praxo.Retriever.Document` and `Retriever` |
| OCaml | native | `document` and `retrieve_documents` |
| Swift | native | `Document`, `FuncRetriever`, `retrieveDocuments` |
| D | native | `Document`, `Retriever`, `FuncRetriever`, `retrieveDocuments` |
| Delphi / Free Pascal | native | `TPraxoDocument`, `TPraxoRetriever`, `PraxoRetrieveDocuments` |
| Objective-C | native | `PXDocument`, `PXRetriever`, `PXRetrieveDocuments` |
| Nim | native | `Document`, `Retriever`, `FuncRetriever`, `retrieveDocuments` |
| V | native | `Document`, `Retriever`, `FuncRetriever`, `retrieve_documents` |
| Zig | native | `retriever.Document`, `retriever.Retriever`, `retriever.retrieveDocuments` |
| Julia | native | `Document`, `FuncRetriever`, `retrieve_documents` |
| MATLAB | native | `praxo.document` and `praxo.retrieve_documents` |
| GNU Octave | native | Shared `praxo.document` and `praxo.retrieve_documents` |
| Erlang | native | `praxo_retriever:document`, `func_retriever`, `retrieve/3` |
| PowerShell | inherited (wrapper) | Wraps C# `Retriever` |
| COBOL | native | `praxo-retriever`; callback seam over query and limit |
| All other implementations | not implemented | Add with a named consumer or maintainer |

Retriever support means a document/query/limit seam. It does not define an
embedding model, vector database, ranking service, or production search quality.

## Sandbox (KELIVELA)

Optional adapters map a KELIVELA sandbox session to file and command tools.
Languages with a KELIVELA Open client consume it; transport-seam languages keep
the HTTP client caller-owned. No row claims live-provider, isolation, or
cleanup evidence.

| Language | Status | Notes |
| --- | --- | --- |
| Go | native | `adapters/kelivela`; maps VFS, executor, sandbox, and workspace session over the KELIVELA Open Go SDK |
| Python | native | `praxo.adapters.kelivela`; session, file, and execute tools over the KELIVELA Open Python SDK |
| TypeScript | native | `src/adapters/kelivela.ts`; session, file, and execute tools over the KELIVELA Open TypeScript SDK |
| Rust | native | `adapters/kelivela`; session, file, and execute tools over the KELIVELA Open Rust SDK |
| C# | native | `Praxo.Core.Kelivela`; session, file, and execute tools over `Kelivela.Open` |
| Java | native (transport seam) | `adapters.Kelivela`; `open`/`attach` sessions and the five `fs.*` tools over a caller-supplied transport |
| Kotlin / Scala / Groovy / Clojure | inherited | JVM samples under `language/*/examples/kelivela` over the KELIVELA Open Java client |
| PHP | native | `Praxo\Core\Adapters\Kelivela`; session, file, and execute tools over the KELIVELA Open PHP SDK |
| Ruby | native | `Praxo::Adapters::Kelivela`; session, file, and execute tools over the KELIVELA Open Ruby SDK |
| Elixir | native | `Praxo.Adapters.Kelivela`; session, file, and execute tools over the KELIVELA Open Elixir SDK |
| Erlang | native | `kelivela`; session, file, and execute tools over the KELIVELA Open Erlang SDK |
| Julia | native | `src/adapters/Kelivela.jl`; session, file, and execute tools over the KELIVELA Open Julia SDK |
| MATLAB / GNU Octave | native | Shared `praxo.kelivela_*` implementation over the KELIVELA Open Octave client |
| Perl | native | `Praxo::Adapters::Kelivela`; session, file, and execute tools over the KELIVELA Open Perl SDK |
| Lua | native | `praxo.adapters.kelivela`; session, file, and execute tools over the KELIVELA Open Lua SDK |
| Nim | native | `praxo/adapters/kelivela_adapter`; session, file, and execute tools over the KELIVELA Open Nim SDK |
| V | native | `praxo.kelivela_adapter`; session, file, and execute tools over the KELIVELA Open V SDK |
| Zig | native | `kelivela_adapter`; session, file, and execute tools over the KELIVELA Open Zig SDK |
| Haskell | native (transport seam) | `Praxo.Kelivela`; caller supplies transport |
| OCaml | native (transport seam) | `Praxo_kelivela`; `kelivela_open`, `kelivela_attach`, `kelivela_tools`, and `kelivela_close`; caller supplies `transport` |
| Dart | native (transport seam) | `KelivelaConfig`, `KelivelaSession`, and `KelivelaTransport`; caller supplies the synchronous transport |
| Swift | native (transport seam) | `KelivelaConfig` and `KelivelaSession` over the Core `ProviderTransport` seam |
| R | native (transport seam) | `kelivela_config`/`kelivela_open`/`kelivela_tools` over a caller-supplied transport |
| PowerShell | native (shared runtime) | `New-PraxoKelivelaConfig` and session/tool/call helpers over the C# Core and a caller-supplied transport |
| D | native (transport seam) | `KelivelaConfig` and `KelivelaSession` over a caller-supplied `KelivelaTransport` |
| C | native (transport seam) | `px_kelivela_config`, `px_kelivela_open`, and `px_kelivela_invoke` over a caller-supplied transport |
| C++ | native (transport seam) | `praxo::KelivelaConfig` and `praxo::KelivelaSession` over a caller-supplied `KelivelaTransport` |
| Fortran | native (transport seam) | `praxo_kelivela` config/session/invoke over a caller-supplied `kelivela_transport` |
| COBOL | native (transport seam) | `praxo-kelivela` operations over a caller-supplied transport program |
| Delphi / Free Pascal | native (transport seam) | `TPraxoKelivela` over a caller-supplied `TPraxoKelivelaTransport` or `fphttpclient` |
| Objective-C | native (transport seam) | `PXRKelivelaConfigCreate`/`PXRKelivelaOpen`/`PXRKelivelaTools` over a caller-supplied `PXRKelivelaTransport` |
| All other implementations | not implemented | No in-tree KELIVELA sandbox adapter yet |

The adapter validates endpoint scheme, token, template, TTL, and cleanup mode;
`destroy` waits for confirmed destruction while `detach` leaves the sandbox
running. File and command tools still go through the language's own policy and
final-argument authorization.

## Adding a Native Adapter

1. Follow the language's existing model, tool, or event seam; do not widen the Go
   API for a port.
2. Add a deterministic test with an injected transport or a loopback fixture.
3. Update this page and the language README or REGISTRY entry.
4. Run the language's conformance, API snapshot, and native tests.
5. State streaming, dependency, and provider-verification limits explicitly.
