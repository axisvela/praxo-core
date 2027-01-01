# 执行契约 0.5.0

**状态：** active，2026-12-30。`spec/SPEC_VERSION` 为 `0.5.0`；`0.4.0`、`0.3.0`
和 `0.2.0` 在各自冻结的版本目录中保持 `supported`。规范激活本身不发布软件包，
也不升级已安装版本的声明。

[0.5.0 规范记录](https://github.com/axisvela/praxo-core/blob/main/spec/release-records/0.5.0/README.md)
和[范围清单](https://github.com/axisvela/praxo-core/blob/main/spec/release-records/0.5.0/contract.json)
在声明范围内激活执行关联 profile。Go 参考源码候选 `go/v2.27.0` 与 29 个非 Go
Core 框架实现均携带活动 `0.5.0` 源码绑定及已推送源码标签；COBOL 仍绑定 supported
`0.4.0` 契约。

## 激活范围

| 领域 | 激活范围 | 验证证据边界 |
| --- | --- | --- |
| 执行关联 profile | 可信 snapshot/run/action/attempt 身份、因果与域引用、跨进程 HTTP/worker/MCP 传播编解码、严格 W3C traceparent/tracestate 校验与产品映射 fixture | 针对 Go 参考源码候选 `go/v2.27.0` 与 29 个非 Go Core 源码实现激活；30 个实现在原生套件中均通过 56 条 correlation/propagation/mapping 向量与 24 条 COR 模型场景；lifecycle-v1 OTel 源码适配器存在于全部 30 个活动 Core 实现（Go、Python、TypeScript、Java、Rust、C、C++、C#、D、Elixir、Julia、MATLAB/Octave、PHP、R、Ruby、Swift、V、Dart、Delphi、Erlang、Fortran、Haskell、Lua、Nim、Objective-C、OCaml、Perl、PowerShell 与 Zig）。本地 lifecycle 测试使用注入 transport；OCaml 全套与 lifecycle 套件在现有 VS 2022 BuildTools 环境下通过。COBOL 仍绑定 `0.4.0`。真实跨产品服务、sandbox、身份/策略/世界状态系统、原生 MATLAB 及真实 OTLP collector 仍是独立 unrun-live 验收门 |
| 支持的 0.4.0 组件 | 审批完整性与最终再授权（GOV4）、可移植配置/MCP（CONFIG4/MCP4）和受治理委派（DELEG4） | 由 supported `0.4.0` 契约在冻结的 `vectors-0.4.0`、`wire-0.4.0`、`execution-0.4.0` 与 `contract-0.4.0` 上保留；绑定 `0.5.0` 的 30 个 Core 实现保留这些已声明组件，而 COBOL 与 12 个 Bridge/Sample 快照仍绑定 `0.4.0` |

## 当前源码绑定

| 语言 | 源码版本 | 源码标签 | `SPEC_VERSION` |
| --- | --- | --- | --- |
| Go | `v2.27.0` | `go/v2.27.0` | `0.5.0` |
| Python | `0.29.0` | `python/v0.29.0` | `0.5.0` |
| TypeScript | `0.29.0` | `typescript/v0.29.0` | `0.5.0` |
| Java | `0.29.0` | `java/v0.29.0` | `0.5.0` |
| Rust | `0.28.0` | `rust/v0.28.0` | `0.5.0` |
| C | `0.31.0` | `c/v0.31.0` | `0.5.0` |
| C# | `0.26.1` | `csharp/v0.26.1` | `0.5.0` |
| PowerShell | `0.22.0` | `powershell/v0.22.0` | `0.5.0` |
| PHP | `0.28.0` | `php/v0.28.0` | `0.5.0` |
| Swift | `0.25.0` | `swift/v0.25.0` | `0.5.0` |
| Julia | `0.25.0` | `julia/v0.25.0` | `0.5.0` |
| R | `0.28.1` | `r/v0.28.1` | `0.5.0` |
| Haskell | `0.24.0` | `haskell/v0.24.0` | `0.5.0` |
| Fortran | `0.25.0` | `fortran/v0.25.0` | `0.5.0` |
| C++ | `0.26.0` | `cpp/v0.26.0` | `0.5.0` |
| Dart | `0.23.1` | `dart/v0.23.1` | `0.5.0` |
| Ruby | `0.27.0` | `ruby/v0.27.0` | `0.5.0` |
| MATLAB | `0.24.0` | `matlab/v0.24.0` | `0.5.0` |
| Octave | `0.24.0` | `octave/v0.24.0` | `0.5.0` |
| Perl | `0.23.1` | `perl/v0.23.1` | `0.5.0` |
| Delphi | `0.24.0` | `delphi/v0.24.0` | `0.5.0` |
| OCaml / Caml | `0.25.0` | `ocaml/v0.25.0` | `0.5.0` |
| Objective-C | `0.23.0` | `objc/v0.23.0` | `0.5.0` |
| Elixir | `0.27.1` | `elixir/v0.27.1` | `0.5.0` |
| Nim | `0.23.0` | `nim/v0.23.0` | `0.5.0` |
| V | `0.23.0` | `v/v0.23.0` | `0.5.0` |
| D | `0.23.0` | `d/v0.23.0` | `0.5.0` |
| Erlang | `0.26.0` | `erlang/v0.26.0` | `0.5.0` |
| Zig | `0.24.0` | `zig/v0.24.0` | `0.5.0` |
| Lua | `0.24.1-1` | `lua/v0.24.1` | `0.5.0` |
| COBOL | `0.21.0` | `cobol/v0.21.0` | `0.4.0` |
