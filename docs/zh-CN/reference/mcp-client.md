# MCP Client 边界

这是 Core 实现的最小 MCP client 边界。Go 参考实现使用 `adapters/mcp` 与官方 Go SDK；
其他实现可使用原生 JSON-RPC client 或许可证兼容的 MCP client 库。

## 传输

### stdio (2024-11-05)

- stdio JSON-RPC 2.0，每行一个 JSON 对象。
- 请求带唯一 `id`；响应回显该 id。
- 通知不带 `id`。
- Client 负责子进程生命周期，成功、错误、取消时都必须关闭。

### Streamable HTTP (2025-03-26 或更新版本)

- 向端点发送 `POST {endpoint}`，携带 `content-type: application/json` 和
  `accept: application/json, text/event-stream`。
- POST 响应可以是 JSON 或 SSE 流，必须解析两种形式。
- `initialize` 返回 `Mcp-Session-Id` Header；保存它并在后续每次请求中发送。
  如果服务端支持终止会话，发送 `DELETE {endpoint}`。
- 初始化之后的请求携带 `MCP-Protocol-Version: 2025-03-26`。
- `GET {endpoint}` 可选地打开独立 SSE 流，接收服务端主动发送的消息。
  重连时不得重放之前的请求。
- 远程端点必须使用 HTTPS；本地测试允许 loopback HTTP。
- 认证由调用方提供，例如 Bearer Token 或 OAuth。
- 取消时中止 HTTP 请求。本地中止不能证明远端工作已经停止。

## 握手

1. 发送 `initialize`，包含 `protocolVersion`、`capabilities: {}`、`clientInfo: {name, version}`。
2. 要求成功结果和非空协商协议版本。
3. 发送 `notifications/initialized`。
4. 失败时执行已协商的 shutdown/exit。stdio 终止子进程；HTTP 关闭会话，并在支持时
   发送 `DELETE`。

## 工具

- `tools/list` 接受可选 `cursor`。
- 按 `nextCursor` 分页直到缺失。
- 拒绝重复 cursor 与重复工具名。
- 保留 `inputSchema` 作为 model-facing 参数 schema。
- `tools/call` 发送 `{name, arguments}`。
- 有 structured content 时返回结构化内容；否则返回文本字符串或有序文本块列表。
- 工具失败是错误结果，不是空成功。

## 超时与取消

- 为 initialize、list、call 设置调用方可配置超时。
- 调用方取消在途请求时发送 `notifications/cancelled`。
- 不得把本地取消写成远端工作已停止的证明。

## 基线状态

各语言的规范列表见[适配器状态](../languages/adapter-status.md#mcp)表。
Go 参考实现（`adapters/mcp`）提供 stdio 和 Streamable HTTP 2025-03-26。
Python、TypeScript、C#、Java、Rust（调用方提供的接口）、Ruby、PHP、Elixir、Erlang、
Dart、Perl、D、Delphi/Free Pascal、Objective-C 和 Zig 也有 Streamable HTTP Client；
Swift 定义了 HTTP Transport，但完整本地构建验证受工具链阻塞。
R、Lua、C、C++、Fortran、COBOL、Haskell、Julia、MATLAB、GNU Octave、Nim、OCaml
和 V 暴露调用方提供的 Transport 接口；PowerShell 包装 C# Client 及其 Transport。
Java 实现可以编译，但本地运行时验证仍待完成。

C、C++、Fortran 和 COBOL 已提供可承载 JSON-RPC 的调用方 Transport 接口，
不内置 HTTP Client 或子进程 Transport。

上述 Client 均使用确定性 fake server 或 Transport fixture，不声明真实 MCP 服务、
远程 Transport 或生产认证证据。其他实现缺少 Client 表示尚未实现，而非已记录的语言限制：
只要运行时提供相应能力，同一 JSON-RPC 状态机就可运行在原生 stdio 子进程、
Streamable HTTP Client 或调用方提供的请求/响应 Transport 上。

## 安全与范围

- MCP 认证属于 client session 或 transport。
- 该边界不代表托管 MCP 服务、schema 晋级、沙箱隔离或生产认证。
- 工具输出是不可信内容；policy 与 tool authorization 仍然生效。
- 不得重写 tool-call markup 或绕过 Core policy 接缝。

## 测试

使用 stdio fake MCP server 和 loopback TLS Streamable HTTP fixture。必须断言：
initialize 握手、分页、重复 cursor 拒绝、重复名称拒绝、成功调用、错误调用、
会话清理和 HTTPS 强制要求。真实 MCP 服务是集成证据，不能作为唯一测试。
