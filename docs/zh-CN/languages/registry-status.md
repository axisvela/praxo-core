# 注册表发布状态

公开审计：2026-11-29。下方带版本号的 registry URL 记录已发布可用性，不代表接受包描述或消费者安装。
当前状态核对：2027-01-01。全部 30 个 0.5.0 Core 源码标签均已推送，包括补丁源码标签 C# `csharp/v0.26.1`、Dart `dart/v0.23.1`、Elixir `elixir/v0.27.1`、Lua `lua/v0.24.1`、Perl `perl/v0.23.1` 与 R `r/v0.28.1`。Go 模块代理仍为 `v2.26.0`；PyPI、npm、crates.io、NuGet、RubyGems、Hex、Hackage 与 LuaRocks 发布版本记录于下表。Java Maven Central 已发布 `0.29.0`，并提供 `java/v0.29.0` JAR/Release 资产。未更新的待处理行保留此前证据。

本页汇总各语言实现的发布位置。源码标签、包注册表版本、一致性测试与生产验证是相互独立的声明。注册表版本不意味着完全兼容 Go 或已达到生产可用。

注册表页面是发布快照；其描述、关键词与 README 可能落后于源码仓库与文档站点。页面清单与当前试点页面审计见 [Registry 页面与包介绍](registry-pages.md)。

