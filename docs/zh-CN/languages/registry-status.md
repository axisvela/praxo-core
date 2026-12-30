# 注册表发布状态

公开审计：2026-11-29。以下版本化 URL 记录发布可用性，不代表包介绍验收或消费者安装验证。
当前状态核对：2026-12-28；origin 上已核验 12 个当前 Bridge/Sample 标签与既有 Core 标签；31 个新的 Core minor 源码标签已在源码元数据中暂存，尚未创建。Go `v2.25.0`、PyPI `0.27.0` 与 npm `0.27.0` 已发布，Java 源码标签 `java/v0.27.0` 已构建而 Maven Central 仍为 `0.20.0`。注册表各行保留各自已记录发布证据，包括 2026-12-25 API/页面核对及[支持页](support.md)中的 2026-12-26/27 更新；不是全面在线页面或消费者安装复审。
Go `v2.25.0` 是最新已发布源码/模块版本（于 2026-12-27 核对）；当前源码为 `2.26.0`。
未更新的待处理行保留较早证据。

本页汇总各语言实现当前发布到哪里。源码标签、包注册表版本、一致性测试和生产验证是
不同层面的声明。注册表版本不代表完整 Go 功能对齐或生产就绪。

注册表页面是发布快照，其介绍、关键词与 README 可能落后于源码仓库和文档站。页面检查
清单与当前试点页面审计见[Registry 页面与包介绍](registry-pages.md)。

