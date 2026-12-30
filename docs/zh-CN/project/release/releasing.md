# 发布要求

praxo-core 公共部分、Go 参考核心、语言 Core、可选适配器和共享规范独立版本化。
每次发布必须说明范围与兼容影响。

## 验证要求

- 更新对应版本文件、变更日志和用户可见的发布说明。
- 通过受影响工件的构建、测试、API 和安全检查。
- Core 通过声明范围的一致性向量与 parity 检查。
- 检查依赖许可，生成适用的 SBOM 和校验和。
- 发布包含标签、提交 SHA、版本、规范版本、Go 工具链、SBOM 范围和每个附件
  哈希的发布清单。校验和覆盖源码包、SBOM 和清单，且不包含校验和文件自身。
- 验证版本标签，优先使用签名标签，例外需要记录。
- 验证用户实际使用的分发工件可以安装。

## 源码版本与已发布版本

`language/registry-metadata.json` 中的 `source_version` 记录 canonical 工作区源码，
在源码标签与注册表包尚未就绪时可以领先 `published_version`。各生成视图
（`support.md` 新旧对比表、`coding-agents.md` 与根 README 注册表版本列）必须用
`sync_language_registry_docs` 与 `sync_support_status` 刷新，不得手工掩盖差异。

纯文档、CI 门禁或元数据修改不会为了追平 `source_version` 与 `published_version`
而创建标签或发布注册表包。在真实发布前，`published_version` 与消费者 starter
pin 保持指向已核验的发布工件。minor 源码版本递增仅面向用户可观察的源码变更
（公开 API、契约行为或可运行的缺陷修复），或记录在 `contract.json`
（`minorSourceBump`）中的约定批量窗口。Java 的 `release_jar_version` 指向最新已构建的
GitHub Release JAR，同样区别于尚未打标签的工作区源码。

## 自动检查

`ci` workflow 采用分层执行：push 和 pull request 运行 Go 核心门禁，并只运行
发生变更的 `language/<lang>` 对应 job；`spec/`、`scripts/` 或 workflow 等共享
路径变更会强制运行完整矩阵。完整矩阵在 nightly 和手动触发时运行；语言 tag
由各 release workflow 自行执行发布门禁。未受影响语言 job 的跳过是预期行为。

`pr-gate` 是分支保护的必需检查。其 `changes` job 通过 `scripts.ci.ci_changes`
分类变更路径，并分发给直接的 `docs-build`、`core-runtime`、`python-runtime`、
`typescript-runtime` 和 `java-runtime` job。每个 runtime job 在自己的 Ubuntu
job 中按所选范围运行构建、conformance、API 快照与公开自检，包括不检出外部
KELIVELA SDK 的 TypeScript 检查。最终 `pr-gate` job 使用 GitHub `needs` 上下文
运行 `scripts.ci.evaluate_pr_gate`，当选中的 job 缺失、跳过、失败或取消，或未选中
的 job 报告失败时按 fail-closed 处理；仅文档变更只要求 `changes` 与 `docs-build`。

根 `release.yml` 工作流（根 `v*` 标签）与 Go `release-go.yml` 工作流
（`go/v*` 标签）在授予独立发布任务写权限之前，都要求标签所指提交的完整 SHA
在 `main` 上具有成功的 `ci` 和 `docs` push 工作流。缺失、未结束、跳过、取消
或失败都会阻断发布；较早的成功不能掩盖较新的失败尝试。其他提交、分支、仓库
或 pull request 的检查不能代替。发布门禁还会验证同提交的 `ci-core`、
`ci-security`、`ci-adapters`、`ci-python`、`ci-typescript` 和 `ci-java` 运行
（如存在）：`changes` 以及必需的 runtime 或 conformance job（`test`、
`spec-conformance`、`module-security`、`adapters`、`python-conformance`、
`typescript-conformance`、`java-conformance`）必须成功，被跳过的必需 job 会阻断
发布。