每个语言源码目录还提供面向注册表的 `REGISTRY.md`、`llms.txt` 与 `llms.md`；中心列表见 [language/REGISTRY-INDEX.md](https://github.com/axisvela/praxo-core/blob/main/language/REGISTRY-INDEX.md)。这些是源码入口，不是注册表页面已刷新的证据。

当前 30 个活动 Core 实现的源码版本记录于 `language/registry-metadata.json`；全部 30 个当前 0.5.0 源码标签均已推送。下表记录的已发布包包括 Go 模块代理 `v2.26.0`、PyPI `0.29.0`、npm `0.29.0`、crates.io `0.28.0`、NuGet `0.26.1`、RubyGems `0.27.0`、LuaRocks `0.24.1-1`、Packagist `0.27.0` 与 C xmake `0.16.0`；Java Maven Central 已发布 `0.29.0`，并提供 `java/v0.29.0` JAR/Release 资产。COBOL 仍为源码 `0.21.0`，绑定契约 `0.4.0`。各语言源码与注册表版本见 changelog 及下表。

全部 30 个已发布 Core 框架实现均绑定 `0.5.0`（当前源码元数据）：全部 30 个当前 Core 源码标签均已推送，此前的 Core 标签保留为历史绑定。COBOL 仍绑定 supported `0.4.0`。12 个 Bridge/Sample 快照携带 `0.4.0` 标签，其旧 `0.2.0` 标签保留为历史。已记录发布版本包括 Dart `0.23.1`、Elixir `0.27.1`、Perl `0.23.1`、R `0.28.0`、Erlang `0.26.0`、PowerShell `0.22.0`、Swift `0.23.0` 与 Haskell `0.24.0`。Julia 仍未在 General 注册；MATLAB File Exchange 保持 `0.10.0`，Octave Packages 保持 `0.15.0`。下表区分源码标签与分发版本。MATLAB/Octave 共享核心的运行时验证仅使用 GNU Octave 11.3.0，而非原生 MATLAB。绑定不代表具备所有可选能力；参见 [发布绑定覆盖](../project/status/contract-status.md#release-binding-coverage)。

## 教程、候选场景与参考应用

- [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/)：交付标准与参考应用组合。
- [100 个候选 Agent 场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/)：候选业务目标及已有相关切片。
- [统一教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/)：跨语言教程、示例与应用路径。
- [参考应用组合](../project/status/delivery-history.md#reference-application-portfolio)：计划中与已有的完整宿主集成。
- 各语言的 `REGISTRY.md` 会链接对应 `Tutorial/` 和 `application/` 源码目录。

## 已发布版本

本页也是注册表版本的**语言发布索引**。独立源码 tag 与声明能力见[语言实现目录](index.md)。
GitHub Latest 仅代表根 praxo-core 公共部分发布，不代表最近发布的语言包或 Go 模块发布。

| 语言 | 注册表 | 版本 | 地址 | 状态 |
| --- | --- | --- | --- | --- |
| Go | Go module proxy / pkg.go.dev | `v2.26.0` | https://pkg.go.dev/github.com/axisvela/praxo-core-go/v2@v2.26.0 | 已发布 v2.26.0；当前源码标签 `go/v2.27.0` 已推送并创建 GitHub Release；2026-12-30 核验模块下载及不改源码的消费者升级；模块代理 v2.27.0 未发布 |
| Python | PyPI | `0.29.0` | https://pypi.org/project/praxo-core/0.29.0/ | 已发布 0.29.0；当前源码标签 `python/v0.29.0` 已推送；2027-01-01 核验 PyPI 版本元数据；保留此前 0.28.0 wheel 与消费者证据 |
| TypeScript | npm | `0.29.0` | https://www.npmjs.com/package/@axisvela/praxo-core/v/0.29.0 | staged 批准后已发布 0.29.0；当前源码标签 `typescript/v0.29.0` 已推送；2027-01-01 核验 npm 版本元数据；保留此前 0.28.0 tarball 与消费者证据 |
| Java | Maven Central | `0.29.0` | https://repo1.maven.org/maven2/com/axisvela/praxo-core/0.29.0/ | 已发布 Maven Central 0.29.0（2027-01-01 核验）；当前源码标签 `java/v0.29.0` 已推送并构建 JAR Release；保留此前 0.20.0 证据 |
| Rust | crates.io | `0.28.0` | https://crates.io/crates/praxo-core/0.28.0 | 已发布 0.28.0；当前源码标签 `rust/v0.28.0` 已推送；2027-01-01 核验 crates.io 元数据 |
| C# | NuGet | `0.26.1` | https://www.nuget.org/packages/Praxo.Core/0.26.1 | 已发布 0.26.1（2027-01-01 核验包元数据）；当前源码标签 `csharp/v0.26.1` 已推送；适配器 `Praxo.Core.Kelivela` 仍独立版本化 |
| C | xmake | `0.16.0` | https://packages.xmake.io/packages/praxo-core | xmake 已发布；当前源码标签 `c/v0.31.0` 已推送并创建 GitHub Release；此前源码标签与 Release `c/v0.30.1` 已发布；`c/v0.30.0` 保持不变；vcpkg 与 Conan 待完成 |
| C++ | xmake | `0.12.0` | https://packages.xmake.io/packages/praxo-core-cpp | xmake 0.12.0 已发布；当前源码标签 `cpp/v0.26.0` 已推送并创建 GitHub Release；vcpkg 与 Conan 待完成 |
| Elixir | Hex / HexDocs | `0.27.1` | https://hex.pm/packages/praxo_core/0.27.1; https://praxo-core.hexdocs.pm/0.27.1/ | 已发布 0.27.1；当前源码标签 `elixir/v0.27.1` 已推送；2027-01-01 核验注册表可用性 |
| Erlang | Hex | `0.26.0` | https://hex.pm/packages/praxo_core_erlang/0.26.0 | 已发布 0.26.0；当前源码标签 `erlang/v0.26.0` 已推送；2027-01-01 核验注册表可用性 |
| Ruby | RubyGems | `0.27.0` | https://rubygems.org/gems/praxo-core/versions/0.27.0 | 已发布 0.27.0；当前源码标签 `ruby/v0.27.0` 已推送；2027-01-01 核验注册表可用性 |
| Lua | LuaRocks | `0.24.1-1` | https://luarocks.org/modules/hanhhuiwen/praxo-core/0.24.1-1 | 已发布 0.24.1-1；当前源码标签 `lua/v0.24.1` 已推送；2027-01-01 核验托管 rockspec |
| PHP | Packagist | `0.27.0` | https://packagist.org/packages/axisvela/praxo-core#v0.27.0 | 已发布 0.27.0；当前源码标签 `php/v0.28.0` 已推送并创建 GitHub Release；Packagist 0.28.0 未发布；Packagist API 的 source/dist 提交与 PHP 镜像提交 `fe93bff14e3e` 一致 |
| Dart | pub.dev | `0.23.1` | https://pub.dev/packages/praxo_core/versions/0.23.1 | 已发布 0.23.1；当前源码标签 `dart/v0.23.1` 已推送；2027-01-01 核验 pub.dev 元数据；公共 API 已有 dartdoc 覆盖 |
| D | DUB | `0.21.0` | https://code.dlang.org/packages/praxo-core | 已记录注册表 0.21.0；当前源码标签 `d/v0.23.0` 已推送并创建 GitHub Release；此前源码及 split 标签 `d/v0.22.0` / `v0.22.0` 已推送；DMD 插件进程测试通过 |
| Swift | SPM / Swift Package Index | `0.23.0` | https://swiftpackageindex.com/axisvela/praxo-core-swift | 已记录索引 0.23.0；当前源码标签 `swift/v0.25.0` 已推送并创建 GitHub Release；此前源码及 split 标签 `swift/v0.24.0` / `v0.24.0` 已推送；未记录消费者 smoke |
| MATLAB | MATLAB File Exchange | `0.10.0` | https://www.mathworks.com/matlabcentral/fileexchange/185166-praxo-core | 2026-12-01 已发布；当前源码标签 `matlab/v0.24.0` 已推送并创建 GitHub Release；此前 `matlab/v0.23.0` 已推送；引用 `0.10.0`；MATLAB 兼容性未验证 |
| Octave | Octave Packages | `0.15.0` | https://gnu-octave.github.io/packages/praxo-core/ | 2026-12-25 已索引（包 0.15.0）；当前源码标签 `octave/v0.24.0` 已推送并创建 GitHub Release；此前 `octave/v0.23.0` 已推送；0.21.0 包 PR #913 待合并；未记录消费者安装 smoke |
| PowerShell Core | PowerShell Gallery | `0.22.0` | https://www.powershellgallery.com/packages/praxo-core-ps/0.22.0 | 已发布 0.22.0（2027-01-01 Publish-Module 工作流通过；本地 Gallery 端点检查不可用）；当前源码标签 `powershell/v0.22.0` 已推送 |
| PowerShell Bridge | PowerShell Gallery | `0.1.0` | https://www.powershellgallery.com/packages/praxo-core-ps-br/0.1.0 | 已发布 |
| Perl | CPAN | `0.23.1` | https://metacpan.org/release/HANHUIWEN/Praxo-Core-0.23.1 | 已发布 0.23.1；当前源码标签 `perl/v0.23.1` 已推送；2027-01-01 MetaCPAN release 页面可用（观察到 API 索引延迟） |
| Haskell | Hackage | `0.24.0` | https://hackage.haskell.org/package/praxo-core-0.24.0 | 已发布 0.24.0；当前源码标签 `haskell/v0.24.0` 已推送；2027-01-01 核验 Hackage 元数据 |
| R | r-universe | `0.28.0` | https://axisvela.r-universe.dev/praxocore | r-universe 已发布 0.28.0（2027-01-01 在 PACKAGES 核验源码包；平台重建待完成）；当前源码标签 `r/v0.28.1` 已推送且源码门禁通过；此前 `r/v0.28.0` 保留为历史源码标签；CRAN 未发布 |
| Nim | nim-lang/packages（Nimble） | `unversioned` | https://github.com/axisvela/praxo-core-nim | split 仓库 `v0.22.0` 已打 tag；nimpkgs 重新抓取待完成；当前源码标签 `nim/v0.23.0` 已推送并创建 GitHub Release |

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
| Julia | Julia General Registry | not registered | https://github.com/axisvela/PraxoCore.jl/releases/tag/0.24.0 | 当前源码标签 `julia/v0.25.0` 已推送；此前 `julia/v0.24.0` 与 split tag `0.24.0` 已发布；2026-12-30 下载 tag 压缩包并通过 instantiate、conformance 与原生测试；General 仍不可用 |
| V | VPM | `0.11.0` | https://vpm.vlang.io/packages/axisvela.praxocore | 已记录注册表 0.11.0；当前源码标签 `v/v0.23.0` 已推送并创建 GitHub Release；此前 `v/v0.22.0` 与 split 标签 `v0.22.0` 已推送；VPM 索引未复核 |
| Delphi / Free Pascal | OPM / GitHub release | `0.15.0` | https://github.com/axisvela/praxo-core/releases/tag/delphi%2Fv0.23.0 | OPM 已收录 0.15.0（VersionAsString 0.15.0.0）；当前源码标签 `delphi/v0.24.0` 已推送并创建 GitHub Release；此前源码标签及 Release `delphi/v0.23.0` 已发布；不是新的 OPM 或 DPM 发布；Lazarus IDE/widgetsets 未验证 |

## 仅源码或未发布到注册表

| 语言 | 源码标签 | 注册表状态 |
| --- | --- | --- |
| Fortran | `fortran/v0.25.0` | 源码标签已推送并创建 GitHub Release；fpm registry 上游暂停 |
| COBOL | `cobol/v0.21.0` | 无主流注册表 |
| OCaml | `ocaml/v0.25.0` | 当前源码标签 `ocaml/v0.25.0` 已推送并创建 GitHub Release；此前 `ocaml/v0.24.0` 与 split tag `v0.24.0` 已发布；下载的 tag 压缩包与全部 140 个生成文件逐字节一致；规范包 CI 在 OCaml 4.14.2 与 5.5.0 下通过 opam 安装测试；未发布 opam |
| Objective-C | `objc/v0.23.0` | 当前源码标签 `objc/v0.23.0` 已推送；标记版本上的 pod lint 已通过（run `53099975457`）；保留 `objc/v0.22.0` 不变；未发布 objc/v0.23.0 GitHub Release；CocoaPods Trunk 已停止作为发布目标 |
| Zig | `zig/v0.24.0` | 当前源码标签 `zig/v0.24.0` 已推送并创建 GitHub Release；无中央注册表 |
| Tcl / Lisp / Prolog | `tcl/v0.2.0`、`lisp/v0.2.0`、`prolog/v0.2.0` | 桥接源码标签；历史 `0.1.x` 标签（`tcl/v0.1.0`、`lisp/v0.1.0`、`prolog/v0.1.1`）对应的包未发布到包注册表，当前 `0.2.0` 快照同样没有独立 registry 包 |

成熟度、行为证据和 consumer smoke 的区别见[支持政策](support.md)。
不是生产就绪证据。

## 下载指标

历史 registry 下载快照与长表数据保存在
[`data/registry-downloads`](https://github.com/axisvela/praxo-core/blob/main/data/registry-downloads/summary.md)。
这些数字是 registry 活动，不是采用证据；缺失值不视为零。
