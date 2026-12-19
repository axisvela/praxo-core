# 2026 年 12 月插件边界复核

本次工程复核覆盖 PRAXO-CORE (praxo-core, praxocore) 的进程插件边界，
不是渗透测试或独立安全签核。独立 containment review 仍由 issue #8 跟踪。

复核基线为源码提交 `98933c5b` 和 PR #275。此前“全部修复完成”的表述撤回：
本地测试通过不能证明跨平台包验收通过，也不能证明完整 I/O deadline。

## 发现

- 多个框架实现的默认子进程环境曾暴露父进程变量。插件需要的变量必须由调用方
  显式提供；注入令牌不代表允许继承其他环境变量。
- V 和 OCaml 的同步写入仍缺少可中断 deadline。
- Delphi 的线程交换要求 Unix 线程驱动；超时清理还存在无界 worker join。
- Julia 导入 `Random` 却没有声明标准库依赖，导致 hosted CI 中正常包加载失败。
- Dart 已串行化交换，但没有限制排队容量或排队时间。
- Haskell 在传输或畸形响应错误后仍保留 active 状态。
- Rust 的 Linux 背压 fixture 在创建后代进程时失败；Windows 本地通过不能关闭该失败。
- V API 快照和双语文档检查失败。

这些发现涉及可用性、生命周期、打包和验证。本次没有确认新的远程代码执行、
提权或授权绕过漏洞；这不构成不存在此类漏洞的保证。

## 边界要求

每次交换的 deadline 应覆盖准入、写入和读取响应。保留的队列和帧必须有界。
响应必须校验关联 ID 和协议版本。终止性传输错误应关闭调用准入并启动有界清理，
不能释放仍被 worker 使用的资源。正常的插件业务拒绝本身不是传输失败。

默认令牌必须使用操作系统密码学随机源。进程树清理不等于操作系统沙箱，
也不构成硬隔离保证。

## 验证状态

后续修改覆盖 Julia 依赖声明、Haskell 错误状态清理、Dart 有界准入和
包含排队时间的 deadline，以及 Rust 测试解释器路径解析。
Delphi 改用非阻塞写入和按 deadline 轮询读取，不再依赖后台 worker 或无界 join。
V 和 OCaml 在 POSIX 使用非阻塞写入。后续 Windows 修改使用 `PIPE_NOWAIT`
及有界进展循环，不创建后台 writer；OCaml 通过 Dune 打包原生管道辅助代码。
V 的内部帧上限不扩展公共 API。

本地 Windows 已通过 Julia 包加载及插件测试、Dart 核心及队列回归、
Haskell 回归及 conformance vectors、Rust 七项插件测试、
Delphi 插件/MCP 测试及 V 运行/API 检查。
V Linux 语义检查通过，但不等于原生 Linux 运行验证。

后续 hosted Linux 检查已通过：V/OCaml 对应 `f003f0dc`，
Delphi 对应 `001e65ba`。新的 V/OCaml 管道 I/O 路径已通过本地 Windows 检查。
`53b2d98e` 的 V 和 OCaml hosted Windows 定向检查均已通过
（[run 50428533448](https://github.com/axisvela/praxo-core/actions/runs/50428533448)）。
OCaml Linux 4.14.2 和 5.5.0 包检查也已通过，包含 Dune、源码包安装及外部消费者
（[run 50428533680](https://github.com/axisvela/praxo-core/actions/runs/50428533680)）。
这些结果关闭了受测源码的 Windows 阻塞写入后续项，
不构成独立安全签核或注册包发布验收。汇总 PR gate 不能替代失败的语言或打包检查。

## 兼容性与限制

- 依赖环境变量的插件必须显式提供所需变量或使用绝对可执行路径。
  本轮不计划修改共享 wire 字段、错误码或 `SPEC_VERSION`。
- Julia 的 Windows/libuv 即使接收显式环境，仍可能保留系统及用户环境变量。
  marker 隔离测试不能证明该平台是严格 token-only 环境。
- 未原生运行 MATLAB；Octave 结果不能作为 MATLAB 验证。
- OCaml 源码构建现在需要匹配的 C 编译器以构建原生管道辅助代码；
  Dune 自动处理，手工链接字节码时须将该代码加入 custom runtime。
- Swift 的取消既不是通过，也不是已确认的代码失败。Hosted OCaml、C++、
  Nim 和 Zig 通过仅能补充其实际受测版本的本地工具链证据缺口。
- 未重新发布含本轮修复的注册包。源码检查、版本一致或上传成功均不代表包验收。

参见[边界加固](../../security/boundary-hardening.md)及
[上一轮审查](sdk-boundary-audit-2026-11.md)。
内部执行顺序及操作记录保存在此公共仓库之外。