`spec/published-package-bindings.json` 记录每个已记录的已发布包版本对应的源码
标签与契约版本，包括 Java Maven Central 和 MATLAB 等滞后注册表；该文件由
`scripts.checks.check_published_package_bindings` 校验，不替代源码版本元数据。
crates.io、NuGet、RubyGems、LuaRocks、Maven Central 与 npm 的发布工作流通过
`scripts.release.post_publish_registry_smoke` 验证发布后注册表可检索性与工件摘要；
检索失败会使工作流失败。托管 runner 在获取前取消 job 时，可用
`python -m scripts.ci.rerun_unacquired_jobs --repo axisvela/praxo-core --run-id <id>`
检查该运行；命令默认只做 dry-run，仅选择 `runner_name` 为空且步数为零（或带容量
标注）的取消 job，若重跑会同时重跑无关失败 job 则阻断混合运行，除非显式传入
`--allow-mixed-run`，并且只有 `--execute` 才会提交重跑请求。

文档构建覆盖 `main` 的每次 push，包括仅修改源码的提交，避免同 SHA 要求无法
满足；pull request 的文档构建仍按路径过滤。检查只观察验证时的 Actions 状态，
不会锁定后续重跑，也不代替兼容性、工件安装、签名与发布范围评审。工作流全绿
本身不是创建新版本标签的充分理由。

创建标签前运行本地元数据检查：

```bash
python -m scripts.release.check_release_metadata
```

该检查确认根 `VERSION` 与 `language/go/VERSION` 是相互独立的有效版本，确认
`language/go/api/<go-version>.txt`、两种语言的公共发布说明、变更日志、两个发布
索引、Go 模块主版本和编程 Agent 包映射一致，并确认公开 Go 安装 pin 跟随 Go
源码版本。它还会拒绝缺少完整 revision 的 Behavior Lab 矩阵，以及把已记录运行标为
current 的 CI 任务标签。该检查只验证结构，不代替同 SHA 的 CI 要求。

根 `VERSION` 可以表示先于发布的公共部分源码准备版本。此时两种语言的发布说明必须
包含 `**Status:** prepared`，两个索引必须用 `**prepared**` 标记对应行，当前发布
版本标记仍指向已发布的公共版本。Go 源码版本变化通过 `language/go/VERSION`、API
快照、注册表元数据和编程 Agent 包映射单独跟踪。Registry 入口 README、安装入口和
编程 Agent 包映射使用当前源码版本或不指定版本的安装命令，而不是已记录的已发布
版本；历史发布记录保留在元数据和发布索引中。准备说明不得带有发布日期、工件发布或
源码标签证据。注册表元数据在证据变化前保留已记录的可用性和源码标签，准备版本不是
新标签。通过结构检查不授权创建标签或发布。

手动触发只运行所选提交的只读预检。`release.yml` 的发布任务额外要求根 `v*` 标签
的 push 事件，`release-go.yml` 要求 `go/v*` 标签的 push 事件；手动运行时会跳过，
因此无需创建标签或 Release 就能验证真实门禁。

## 工件证据

GitHub Latest Release 仅代表稳定的根公共部分 `vX.Y.Z`。根 `release.yml` 工作流
显式使用 `gh release create --latest`；Go 源码、语言、规范和适配器 GitHub Release
必须显式设置 `--latest=false`（REST `make_latest: "false"`），不依赖 `legacy`
排序。Go 模块发布仓库单独管理自己的 Latest Release。只发布注册表、不创建 GitHub
Release 的工作流无需该选项。手动 `release-language-source.yml` 为已有语言或
`go/vX.Y.Z` 源码标签发布源码说明，使用 `--verify-tag --latest=false`，不执行包门禁
或注册表发布；必须在发布证据完成后触发。独立版本通过
[语言发布索引](../../languages/registry-status.md)发现。

`release-manifest.json` 记录发布版本、标签、完整提交 SHA、规范版本、报告的 Go
工具链、SBOM 范围，以及每个附件的大小与 SHA-256。`SHA256SUMS` 覆盖源码包、
`sbom.json` 和清单。公共发布中的 SBOM 范围仅为归档内 Go 模块依赖，不是所有独立适配器、
语言 Core 或原生依赖的合并清单；必须保留这一区别，不能把 Go SBOM 当作完整归档
清单。Go 源码发布 `release-go.yml` 使用 `praxo-core-go-` 前缀归档，并继续记录
`language/go` 根模块的 SBOM 范围。

