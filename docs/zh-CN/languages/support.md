# 语言实现支持政策

Go 是参考实现。[语言支持矩阵](https://github.com/axisvela/praxo-core/blob/main/spec/languages.md)
记录各语言的声明范围、源码标签与 CI 覆盖；该矩阵是实现状态的规范来源。

## Framework 目标

每个独立语言实现默认以共享核心契约的原生 Framework 实现为最终目标。
Wire 是中间阶段，不是永久的产品分类。只有明确记录的语言或运行时技术限制
确实阻止完整 Framework 实现时，才将 Wire 保留为最终范围。

工具链暂缺、开发尚未完成、需求较少或维护者尚未到位，都不等于语言不支持
Framework 行为。消费者和维护门槛决定何时启动工作，不改变最终目标。
最终目标也不代表当前已经可用、承诺交付日期、具备 Go 的全部可选集成或生产就绪。

## 当前阶段与交付形式

| 当前阶段或形式 | 含义 |
| --- | --- |
| Framework（`Core`） | 在声明的公开范围内提供原生框架行为，通过共享向量验证 |
| Wire | 正在向 Framework 演进的中间实现，当前只声明序列化与 wire 范围 |
| Bridge | 通过进程或 HTTP 边界调用受维护运行时 |
| Sample | 复用已有语言实现的示例，不是另一个独立运行时 |

实现类型不是稳定性等级，也不保证拥有 Go 的全部功能。采用前应阅读具体语言的
公开 API 和限制。
Bridge、Sample 描述运行时的接入方式，不证明其语言缺乏 Framework 实现能力；
共享运行时的语言可以复用宿主 Framework，而不是重复编写 Agent 循环。
Kotlin、VB.NET、Scala 等仅示例实现保留在本仓库，作为宿主 Core 的示例。JavaScript、
Kotlin、Clojure、Groovy 与 Scala 另有链接到 TypeScript 或 Java Core 的示例/教程发现镜像，
用于教程、例子与参考应用；它们不是独立 Core 包，除非升级为独立版本化的 Core。

<span id="behavior-evidence"></span>

## 行为证据 {#_3}

当前 wired 集合中所有独立实现的 Core SDK 都应覆盖同一组声明的 agent 行为。不存在公开的能力等级。契约交付形式（`Core`、`Wire`、`Bridge`、`Sample`）与行为证据相互独立。

- Wired 集合是在 Behavior Lab 中运行测试的语言集合。
- 场景隔离证据：每个场景都有具名测试。严格实验室门禁适用于 Go、Python、TypeScript 和 Java。
- 原生套件证据：完整原生测试覆盖相关场景，但失败不会隔离到单个场景。矩阵按单元格记录证据类型。
- 源码中全部十六种 wired 语言覆盖全部二十个场景。COBOL、Lua、PHP 和 Fortran 的并行工具将并发委托给调用方提供的批处理回调。
- `unsupported` 单元格是已记录的缺口，既不是失败也不是通过。

### 并行工具执行语义 {#parallel-tool-execution-semantics}

`maxParallelTools` / `max_parallel_tools` 是上限，不承诺原生线程。契约允许实现以三种方式满足：

| 语义 | 实现 | 含义 |
| --- | --- | --- |
| 有界并发执行 | Go、Python、TypeScript、Java、Rust、C#、C++、Ruby、Elixir、Erlang、R、C（Unix 使用线程；Windows 保留顺序回退） | Core 按配置上限调度工作单元，并保持调用/结果顺序与首个错误规则。工具回调必须可安全并发调用。 |
| 调用方委托批处理 | COBOL、Lua、PHP、Fortran | Core 负责准备调用并保持顺序与错误语义，并发和上限由调用方提供的批处理回调负责；未提供回调或 Fortran HITL 运行时为顺序执行。 |
| 顺序或有界批观察 | Swift、Dart、Objective-C、Julia、Nim、Perl，以及没有并行选项的实现 | 按有界顺序观察调用而不创建原生线程；该选项不会提高并发度。 |

各语言 parity 记录给出精确证据；上表不增加超出这些记录的能力或保证。

每个单元格和证据类型见[行为实验矩阵](behavior-lab-matrix.md)。契约成熟度不表示完整行为一致。

## 支持模式 {#_4}

项目进入维护导向：安全、正确性、兼容性、依赖更新和可靠分发优先于广度扩张。独立 `0.x`
SDK 分别按 [SDK 1.0 准入清单](../project/status/compatibility-policy.md#sdk-1-0-readiness)
迈向 `1.0`，Go 保持 `v2`。本决策不改变声明能力、成熟度或现有支持范围，也不表示当前
全部制品已完成验收。

所有已发布的 Core 实现都遵循相同的尽力维护政策。不提供响应时间 SLA、完整 Go 功能一致或每个 provider 集成的保证。运行时、工具链、注册表和验证限制按语言记录在本矩阵及链接的证据页面中。

只有真正弃用或实验性的实现才应带有明确例外；不要根据契约成熟度、源码标签或注册表可用性推断例外。

## 版本与分发 {#_5}

- 核心、Core、适配器与契约独立版本化，每个 Core 声明其 `SPEC_VERSION`。
- 版本标签与成熟度相互独立：源码标签记录发布，成熟度记录声明范围的完成情况与验证状态。
- 源码标签不等于已发布到包管理器，应按语言页面中的安装或源码构建步骤操作。

### 源码标签、注册表与消费者 smoke

三者是独立的声明：源码标签记录仓库发布，注册表版本记录包管理器可获取的版本，
消费者 smoke 记录仓库之外的安装与运行。不能用一个为另一个作证。当前状态核对：2026-12-30；Go proxy、PyPI、npm 等行带有 2026-12-30 核验记录，Java Maven Central 及其余行保留各自记录的核验日期，并非新一轮全面在线 registry 审计；
版本化证据 URL 见[Registry 发布状态](registry-status.md)，不可变 README/POM 缺陷见
[页面审计](registry-pages.md)。发布不等于页面验收；下表记录 Java 本地 starter 与服务台检查，其余行不声称新增消费者 smoke 或远端修复。

下表源码标签列记录已推送的源码标签。消费者证据标明测试日期与范围；注册表收录不等于包安装 smoke。
范围说明：第一张 24 行表列出在 consumer-smoke 跟踪清单中有独立行的 24 个 Core 实现（每行单元格如实说明是否实际执行了安装 smoke）；其余 7 个 Core 实现（C、C++、COBOL、Fortran、Objective-C、V 与 Zig）见下方 freshness 表和 [Registry 发布状态](registry-status.md) 中的源码/注册表表。

| 语言 | 源码标签 | 注册表版本 | 消费者安装 smoke |
| --- | --- | --- | --- |
| Go | `go/v2.27.0` | Go proxy `v2.26.0` | 源标签已推送；源码与注册表均为 2.26.0；2026-12-30 模块下载、未改源码 v2.25.0 消费者升级与 allow/deny 检查通过 |
| Python | `python/v0.29.0` | PyPI `praxo-core==0.29.0` 已发布 | 源标签 0.29.0；2027-01-01 核验 PyPI 0.29.0 元数据；保留此前 0.28.0 的 wheel 摘要、隔离安装、allow/deny 与一致性证据（2026-12-30） |
| TypeScript | `typescript/v0.29.0` | npm `@axisvela/praxo-core@0.29.0` 发布为 `latest` 标签 | 源标签 0.29.0；2027-01-01 核验 npm 0.29.0 版本元数据；保留此前 0.28.0 staged 批准、tarball 摘要与隔离消费者证据 |
| Java | `java/v0.29.0` | Maven Central `com.axisvela:praxo-core:0.29.0` 已发布 | 源标签 0.29.0；2027-01-01 核验 Maven Central 0.29.0 发布；已构建 JAR Release 资产；保留此前 0.20.0 本地消费者与 service desk 证据 |
| Rust | `rust/v0.28.0` | crates.io `praxo-core==0.28.0` 已发布 | 源标签 0.28.0；2027-01-01 核验 crates.io 0.28.0 元数据；本地源码消费者测试因 TLS 无法获取索引 |
| C# | `csharp/v0.26.1` | NuGet `Praxo.Core==0.26.1` 与 `Praxo.Core.Kelivela==0.1.0` 已发布 | 源标签 0.26.1；2027-01-01 核验 NuGet 0.26.1 包元数据；保留此前 0.25.0 allow/deny starter 证据 |
| Elixir | `elixir/v0.27.1` | Hex `praxo_core==0.27.1` 已发布 | 源标签 0.27.1；2027-01-01 核验 Hex 0.27.1 注册表可用 |
| Erlang | `erlang/v0.26.0` | Hex `praxo_core_erlang==0.26.0` 已发布 | 源标签 0.26.0；2027-01-01 核验 Hex 0.26.0 注册表可用 |
| Ruby | `ruby/v0.27.0` | RubyGems `praxo-core==0.27.0` 已发布 | 源标签 0.27.0；2027-01-01 核验 RubyGems 0.27.0 注册表可用 |
| Lua | `lua/v0.24.1` | LuaRocks `praxo-core==0.24.1-1` 已发布 | 源标签 0.24.1；2027-01-01 核验 LuaRocks 0.24.1-1 托管 rockspec |
| PHP | `php/v0.28.0` | Packagist `axisvela/praxo-core==0.28.0` 已发布 | 源码标签 `php/v0.28.0` 与 split `v0.28.0` 均有 GitHub Release；2027-01-01 核验 Packagist 元数据及 `4666a35bab73` 上的隔离 Composer 消费者 |
| Dart | `dart/v0.23.1` | pub.dev `praxo_core==0.23.1` 已发布 | 源标签 0.23.1；2027-01-01 核验 pub.dev 0.23.1 注册表可用 |
| D | `d/v0.23.0` | DUB `praxo-core==0.21.0` 已发布 | 源码与 DUB 均为 0.21.0；2026-12-26 已核对 DUB 收录；DMD conformance 与 plugin-process CI 通过 |
| Swift | `swift/v0.25.0` | SPI 收录 `0.23.0` | 2026-12-26 已核对 SPI 页面 Latest Release 为 `0.23.0`；消费者 smoke 未记录 |
| Julia | `julia/v0.25.0` | General 未收录（已撤回）；split tag `0.24.0` | PraxoCore.jl split tag `0.24.0` 已发布；2026-12-30 下载压缩包并通过 instantiate、conformance 与原生测试；General 不可安装 |
| MATLAB | `matlab/v0.24.0` | MATLAB File Exchange `185166` 已发布（`0.10.0`） | 共享核心与隔离 MATLAB 源码包已于 2026-12-25 在 GNU Octave 11.3.0 下验证；原生 MATLAB 执行未验证；注册表 0.10.0 |
| Octave | `octave/v0.24.0` | Octave Packages `praxo-core` 已发布 `0.15.0`（2026-12-25 核验）；0.21.0 包 PR #913 待合并 | 原生 GNU Octave 11.3.0 测试与隔离 `pkg install` 已于 2026-12-25 验证；未记录已发布消费者安装 smoke |
| R | `r/v0.28.1` | r-universe `praxocore==0.28.0` 已发布；CRAN 未发布 | 源标签 0.28.1；2027-01-01 核验 r-universe 0.28.0 源码包，0.28.1 重建待完成；CRAN 未发布 |
| Perl | `perl/v0.23.1` | CPAN `Praxo-Core==0.23.1` 已发布 | 源标签 0.23.1；2027-01-01 MetaCPAN release 页面可用（观察到 API 索引延迟） |
| PowerShell | `powershell/v0.22.0` | PowerShell Gallery `praxo-core-ps==0.22.0` 已发布 | 源标签 0.22.0；2027-01-01 Publish-Module 工作流通过；本地 Gallery 端点检查不可用 |
| Nim | `nim/v0.23.0` | split 标签 `v0.22.0`；nimpkgs 待重新抓取 | 未记录消费者安装 |
| OCaml | `ocaml/v0.25.0` | 未发布到 opam；split tag `v0.24.0` 已发布 | 修复生成器 LF/CRLF 所有权核验后按生成器同步；下载 tag 压缩包与 140 个生成文件逐字节一致；包 CI 通过 |
| Haskell | `haskell/v0.24.0` | Hackage `praxo-core==0.24.0` 已发布 | 源标签 0.24.0；2027-01-01 核验 Hackage 0.24.0 元数据 |
| Delphi / Free Pascal | `delphi/v0.24.0` | 源码 Release `v0.23.0` 已发布；OPM 收录 `0.15.0` | 2026-12-30 发布源码 notes Release；未尝试 DPM；OPM 仍为 0.15.0；Lazarus IDE/widgetsets 未验证 |

### 注册表相对代码的新旧状态 {#_6}

版本对比由 `language/registry-metadata.json` 生成，不是在线 latest 审计。
源码版本由既有 manifest 检查核对；已记录分发版本相同不证明安装、契约或采用验收。
平台限制与消费者证据见上表；更新方式见[状态报告架构](../contributing/status-reporting.md)。

| 语言 | 代码/manifest 版本 | 已记录分发版本 | 版本对比 |
| --- | --- | --- | --- |
| C | `0.31.0` | [xmake `0.16.0`](https://packages.xmake.io/packages/praxo-core) | 记录版本不同 |
| C# | `0.26.1` | [NuGet `0.26.1`](https://www.nuget.org/packages/Praxo.Core) | 记录版本一致 |
| C++ | `0.26.0` | [xmake `0.12.0`](https://packages.xmake.io/packages/praxo-core-cpp) | 记录版本不同 |
| COBOL | `0.21.0` | 未记录发布 | 不推断可获取性 |
| D | `0.23.0` | [DUB `0.21.0`](https://code.dlang.org/packages/praxo-core) | 记录版本不同 |
| Dart | `0.23.1` | [pub.dev `0.23.1`](https://pub.dev/packages/praxo_core) | 记录版本一致 |
| Delphi / Free Pascal | `0.24.0` | [GitHub release / OPM `0.15.0`](https://github.com/axisvela/praxo-core/releases) | 记录版本不同 |
| Elixir | `0.27.1` | [Hex `0.27.1`](https://hex.pm/packages/praxo_core) | 记录版本一致 |
| Erlang | `0.26.0` | [Hex `0.26.0`](https://hex.pm/packages/praxo_core_erlang) | 记录版本一致 |
| Fortran | `0.25.0` | 未记录发布 | 不推断可获取性 |
| Octave | `0.24.0` | [Octave Packages `0.15.0`](https://gnu-octave.github.io/packages/praxo-core/) | 记录版本不同 |
| Go | `2.27.0` | [Go module proxy / pkg.go.dev `v2.27.0`](https://pkg.go.dev/github.com/axisvela/praxo-core-go/v2) | 记录版本一致 |
| Haskell | `0.24.0` | [Hackage `0.24.0`](https://hackage.haskell.org/package/praxo-core) | 记录版本一致 |
| Java | `0.29.0` | [Maven Central `0.29.0`](https://repo1.maven.org/maven2/com/axisvela/praxo-core/) | 记录版本一致 |
| Julia | `0.25.0` | 未记录发布 | 不推断可获取性 |
| Lua | `0.24.1-1` | [LuaRocks `0.24.1-1`](https://luarocks.org/modules/hanhhuiwen/praxo-core) | 记录版本一致 |
| MATLAB | `0.24.0` | [MATLAB File Exchange `0.10.0`](https://www.mathworks.com/matlabcentral/fileexchange/185166-praxo-core) | 记录版本不同 |
| Nim | `0.23.0` | 未记录发布 | 不推断可获取性 |
| OCaml | `0.25.0` | 未记录发布 | 不推断可获取性 |
| Objective-C | `0.23.0` | 未记录发布 | 不推断可获取性 |
| PHP | `0.28.0` | [Packagist `0.28.0`](https://packagist.org/packages/axisvela/praxo-core) | 记录版本一致 |
| Perl | `0.23.1` | [CPAN (MetaCPAN index) `0.23.1`](https://metacpan.org/dist/Praxo-Core) | 记录版本一致 |
| PowerShell | `0.22.0` | [PowerShell Gallery `0.22.0`](https://www.powershellgallery.com/packages/praxo-core-ps) | 记录版本一致 |
| Python | `0.29.0` | [PyPI `0.29.0`](https://pypi.org/project/praxo-core/) | 记录版本一致 |
| R | `0.28.1` | [r-universe `0.28.1`](https://axisvela.r-universe.dev/praxocore) | 记录版本一致 |
| Ruby | `0.27.0` | [RubyGems `0.27.0`](https://rubygems.org/gems/praxo-core) | 记录版本一致 |
| Rust | `0.28.0` | [crates.io `0.28.0`](https://crates.io/crates/praxo-core) | 记录版本一致 |
| Swift | `0.25.0` | [Swift Package Index `0.23.0`](https://swiftpackageindex.com/axisvela/praxo-core-swift) | 记录版本不同 |
| TypeScript | `0.29.0` | [npm `0.29.0`](https://www.npmjs.com/package/@axisvela/praxo-core) | 记录版本一致 |
| V | `0.23.0` | [VPM `0.11.0`](https://vpm.vlang.io/packages/axisvela.praxocore) | 记录版本不同 |
| Zig | `0.24.0` | 未记录发布 | 不推断可获取性 |

不要从注册表安装只有源码标签的语言，也不要假设注册表包包含源码标签的最新行为。
语言页面是安装信息的唯一来源。

以下发布说明仅提供历史能力背景，不是当前安装索引。当前版本以以上表格和
[Registry 发布状态](registry-status.md)为准。

- Python 从源码标签 `python/v0.5.0` 发布 `praxo-core==0.5.0` 到 PyPI；TypeScript 从源码标签
  `typescript/v0.4.1` 发布 `@axisvela/praxo-core@0.4.1` 到 npm，带有 npm
  provenance，并采用 agent framework 优先的 README 和元数据。
- Java 源码标签 `java/v0.7.0` 为 stdio client 和 Harmovela sink 新增 MCP Streamable HTTP 支持，位于 `com.axisvela.praxo.adapters`；Maven groupId 为 `com.axisvela`，包名为 `com.axisvela.praxo`。Maven Central 已发布 `com.axisvela:praxo-core:0.6.0`。较早的 `java/v0.2.3` 标签仍保留 `io.axisvela.praxo`。
- PHP 源码标签 `php/v0.4.0` 在流式运行、取消、SSE 校验、最终授权、生命周期清理，
  以及通过 `batchToolInvoker` 提供的调用方协作式并行工具调度之上增加人工审批
  中断决策。Packagist 发布 `axisvela/praxo-core==0.4.1`，来自独立发布仓库
  `axisvela/praxo-core-php` 的 `v0.4.1` 标签；`v0.4.0`、`v0.3.0` 和 `v0.2.0` 仍可用。
  Core 本身不创建线程。Composer 安装 smoke 尚未记录。
- Ruby 源码标签 `ruby/v0.4.0` 在 middleware、最终工具 allowlist、重新授权、
  生命周期清理、取消、流式回调、原生 SSE parser、有限并行工具和按 run 隔离的
  调用上限之上增加人工审批中断决策。RubyGems 已发布 `praxo-core==0.5.0`；
  `0.4.1`、`0.4.0`、`0.3.0` 和 `0.2.0` 仍可用。已记录的干净项目 smoke 覆盖 `0.4.1`。
- C++ 源码标签 `cpp/v0.5.0` 在 middleware、最终工具 allowlist、重新授权、
  生命周期清理、取消、流式回调、原生 SSE parser、有限并行工具和按 run 隔离的
  调用上限之上增加人工审批中断决策。
- Lua 源码标签 `lua/v0.4.0` 在 middleware、最终工具 allowlist、重新授权、
  生命周期清理、取消、流式回调、原生 SSE parser 和调用方提供的批处理工具调度
  之上增加人工审批中断决策。rock 修订 `0.4.0-1` 由
  `.github/workflows/lua-release.yml` 构建并发布；LuaRocks 同时保留
  `0.3.0-1` 和 `0.2.0-1`。工作流会在干净目录安装生成的 source rock 并运行
  安装后 smoke；registry 安装 smoke 尚未记录。
- C# 源码标签 `csharp/v0.5.0` 新增 OpenAI-compatible、Harmovela、MCP adapter，并保留流式运行、取消、有限并行工具、SSE 校验和人工审批中断决策。
  tag 工作流已发布 NuGet 包 `Praxo.Core==0.5.0`；本地 .NET 消费者安装尚未记录。
- D 已从独立发布仓库 `axisvela/praxo-core-d`（tag `v0.1.0`）在
  DUB/code.dlang.org 发布 `praxo-core==0.1.0`；主仓库保留源码标签
  `d/v0.2.0`。`dub fetch praxo-core` 已通过。
- Dart 已有源码标签 `dart/v0.2.0`，并在 publisher `axisvela.com` 下发布
  `praxo_core==0.2.0` 到 pub.dev。干净项目已安装 `0.1.1`、导入
  `package:praxo_core/praxo_core.dart` 并运行最小 agent。
- Rust 源码标签 `rust/v0.5.0` 新增 provider-neutral model 类型和 OpenAI-compatible、Harmovela、MCP adapter，并保留全部 11 个向量组、原生测试、`tool.Gateway`、`jsonschema.Schema`、流式回调、取消、有限并行工具、人工审批中断决策和 API 快照。crates.io 已发布 `praxo-core==0.5.0`；已记录的干净临时项目安装 smoke 覆盖 `0.1.4`，报告 `SDK_VERSION` `0.1.4` 和 `SPEC_VERSION` `0.2.0`。不包含 VFS 或 plugin hosts。
- R 源码标签 `r/v0.7.1` 在 policy、middleware、生命周期清理、取消、流式回调、SSE parser、有限并行工具、人工审批中断决策和 API 快照之上新增 OpenAI-compatible、Harmovela 和 stdio MCP adapter。Unix 使用 `mclapply`，Windows 使用 PSOCK cluster。r-universe 从 `language/r` 发布 `praxocore==0.7.1`；CRAN 发布尚未声明，发布工作流执行 `R CMD build` 和 `R CMD check`。
- C 源码标签 `c/v0.7.0` 在 policy 授权、有序 middleware、生命周期清理、
  最终工具 allowlist 检查、中途修改后的重新授权、取消、流式回调、SSE parser
  和有限并行工具之上增加人工审批中断决策。Unix 使用 pthread 与逐线程 arena；
  Windows 保持顺序执行。
- Fortran 源码标签 `fortran/v0.7.0` 在全部 11 个向量组、原生测试、API 快照、
  PII/中间件、policy 驱动的 middleware/生命周期授权、取消、流式回调、原生 SSE
  parser 和调用方提供的批处理工具调度之上增加人工审批中断决策；HITL 运行使用
  顺序工具路径。它不是包管理器发布；异步 provider 流不在
  声明范围，受限 JSON Schema 子集仍为部分完成。`0.3.0` 使用 RE2/Unicode 取代
  ASCII matcher，新增原生 C++ 库依赖；历史 `0.2.2` 标签仍保留无此原生依赖的实现。
- COBOL 已有源码标签 `cobol/v0.4.0`，包含全部 11 个向量组、人工审批中断决策、原生与契约测试、调用方持有状态的 scoped registry 和 API 快照。它新增 middleware、生命周期、取消、流式、SSE 和调用方提供的批处理工具调度，行为覆盖达到 20/20；并行工具委托给批处理调度器，而不是原生线程。它不是包管理器发布；其余 Go 面大多为 partial，registry 无并发和 custom spec provider。
- Haskell 已有源码标签 `haskell/v0.3.0`，包含全部 11 个向量组、原生测试、API
  快照/parity 以及运行时/中间件辅助函数。Hackage 已发布
  `praxo-core==0.3.0`；发布工作流为 `.github/workflows/haskell-release.yml`。
  生产就绪尚未声明。
- Delphi/Free Pascal 已有源码标签 `delphi/v0.3.0`，在 Free Pascal 3.2.2 下通过
  全部 11 个向量组、原生测试和 API 快照/parity。OPM 资产已发布到 `delphi/v0.3.0` GitHub release，
  维护者提交待完成。商业 Delphi 编译器和其他目标平台未声明。
- MATLAB 已有源码标签 `matlab/v0.3.0`，包含全部 11 个向量组、原生测试和 API 快照/parity。
  MATLAB File Exchange `185166`（`0.3.0`）已发布；MATLAB 运行时兼容性和真实提供商行为未声明。
- Octave 已有源码标签 `octave/v0.3.0`，在 GNU Octave 11.3.0 下通过全部 11 个向量组、
  原生测试和 API 快照/parity。它与 MATLAB 共享 `language/matlab-octave-core/+praxo`。
  包归档已发布于 `octave/v0.3.0` GitHub release；Octave Packages 现已索引 0.12.0，0.14.0 包 PR #907 待合并，当前状态见上方 registry 表。
- OCaml 已有源码标签 `ocaml/v0.4.0`，包含全部 11 个向量组、原生测试和 API
   快照/parity。split 包仓库 `axisvela/praxo-core-ocaml` 准备了包
   `praxo-core` 0.3.0（模块 `Praxo_core`），不等于 opam 发布；PR #31222 已关闭。原生 `ocamlopt` 编译和
  真实提供商行为未声明。
- Elixir 源码标签 `elixir/v0.6.0` 在 policy、middleware、最终工具 allowlist、
  重新授权、生命周期清理、取消、流式回调、原生 SSE parser、有限并行工具、
  人工审批中断决策和 run 隔离的调用上限之上新增 Harmovela sink 和 stdio MCP
  client。Hex 已发布 `praxo_core==0.6.0`；`0.5.1`、`0.4.1`、`0.4.0`、`0.3.0` 和 `0.2.0` 仍可用。
  HexDocs 已发布： <https://praxo-core.hexdocs.pm/0.6.0/>。
- Erlang 源码标签 `erlang/v0.5.0` 在 policy、middleware、最终工具 allowlist、
  重新授权、生命周期清理、取消、流式回调、原生 SSE parser、有限并行工具和按 run
  隔离的调用上限之上增加人工审批中断决策。Hex 已发布
  `praxo_core_erlang==0.5.0`；`0.4.0`、`0.3.1` 和 `0.2.0` 仍可用。真实提供商行为、
  HTTP 流式路径和生产就绪均未声明。
- Lisp 已有 SBCL 桥接的源码标签 `lisp/v0.1.0`，不提供原生 Lisp 循环；转发、UTF-8、
  错误和退出码检查已在本地和 Linux CI 通过。消费者细节与包管理器发布仍待完成。
- Tcl 已有桥接包装器的源码标签 `tcl/v0.1.0`，不提供原生 Tcl 循环；本地转发、UTF-8、
  错误和退出码测试已通过，远端 CI 与包管理器发布仍待完成。
- Prolog 已有 SWI-Prolog 桥接的源码标签 `prolog/v0.1.1`，不提供原生 Prolog 循环；
  转发、UTF-8、错误和退出码测试已通过。包管理器发布与生产就绪仍未声明。

## 功能边界 {#_7}

Python、TypeScript、Java、Rust、R、C# 包含人工审批中断决策；Python、TypeScript、
Java、C# 还包含流式路径与 OpenAI 兼容适配器，不能据此推断其他语言也具备这些能力。`complete` 表示声明范围内的契约一致性；parity 清单仍可包含
该范围之外的功能 `partial`/`planned` 行。共享向量通过不等于 Go 全功能一致、真实提供商验证、
生产就绪或包仓库发布完成，也不证明已有适配器或已完成集成验证。三层证据见
[适配器状态](adapter-status.md)。

VFS、插件宿主、调度与可选集成应以对应 Core 的 README 和 API 参考为准。
贡献要求见 [Core 设计](../contributing/core-design.md)和
[语言支持规范](../contributing/language-policy.md)。

## 贡献门槛 {#_8}

Core 变更需要声明的向量组、parity 清单、API 检查和语言测试。Wire、Bridge 和 Sample 实现的门槛更窄。
参见[语言政策](../contributing/language-policy.md)和 [Core 设计](../contributing/core-design.md)。安全敏感行为除了共享夹具外，还需要语言特定测试。