每个语言源码目录还提供 `REGISTRY.md`、`llms.txt` 与 `llms.md`；总索引见
[语言 Registry 与编程 Agent 入口](https://github.com/axisvela/praxo-core/blob/main/language/REGISTRY-INDEX.md)。这些是源码入口，
不是 Registry 页面已刷新的证据。

Go `2.26.0`、Python `0.28.0`、TypeScript `0.28.0`、Java `0.28.0` 为当前源码版本，
对应源码标签（`go/v2.26.0`、`python/v0.28.0`、`typescript/v0.28.0`、`java/v0.28.0`）
已在源码元数据中暂存，尚未创建。已发布包仍包括 Go 模块代理 `v2.25.0`、PyPI `0.27.0`
与 npm `0.27.0`；Java Maven Central 仍为 `0.20.0`（Maven Central 0.27.0 发布延后），
Java 源码标签 `java/v0.27.0` 已由发布工作流构建。
Rust `0.27.0`、C# `0.25.0`、C `0.30.1`、PHP `0.27.0`、Ruby `0.26.0` 与 Lua `0.23.0-1`
是绑定契约 `0.4.0` 的第二批源码版本；这些源码标签已在源码元数据中暂存，尚未创建。
已记录注册表元数据保留 crates.io `0.26.0`、NuGet `0.24.0`、RubyGems `0.25.0`、
LuaRocks `0.22.0-1` 与 Packagist `0.26.0`（C 的 xmake 仍为已记录的 `0.16.0`）。
Haskell 路径策略的 `IO` 迁移属于本次发布，迁移说明见各实现 changelog。

全部 31 个已发布 Core 框架实现均绑定 `0.4.0`（当前源码元数据）：31 个新的 Core minor
源码标签已在源码元数据中暂存，尚未创建；此前的 31 个 Core 标签保留为历史绑定。
12 个 Bridge/Sample 快照携带 `0.4.0` 标签，旧 `0.2.0` 标签保留为历史。
已记录发布版包括 Dart `0.21.0`、Elixir `0.25.0`、Perl `0.21.0`、R `0.27.0`、
Erlang `0.24.0`、PowerShell `0.20.0`、Swift `0.23.0` 与 Haskell `0.22.1`。
Julia 仍未注册到 General；MATLAB File Exchange 保持 `0.10.0`、Octave Packages 保持
`0.15.0`。下表区分源码标签与分发版。MATLAB/Octave 共享核心仅在 GNU Octave 11.3.0
下验证，不代表原生 MATLAB 验证；绑定也不代表全部可选能力，参见
[发布绑定覆盖](../project/status/contract-status.md#release-binding-coverage)。

## 教程、候选场景与参考应用

- [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/)：交付标准与参考应用组合。
- [100 个候选 Agent 场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/)：候选业务目标及已有相关切片。
- [统一教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/)：跨语言教程、示例与应用路径。
- [参考应用组合](https://axisvela.github.io/praxo-core/zh-CN/project/planning/roadmap/)：计划中与已有的完整宿主集成。
- 各语言的 `REGISTRY.md` 会链接对应 `Tutorial/` 和 `application/` 源码目录。

## 已发布版本

本页也是注册表版本的**语言发布索引**。独立源码 tag 与声明能力见[语言实现目录](index.md)。
GitHub Latest 仅代表根 praxo-core 公共部分发布，不代表最近发布的语言包或 Go 模块发布。

| 语言 | 注册表 | 版本 | 地址 | 状态 |
| --- | --- | --- | --- | --- |
| Go | Go module proxy / pkg.go.dev | `v2.25.0` | https://pkg.go.dev/github.com/axisvela/praxo-core-go/v2@v2.25.0 | 已发布 v2.25.0；源码标签 `go/v2.26.0`；可移植配置 |
| Python | PyPI | `0.27.0` | https://pypi.org/project/praxo-core/0.27.0/ | 已发布 2026-12-27；源码标签 `python/v0.28.0`；可移植配置 |
| TypeScript | npm | `0.27.0` | https://www.npmjs.com/package/@axisvela/praxo-core/v/0.27.0 | 已发布 0.27.0；源码标签 `typescript/v0.28.0`；可移植配置 |
| Java | Maven Central | `0.20.0` | https://repo1.maven.org/maven2/com/axisvela/praxo-core/0.20.0/ | 已发布 0.20.0；源码标签 `java/v0.28.0`；Maven Central 0.27.0 延后 |
| Rust | crates.io | `0.26.0` | https://crates.io/crates/praxo-core/0.26.0 | 已发布 0.26.0；源码标签 `rust/v0.27.0`；可移植配置 |
| C# | NuGet | `0.24.0` | https://www.nuget.org/packages/Praxo.Core/0.24.0 | 已发布 0.24.0；源码标签 `csharp/v0.25.0`；可移植配置；适配器 `Praxo.Core.Kelivela` 0.1.0 |
| C | xmake | `0.16.0` | https://packages.xmake.io/packages/praxo-core | xmake 已发布；源码标签 `c/v0.30.1` 暂存以修正 macOS 源码测试可移植性；`c/v0.30.0` 保持不变；vcpkg 与 Conan 待完成 |
| C++ | xmake | `0.12.0` | https://packages.xmake.io/packages/praxo-core-cpp | xmake 0.12.0 已发布；源码标签 `cpp/v0.25.0`；vcpkg 与 Conan 待完成；源码标签已暂存，尚未创建 |
| Elixir | Hex / HexDocs | `0.25.0` | https://hex.pm/packages/praxo_core/0.25.0; https://praxo-core.hexdocs.pm/0.25.0/ | 已发布 0.25.0；源码标签 `elixir/v0.26.0`；源码标签已暂存，尚未创建 |
| Erlang | Hex | `0.24.0` | https://hex.pm/packages/praxo_core_erlang/0.24.0 | 已发布 0.24.0；源码标签 `erlang/v0.25.0`；源码标签已暂存，尚未创建 |
| Ruby | RubyGems | `0.25.0` | https://rubygems.org/gems/praxo-core/versions/0.25.0 | 已发布 0.25.0；源码标签 `ruby/v0.26.0` |
| Lua | LuaRocks | `0.22.0-1` | https://luarocks.org/modules/hanhhuiwen/praxo-core/0.22.0-1 | 已发布 0.22.0-1；源码标签 `lua/v0.23.0` |
| PHP | Packagist | `0.26.0` | https://packagist.org/packages/axisvela/praxo-core#v0.26.0 | 已发布 0.26.0；源码标签 `php/v0.27.0`；可移植配置 |
| Dart | pub.dev | `0.21.0` | https://pub.dev/packages/praxo_core/versions/0.21.0 | 已发布 0.21.0；源码标签 `dart/v0.22.0`；公共 API 已有 dartdoc 覆盖；源码标签已暂存，尚未创建 |
| D | DUB | `0.21.0` | https://code.dlang.org/packages/praxo-core | 已发布 0.21.0；源码标签 `d/v0.22.0`；DMD 插件进程测试通过；源码标签已暂存，尚未创建 |
| Swift | SPM / Swift Package Index | `0.23.0` | https://swiftpackageindex.com/axisvela/praxo-core-swift | 已发布 0.23.0；源码标签 `swift/v0.24.0`；未记录消费者 smoke；源码标签已暂存，尚未创建 |
| MATLAB | MATLAB File Exchange | `0.10.0` | https://www.mathworks.com/matlabcentral/fileexchange/185166-praxo-core | 2026-12-01 已发布；源码标签 `matlab/v0.23.0`；引用 `0.10.0`；MATLAB 兼容性未验证；源码标签已暂存，尚未创建 |
| Octave | Octave Packages | `0.15.0` | https://gnu-octave.github.io/packages/praxo-core/ | 2026-12-25 已索引（包 0.15.0）；源码标签 `octave/v0.23.0`；0.21.0 包 PR #913 待合并；未记录消费者安装 smoke；源码标签已暂存，尚未创建 |
| PowerShell Core | PowerShell Gallery | `0.20.0` | https://www.powershellgallery.com/packages/praxo-core-ps/0.20.0 | 已发布 0.20.0；源码标签 `powershell/v0.21.0`；已核对发布内容与验证产物一致；源码标签已暂存，尚未创建 |
| PowerShell Bridge | PowerShell Gallery | `0.1.0` | https://www.powershellgallery.com/packages/praxo-core-ps-br/0.1.0 | 已发布 |
| Perl | CPAN | `0.21.0` | https://metacpan.org/release/HANHUIWEN/Praxo-Core-0.21.0 | 已发布 0.21.0；源码标签 `perl/v0.22.0`；可移植配置；源码标签已暂存，尚未创建 |
| Haskell | Hackage | `0.22.1` | https://hackage.haskell.org/package/praxo-core-0.22.1 | 已发布 0.22.1；源码标签 `haskell/v0.23.0`；可移植配置库；源码标签已暂存，尚未创建 |
| R | r-universe | `0.27.0` | https://axisvela.r-universe.dev/praxocore | r-universe 已发布 0.27.0（源码包与各平台二进制均已发布，2026-12-28 在线核对 PACKAGES）；源码标签 `r/v0.27.0`；CRAN 未发布；源码标签已暂存，尚未创建 |
| Nim | nim-lang/packages（Nimble） | `unversioned` | https://github.com/axisvela/praxo-core-nim | split 仓库 `v0.11.0` 已打 tag；nimpkgs 重新抓取待完成；源码标签 `nim/v0.22.0`；源码标签已暂存，尚未创建 |

### PHP 0.10.1 缺陷与 0.10.2 修正（2026-11-28）

Packagist `axisvela/praxo-core==0.10.1` 损坏：其 split 产物缺少
`src/autoload.php` 必需的 `src/PluginProcessHost.php`。
[CI 46030983730](https://github.com/axisvela/praxo-core/actions/runs/46030983730)
安装成功后在 Composer autoload 阶段失败。不要使用 `0.10.1`。

`0.10.2` 从 split commit `ff9d2fe` 发布完整运行时载荷。Packagist 已索引
`v0.10.2`；全新外部消费者在不使用 path 仓库或本地回退的情况下安装了该 dist，
并验证自动加载、插件宿主类、allow 产生一次效果、deny 零效果。源码构建器与隔离
Composer 检查共 8 项通过，另有 166 项原生测试通过。

## 已上传或等待索引

| 语言 | 注册表 | 版本 | 地址 | 状态 |
| --- | --- | --- | --- | --- |
| Julia | Julia General Registry | not registered | https://github.com/axisvela/PraxoCore.jl/releases/tag/0.23.0 | 源码标签 `julia/v0.24.0`（已暂存，尚未创建）；split tag `0.23.0` 已在 PraxoCore.jl；General 注册申请已撤回（上游政策评审）；mirror tag 不等于 General 可用 |
| V | VPM | `0.11.0` | https://vpm.vlang.io/packages/axisvela.praxocore | 已发布 0.11.0；源码标签 `v/v0.22.0`；split tag 0.21.0；VPM 0.21.0 索引待完成 |
| Delphi / Free Pascal | OPM / GitHub release | `0.15.0` | https://github.com/axisvela/praxo-core/releases/tag/delphi%2Fv0.22.0 | OPM 已收录 0.15.0（VersionAsString 0.15.0.0）；0.22.0 OPM zip/json 已挂 GitHub release；源码标签 `delphi/v0.23.0`；Lazarus IDE/widgetsets 未验证；源码标签已暂存，尚未创建 |

## 仅源码或未发布到注册表

| 语言 | 源码标签 | 注册表状态 |
| --- | --- | --- |
| Fortran | `fortran/v0.24.0`（源码标签已暂存，尚未创建） | fpm registry 上游暂停 |
| COBOL | `cobol/v0.21.0`（源码标签已暂存，尚未创建） | 无主流注册表 |
| OCaml | `ocaml/v0.24.0`（源码标签已暂存，尚未创建） | 未发布到 opam；替代提交待审核；已记录 split tag `v0.13.0`；见[发布状态](https://github.com/axisvela/praxo-core/blob/main/language/ocaml/PUBLISHING.md) |
| Objective-C | `objc/v0.22.0`（源码标签已暂存，尚未创建） | CocoaPods 发布暂缓；需要 macOS/Xcode 与 Trunk token |
| Zig | `zig/v0.23.0`（源码标签已暂存，尚未创建） | 无中央注册表 |
| Tcl / Lisp / Prolog | `tcl/v0.1.0`、`lisp/v0.1.0`、`prolog/v0.1.1` | 桥接包；注册表发布待完成 |

成熟度、行为证据和 consumer smoke 的区别见[支持政策](support.md)。
不是生产就绪证据。

## 下载指标

历史 registry 下载快照与长表数据保存在
[`data/registry-downloads`](https://github.com/axisvela/praxo-core/blob/main/data/registry-downloads/summary.md)。
这些数字是 registry 活动，不是采用证据；缺失值不视为零。