| 工件 | 标签 |
| --- | --- |
| praxo-core 公共部分 | 根 `vX.Y.Z` |
| Go 参考核心源码 | `go/vX.Y.Z` |
| Go 参考核心模块 | `axisvela/praxo-core-go` 上的 `vX.Y.Z` |
| 共享规范 | `spec/vX.Y.Z` |
| 语言 Core | `<language>/vX.Y.Z` |
| 可选 Go 适配器 | `adapters/<name>/vX.Y.Z` |

标签与 `VERSION` 文件使用纯 `X.Y.Z` 版本，不添加 `-rc.1`、`-beta`、`-alpha` 等
预发布后缀。既有标签不可移动。`2.20.0` 及之前的根标签也用作历史 Go 源码标签，
保持不变；后续 Go 源码发布使用 `go/vX.Y.Z`，不得占用根标签。仓库 ruleset 保护根
`refs/tags/v*` 与语言形式 `refs/tags/*/v*`（包含 `go/v*`）免受删除、更新和非快进
移动；Go 发布仓库保护其无前缀模块标签。`python -m scripts.checks.check_version_tags`
校验根、Go 源码和契约标签存在于对应命名空间并与版本文件一致。

Core 必须声明支持的契约版本。根发布工作流只处理根 `v*` 公共部分标签；
`release-go.yml` 处理 `go/v*` Go 源码标签；Core 或适配器的源码标签不会自动完成
包管理器发布。

## 语言发布说明

每个语言 Core 的发布说明放在实现旁的 `language/<language>/CHANGELOG.md`。
语言 `README.md` 链接该文件，公开语言页面又包含 README，因此同一份文件同时服务
源码使用者和文档站点。

- 包版本、`SDK_VERSION`、源码标签和发布说明必须一致。
- `1.0.0` 之前，修复使用 patch，新增功能使用 minor，破坏性变更使用 major。
- 明确区分源码标签发布与包管理器发布，并说明发布说明描述的是哪一种。
- 按需记录 Added、Changed、Fixed 和 Compatibility。
- 不要把语言发布说明移入根变更日志或共享发布页；根变更日志只保留跨语言摘要。

Python 使用 PyPI Trusted Publishing，工作流为
`.github/workflows/release-python.yml`。`python/vX.Y.Z` 标签必须与
`pyproject.toml`、`praxo.__version__` 和 `praxo.SPEC_VERSION` 一致。手动触发默认
只构建 `build-only`；发布到 TestPyPI 或 PyPI 必须显式选择。TestPyPI 需要单独的
trusted publisher。首次创建标签前，必须在 PyPI 配置 owner、repository、workflow
文件名和 environment。PyPI 的 workflow 字段必须
精确填写 `release-python.yml`；填写通用的 `workflow.yml` 不会匹配本仓库。源码标签或构建成功都不
代表 PyPI 已完成发布。

TypeScript 使用独立的 npm 工作流
`.github/workflows/release-typescript.yml`。它校验包名、repository URL、版本和
`typescript/v*` 标签；标签默认只 stage 包，等待维护者批准。直接 `npm publish` 是
显式手动目标，并需要在 npm trusted publisher 中允许该动作。首个 npm 包已用
短期 bypass token 发布为 `0.1.2`，因为当时 staged 批准不可用；该版本不声明
provenance。npm trusted publisher 要求包已存在，因此应在下一次发布前配置
trusted publisher。不要为日常发布使用长期自动化 token。手动触发默认只
build-only。

Java 发布使用 `.github/workflows/release-java.yml`。`java/vX.Y.Z` 标签必须与
`language/java/pom.xml` 一致；标签工作流会编译、运行 conformance 与自检、封存 Maven
载荷、上传 Actions 工件，并创建或更新规范 `java/vX.Y.Z` GitHub Release，附带三个 JAR、
`pom.xml` 和 `SHA256.json`。当 `axisvela/praxo-core-java` 中存在匹配的 `vX.Y.Z` 发布时，
也会上传相同的已封存资产。Maven Central 发布需要手动触发 `publish` 目标，因为账户每月
部署配额有限；请仅在 Java 源码标签稳定后执行。配置 environment `maven-central` 和
secrets `MAVEN_CENTRAL_USERNAME`、`MAVEN_CENTRAL_PASSWORD`、`MAVEN_GPG_PRIVATE_KEY`。
手动触发默认 `build-only`；将 `release_tag` 设为 `java/vX.Y.Z` 可重建该标签并刷新其发布
资产，而不是从 `main` 构建。

