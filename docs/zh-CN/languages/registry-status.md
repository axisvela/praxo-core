# 注册表发布状态

**当前状态核对：2027-01-01。** 本次核对不表示重新执行了每个注册表版本的安装或生产验收。
2026-11-29 是历史公开审计日期，不是本页全部条目的最新验证日期；各行保留自己的证据日期与限制。

- **源码与契约：** 31 个已发布 Core 框架实现中，30 个当前源码版本绑定 `0.5.0`，COBOL 仍绑定受支持的 `0.4.0`。12 个 Bridge/Sample 快照绑定 `0.4.0`。当前源码标签已推送，不表示所有注册表均已更新。
- **分发版本：** 已发布或已索引的版本以本页下方各语言表格为准，不在顶部重复维护另一份版本清单。源码版本见 `language/registry-metadata.json` 与[语言总表](matrix.md)。
- **独立检查：** 单仓库源码标签、mirror/split 主分支、分发仓库 tag、GitHub Release、注册表索引、隔离消费者安装与生产验收是不同状态，不能相互替代。
- **分发核对：** 31 个 Core 分发仓库均已有当前 tag 与 GitHub Release；九个独立生成的发布源 split 已通过规范生成器刷新。五个 Sample mirror 保持仅 tag 的既有发布政策。这不表示所有注册表索引或消费者结果均已刷新。
- **验证边界：** 契约绑定不代表完整 Go 功能对等或所有可选能力。MATLAB/Octave 共享核心仅有 GNU Octave 11.3.0 运行证据，原生 MATLAB 未验证。参见[发布绑定覆盖](../project/status/contract-status.md#release-binding-coverage)。

注册表页面的描述、关键词与 README 可能落后于源码；页面验收见[Registry 页面与包介绍](registry-pages.md)。
各语言的 `REGISTRY.md`、`llms.txt` 与 `llms.md` 汇总于 [language/REGISTRY-INDEX.md](https://github.com/axisvela/praxo-core/blob/main/language/REGISTRY-INDEX.md)，它们不是注册表页面已刷新的证据。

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
| Go | Go module proxy / pkg.go.dev | `v2.27.0` | https://pkg.go.dev/github.com/axisvela/praxo-core-go/v2@v2.27.0 | 源码标签 `go/v2.27.0` 与模块标签 `v2.27.0` 均有 GitHub Release；2027-01-01 核验 proxy 元数据及无 replace 的隔离模块消费者（9 项 allow/deny 与治理检查、vet/build/run）；此前升级证据保留各自版本范围 |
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
| PHP | Packagist | `0.28.0` | https://packagist.org/packages/axisvela/praxo-core#v0.28.0 | 源码 `php/v0.28.0` 与 split `v0.28.0` 均有 GitHub Release；2027-01-01 核验 Packagist API 与页面元数据为 `v0.28.0`，指向 split 提交 `4666a35bab73`（211 个生成文件）；无 path 仓库或本地回退的隔离 Packagist Composer 安装 `0.28.0` 通过 allow/deny 消费者测试、autoload 与 `PluginProcessHost.php` 检查 |
| Dart | pub.dev | `0.23.1` | https://pub.dev/packages/praxo_core/versions/0.23.1 | 已发布 0.23.1；当前源码标签 `dart/v0.23.1` 已推送；2027-01-01 核验 pub.dev 元数据；公共 API 已有 dartdoc 覆盖 |
| D | DUB | `0.21.0` | https://code.dlang.org/packages/praxo-core | 已记录注册表 0.21.0；当前源码 `d/v0.23.0` 与 split `v0.23.0` 均有 GitHub Release；2027-01-01 核验当前 split 载荷；本次检查不刷新 DUB 索引声明 |
| Swift | SPM / Swift Package Index | `0.23.0` | https://swiftpackageindex.com/axisvela/praxo-core-swift | 已记录索引 0.23.0；当前源码 `swift/v0.25.0` 与 split `v0.25.0` 均有 GitHub Release；2027-01-01 核验当前 split 载荷；SPI 索引与消费者 smoke 未复核 |
| MATLAB | MATLAB File Exchange | `0.10.0` | https://www.mathworks.com/matlabcentral/fileexchange/185166-praxo-core | 2026-12-01 已发布；当前源码标签 `matlab/v0.24.0` 已推送并创建 GitHub Release；此前 `matlab/v0.23.0` 已推送；引用 `0.10.0`；MATLAB 兼容性未验证 |
| Octave | Octave Packages | `0.15.0` | https://gnu-octave.github.io/packages/praxo-core/ | 2026-12-25 已索引（包 0.15.0）；当前源码标签 `octave/v0.24.0` 已推送并创建 GitHub Release；此前 `octave/v0.23.0` 已推送；0.21.0 包 PR #913 待合并；未记录消费者安装 smoke |
| PowerShell Core | PowerShell Gallery | `0.22.0` | https://www.powershellgallery.com/packages/praxo-core-ps/0.22.0 | 已发布 0.22.0（2027-01-01 Publish-Module 工作流通过；本地 Gallery 端点检查不可用）；当前源码标签 `powershell/v0.22.0` 已推送 |
| PowerShell Bridge | PowerShell Gallery | `0.1.0` | https://www.powershellgallery.com/packages/praxo-core-ps-br/0.1.0 | 已发布 |
| Perl | CPAN | `0.23.1` | https://metacpan.org/release/HANHUIWEN/Praxo-Core-0.23.1 | 已发布 0.23.1；当前源码标签 `perl/v0.23.1` 已推送；2027-01-01 MetaCPAN release 页面可用（观察到 API 索引延迟） |
| Haskell | Hackage | `0.24.0` | https://hackage.haskell.org/package/praxo-core-0.24.0 | 已发布 0.24.0；当前源码标签 `haskell/v0.24.0` 已推送；2027-01-01 核验 Hackage 元数据 |
| R | r-universe | `0.28.1` | https://axisvela.r-universe.dev/praxocore | 2027-01-01 核验源码 PACKAGES 及运行 `53132078821` 的 Linux/macOS/Windows/Wasm 0.28.1 产物；source/Wasm 检查 OK，其余平台检查 WARNING（非无警告验收）；源码 `r/v0.28.1` 与 mirror `v0.28.1` 均有 GitHub Release；CRAN 未发布 |
| Nim | nim-lang/packages（Nimble） | `unversioned` | https://github.com/axisvela/praxo-core-nim | 源码 `nim/v0.23.0` 与 split `v0.23.0` 均有 GitHub Release；2027-01-01 核验当前 split 载荷；nimpkgs 重新抓取待完成 |

### PHP 0.10.1 缺陷与 0.10.2 修正（2026-11-28）

历史兼容提示：不要使用缺少运行时文件的 PHP `0.10.1`；`0.10.2` 已修正。
详细缺陷与当时的验收证据见 [PHP 发布记录](https://github.com/axisvela/praxo-core/blob/main/language/php/PUBLISHING.md#published-defect)；
当前发布状态以上表为准，不由这份历史记录推断。

## 已上传或等待索引

| 语言 | 注册表 | 版本 | 地址 | 状态 |
| --- | --- | --- | --- | --- |
| Julia | Julia General Registry | not registered | https://github.com/axisvela/PraxoCore.jl/releases/tag/0.25.0 | 源码 `julia/v0.25.0` 与 split `0.25.0` 均有 GitHub Release；2027-01-01 核验当前 split 载荷；2026-12-30 压缩包及运行时证据仍仅针对 0.24.0；General 仍不可用 |
| V | VPM | `0.11.0` | https://vpm.vlang.io/packages/axisvela.praxocore | 已记录注册表 0.11.0；源码 `v/v0.23.0` 与 split `v0.23.0` 均有 GitHub Release；2027-01-01 核验当前 split 载荷；VPM 索引未复核 |
| Delphi / Free Pascal | OPM / GitHub release | `0.15.0` | https://github.com/axisvela/praxo-core/releases/tag/delphi%2Fv0.23.0 | OPM 已收录 0.15.0（VersionAsString 0.15.0.0）；当前源码标签 `delphi/v0.24.0` 已推送并创建 GitHub Release；此前源码标签及 Release `delphi/v0.23.0` 已发布；不是新的 OPM 或 DPM 发布；Lazarus IDE/widgetsets 未验证 |

## 仅源码或未发布到注册表

| 语言 | 源码标签 | 注册表状态 |
| --- | --- | --- |
| Fortran | `fortran/v0.25.0` | 源码标签已推送并创建 GitHub Release；fpm registry 上游暂停 |
| COBOL | `cobol/v0.21.0` | 无主流注册表 |
| OCaml | `ocaml/v0.25.0` | 源码 `ocaml/v0.25.0` 与 split `v0.25.0` 均有 GitHub Release；split 提交 `70028bb5dfcf` 与含关联及可选 OTLP 的 162 个生成文件一致；规范独立包在 `53135516899` 中通过 4.14.2/5.5.0 的 Dune/opam 与消费者 CI；未发布 opam |
| Objective-C | `objc/v0.23.0` | 当前源码标签 `objc/v0.23.0` 与 mirror 标签 `v0.23.0` 均有 GitHub Release；标记版本上的 pod lint 已通过（run `53099975457`）；保留 `objc/v0.22.0` 不变；CocoaPods Trunk 仍不作为发布目标 |
| Zig | `zig/v0.24.0` | 当前源码标签 `zig/v0.24.0` 已推送并创建 GitHub Release；无中央注册表 |
| Tcl / Lisp / Prolog | `tcl/v0.2.0`、`lisp/v0.2.0`、`prolog/v0.2.0` | 桥接源码标签；历史 `0.1.x` 标签（`tcl/v0.1.0`、`lisp/v0.1.0`、`prolog/v0.1.1`）对应的包未发布到包注册表，当前 `0.2.0` 快照同样没有独立 registry 包 |

成熟度、行为证据和 consumer smoke 的区别见[支持政策](support.md)。
不是生产就绪证据。

## 下载指标

历史 registry 下载快照与长表数据保存在
[`data/registry-downloads`](https://github.com/axisvela/praxo-core/blob/main/data/registry-downloads/summary.md)。
这些数字是 registry 活动，不是采用证据；缺失值不视为零。