Rust 使用 crates.io Trusted Publishing，工作流为
`.github/workflows/release-rust.yml`。`rust/vX.Y.Z` 标签必须与 `Cargo.toml`
的包版本一致。构建 job 运行测试、conformance 和 API snapshot，然后执行
`cargo publish --dry-run`；发布 job 使用 `rust-lang/crates-io-auth-action`
获取短期 token，并跳过已发布的版本。首次创建标签前，必须在 crates.io 配置
trusted publisher，workflow 文件名填 `release-rust.yml`，environment 填
`crates-io`。手动触发默认只构建 `build-only`。

Ruby 使用 RubyGems Trusted Publishing，工作流为
`.github/workflows/release-ruby.yml`。`ruby/vX.Y.Z` 标签必须与
`language/ruby/VERSION` 一致。Pending trusted publisher 的 workflow 文件名填
`release-ruby.yml`，environment 填 `rubygems`；工作流会运行 conformance、API
snapshot、原生测试、构建 gem，并使用短期 RubyGems token 推送。手动触发默认只
构建 `build-only`。

Lua 使用 `.github/workflows/release-lua.yml`。`lua/vX.Y.Z` 标签必须与
`language/lua/VERSION` 和 `praxo-core-X.Y.Z-1.rockspec` 一致。构建 job 运行
conformance、API snapshot 和原生测试，然后打包 source rock、在干净目录安装并运行
安装后 smoke，再上传工件。发布前配置 environment `luarocks` 和仓库 secret
`LUAROCKS_API_KEY`；发布 job 会跳过已发布的修订。手动触发默认只构建
`build-only`。

Perl 使用 `.github/workflows/release-perl.yml`。`perl/vX.Y.Z` 标签必须与
`language/perl/VERSION` 和 `Makefile.PL` 一致。构建 job 运行门禁、构建并测试发行包，
然后上传 CPAN tarball；发布前配置 environment `cpan` 和 secret `PAUSE_USER`、
`PAUSE_PASSWORD`。

Haskell 使用 `.github/workflows/release-haskell.yml`。`haskell/vX.Y.Z` 标签必须与
`language/haskell/praxo-core.cabal` 一致；构建 job 运行原生测试和 `cabal sdist`。
发布前配置 environment `hackage` 和 secret `HACKAGE_TOKEN`。

Elixir 使用 `.github/workflows/release-elixir.yml` 发布 Hex 包和 HexDocs。
`elixir/vX.Y.Z` 标签必须与 `language/elixir/VERSION` 一致；发布前配置 environment
`hex` 和 secret `HEX_API_KEY`。

Julia 使用 `.github/workflows/release-julia.yml` 校验标签并运行测试，然后通过
JuliaRegistrator 向 General Registry 提交 PR；不需要仓库 secret。

R 使用 `.github/workflows/release-r.yml` 执行 `R CMD build` 和 `R CMD check`。
r-universe 从 GitHub 仓库的 `language/r` 子目录构建；CRAN 提交仍需单独人工审核。

Nim 通过 `nim-lang/packages` 的 PR 列表发布，使用
`"subdir": "language/nim"`；Nimble 从 Git 标签推导版本。PowerShell Core
发布构建 C# Core、打包 `Praxo.Core.dll`、运行包装与 API snapshot 检查，并通过
`.github/workflows/release-powershell.yml` 发布 `praxo-core-ps`；配置 environment
`powershell-gallery` 和 secret `PSGALLERY_API_KEY`。桥接包
`praxo-core-ps-br` 由 `.github/workflows/release-powershell-bridge.yml` 构建，
并在包内附带 Linux、Windows 和 macOS 的 `cmd/praxo-bridge` 二进制。Objective-C 使用
`.github/workflows/release-cocoapods.yml`，配置 environment `cocoapods` 和
secret `COCOAPODS_TRUNK_TOKEN`。Swift、V 和桥接包需要按各自 `PUBLISHING.md`
中的拆分仓库或包格式步骤发布。

升级前查看[版本总览](../../releases/index.md)、[兼容性](../status/version-compatibility.md)和
[Core 支持政策](../../languages/support.md)。产品版本与框架版本独立。
