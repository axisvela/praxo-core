# SDK 稳定性证据

2026-12-27 STAB-01 至 STAB-09 就绪评审（Python 与 TypeScript 已具备 1.0 发布决策条件，
Go 保持 v2，Java 源码门槛通过但 Maven Central 分发待发布）以及当前升级/制品证据见
[当前维护基线](maintenance-baseline.md)；本页历史记录不追溯升级。

**状态：** 公开证据摘要；历史基线为 2026-12-05，Java/Python 候选后续检查为 2026-12-08。
历史基线当时的源码契约为 `0.3.0`；当前活动契约为 `0.4.0`。历史 `0.2.0` 证据
与有日期的本地 `0.3.0` 候选检查分开记录。
本页不发布新 SDK 版本，也不宣称发布验收。门槛定义见
[SDK 稳定性验收](../../contributing/sdk-stability.md)。

历史基线修订：`1ed0f3079c5374034ef9faf7719346b8f769ef7f`。该修订的全部 CI 工作流通过。
以下证据是仓库与打包产物证据，不是独立生产验证。

## Java 候选后续检查（2026-12-08） {#java-candidate-review-2026-12-08}

本地工作树检查基于 `c0991cd1861cdb0599641aef1b2f3895f1d9cf77`，包含拟议的一致性检查器
与发布工具变更。这不是对不可变 `java/v0.15.2` 标签或 Maven Central 制品的验证。
下方历史矩阵保留原始范围，不随本次结果晋级。

| 范围 | 结果 | 证据与剩余限制 |
| --- | --- | --- |
| 源码契约/API | 本地范围通过 | 一致性向量、parity、清单负例、API 快照和签名通过。此前 Windows CRLF 快照造成误报；只规范化 CRLF 即通过，未重写快照或改变公共 API。真实签名变化与换行负例通过。 |
| 治理/错误/生命周期 | 已测范围通过 | 治理、安全默认值标志、错误分类、生命周期契约、取消、最终授权、HITL 和流式测试通过。并行失败会取消未完成工作，但会为每个已启动的兄弟任务记录取消结果；生命周期契约测试现强制覆盖该路径，并连续 20 次本地运行通过。独立治理候选 fixture 为四项通过、一项不支持的审批后 hook seam 跳过，不是五项通过。 |
| 候选制品 | 本地范围通过 | `praxo-core-0.15.2.jar`，SHA-256 为 `a5c5f29e5e3e58b5917b968238e37cb076e7a5b2a2897767c86f89d9572a950b`；隔离消费者只引用复制的 JAR 编译运行。验证准确 SDK 版本、allow/deny 效果、缺 Policy/Scope 拒绝，以及显式 None 不暴露工具且拒绝调用。移除 LICENSE 或 ToolScope、提供错误版本、用模型全拒绝冒充工具拒绝时均按预期失败。 |
| 已发布升级/服务台 | 所记录版本通过 | 使用已缓存 Maven 制品完成 `0.3.0` -> `0.14.0` 的不改消费者源码升级检查；`0.14.0` 服务台消费者通过审阅/拒绝及零执行效果。未建立新的注册表抓取证据。 |
| 候选二进制升级 | named scope starter 通过 | 不改发布包 starter 源码，先对缓存 `0.14.0` 编译一次，其 SHA-256 为 `035b0c34e0340345b0da9f2692c03167f709ee446342d74bc297bfbf3f7dda67`；再让同一份已编译消费者分别引用基线和候选 JAR 运行。两者均验证一次允许效果与拒绝零效果。只覆盖显式 Policy/具名 AllowedTools 用法，不代表全部 API 兼容或有意默认值迁移完成。 |
| 运行时/发布验收 | 本地之外待完成 | Windows JDK 25.0.5、Maven 3.9.10、Java 21 编译目标和已有本地启动器变通；不代表 Java 21 运行时、其他平台、托管 Provider 或生产证据。首次托管运行已执行新增检查并暴露上述并行批次结果缺口。修复后托管 `java-conformance` 已在 `ba20b366`（run `47960760101`）通过；组合中的其他检查可能仍在运行。 |

候选制品在一致性检查器和批次结果修复后重建；更早的本地制品摘要不同，不是上方制品。
完整 STAB-01 至 STAB-09 验收仍需明确稳定 API/legacy 保留决策、超出该 starter 的迁移
审查、声明最低运行时/平台证据，以及实际取得的发布制品验收。本次不改变 SDK 版本、
支持范围或成熟度。

## Python 候选后续检查（2026-12-08） {#python-candidate-review-2026-12-08}

本地工作树检查基于 `c0991cd1861cdb0599641aef1b2f3895f1d9cf77`，包含拟议的 Python
打包和测试工具变更。源码为 `0.15.0`、契约为 `0.3.0`；本地制品不代表验证了不可变
`python/v0.15.0` 标签或已发布 PyPI `0.15.0` 制品。

| 范围 | 结果 | 证据与剩余限制 |
| --- | --- | --- |
| 源码契约/API | 本地范围通过 | Python 3.12.8 的一致性、parity、符号快照与签名快照均通过，未重新生成 API 基线。原生套件运行 154 项，明确跳过六项（一项不支持的审批后 hook seam、五项缺少可选 KELIVELA 依赖的测试），无失败。 |
| 重定向证据 | fixture 范围通过 | 初始 Windows 连接中断暴露测试服务端未读 POST 请求体即关闭。现已读取请求体、计数 Provider 源端请求，并捕获 GET 和 POST 转发。各 Provider 必须报告明确的跨源拒绝；不受限重定向会命中捕获端，作为负例。不改变 Provider 运行时行为。 |
| 已安装治理 | 已测范围通过 | wheel 消费者在 checkout 外的干净虚拟环境中使用隔离 Python 运行。覆盖缺 Policy/Scope、显式 None、允许效果、拒绝零效果、实际工具授权、代码/分发版本一致、MIT 元数据和许可证文件。smoke 回归能拒绝 legacy-only 和模型全拒绝造成的假通过。 |
| Wheel/sdist | 本地范围通过 | 两类制品均通过 Twine；wheel 与 sdist 的全部运行时 Python 文件一致。从 sdist 全新构建的 wheel 也通过隔离 starter、治理、已安装一致性和 parity。缺失运行时文件在执行前拒绝，此负例已接入发布工作流。 |
| 构建环境 | 有界结果 | 使用现有 Python 3.14、setuptools 83.0.0、packaging 26.2 构建，安装/运行验证使用 Windows Python 3.12.8。原 setuptools 下限不支持 SPDX 许可证字符串；现明确仅构建依赖 setuptools >=77.0.3、packaging >=24.2，运行时依赖仍为空。不代表已验证最低构建工具版本或 Python 3.11 运行时。 |
| 升级/分发 | 待完成 | 可观察 PyPI `0.14.0` 元数据，但本机 pip/curl 制品抓取超时。不宣称已安装发布基线或完成 `0.14.0` -> 候选升级。不改源码的 starter 仅在候选上通过。本次尚未在托管 CI 运行新增发布检查。 |

| 本地候选制品 | SHA-256 |
| --- | --- |
| 直接构建 wheel `praxo_core-0.15.0-py3-none-any.whl` | `6eb53054b16de3060162ec06060d4f18fa3cfa8ab238810db26f05b7eaf89c57` |
| 源码分发包 `praxo_core-0.15.0.tar.gz` | `87c250a148abf2bbe514829d161325d09f3757f349398e05bdac09988b1babe6` |
| 从该源码分发包重建的 wheel | `c07dee13c44e822ed4796a7aa3d6967ded1dc8e1f3abf79790cb88349836a52a` |

这些是 README 和 smoke 更新后的最终本地构建，不是早期中间摘要，也不构成字节级可重现
构建声明。完整 1.0 验收仍需稳定 API/legacy 保留审查、发布版到候选的迁移、声明运行时/
平台证据和实际取得的发布制品验收。本次不晋级版本、支持范围、成熟度或历史矩阵。

## TypeScript 0.15.1 页面补丁后续检查（2026-12-08） {#typescript-candidate-review-2026-12-08}

候选源码为 `0.15.1`，是在已发布 `0.15.0` 之后准备的文档补丁。契约为 `0.3.0`。
npm README 现以安装和五分钟 Quickstart 开头，压缩 adapter 区块，并将社区链接移到页尾；
新增 AI 治理与具身智能发现关键词。不宣称导出 TypeScript API 变化。

| 范围 | 结果 | 证据与剩余限制 |
| --- | --- | --- |
| 源码契约/API | 本地范围通过 | 构建、一致性/parity、API 符号与签名快照通过。原生套件运行 140 项，139 通过，一项不支持的审批后 hook seam 跳过，无失败。导出符号集与 `0.15.0`、`0.13.2` 相同；签名比较仅 API/SPEC/SDK 版本元数据不同。 |
| 已安装治理 | 已测范围通过 | 打包 tarball 在 checkout 外隔离消费者中安装。smoke 检查准确 SDK/分发版本、MIT 元数据和许可证、受治理构造、缺 Policy/Scope 拒绝、显式 None、实际工具授权、允许效果与拒绝零效果。 |
| 基线升级 | starter 通过 | 已发布 `0.15.0` tarball SHA-256 为 `4df3f16f35a8ee1200827797596f487460f848855f232d4e20dc87dbbac30d89`，候选 `0.15.1` SHA-256 为 `a119ac06b95c9c65e6c15e98944c2f26702140f0a458d48304f8fee1b9a7a904`；两者均运行同一 starter 的 allow 与 deny 检查。先前 `0.13.2` -> `0.15.0` 基线证据单独保留。 |
| 运行时/发布 | 候选运行时通过；发布待完成 | `typescript-source-runtime` 矩阵覆盖 Ubuntu、Windows、macOS 的 Node 20/22 候选源码构建、API、一致性和原生测试；0.15.0 运行 `48046625414` 通过，0.15.1 重跑记录在其 PR。本地 Windows Node 22.13.0 和 Node 24.18.0 通过完整套件。 |

已从 npm 实际抓取 `0.15.0`，并在 checkout 外安装其准确 tarball；不改源码的
`0.13.2` -> `0.15.0` 升级通过。`0.15.1` 页面补丁尚未发布。1.0 审查仍是后续步骤；
错误/截止时间/原生 cause 范围和最终发布验收仍未完成。本次不宣称支持范围、
成熟度或 1.0 批准。

## C# 候选后续检查（2026-12-08） {#csharp-candidate-review-2026-12-08}

本地工作树检查基于 PR #207 后的 `9f77b969`。源码为 `0.15.1`、契约为 `0.3.0`；
不代表验证了不可变 `csharp/v0.15.1` 标签或已发布 NuGet `0.15.1` 制品。

| 范围 | 结果 | 证据与剩余限制 |
| --- | --- | --- |
| 源码契约/API | 本地范围通过 | Release 构建、一致性向量、API 快照、172 项原生测试、治理候选检查（四项通过、一项不支持的审批后 hook seam）和错误分类通过。README 原先错误声明 `SPEC_VERSION` `0.2.0`；现已区分当前源码 `0.3.0` 与已发布 `0.14.0`，并记录治理默认值迁移。 |
| 候选制品 | 本地范围通过 | `Praxo.Core.0.15.1.nupkg`，SHA-256 为 `98d90d6c455561b69e0902834cc7c5b9d9523a64a58f217fbbf13a818f20dd39`；包含所需 nuspec、DLL、README、registry 与发现文件，并声明 Praxo.Core 身份、准确版本和 MIT expression。隔离消费者只从本地包源安装，验证受治理 allow/deny、缺 Policy/Scope 拒绝、显式 None 零工具、拒绝零效果和准确 informational version。移除 DLL 会在 dotnet 运行前被拒绝。 |
| 基线迁移 | 待完成 | 已发布 `0.14.0` starter 使用 `AllowedTools`，在不增加 `Scope` 或 `AgentOptions.Legacy` 时与受治理 `0.15.1` 源码不兼容。本地基线包下载超时，因此不宣称不改源码升级；迁移说明已记录所需变更。 |
| 运行时/发布 | 本地之外待完成 | Windows .NET 8.0.428；不代表其他平台、托管 Provider 或生产证据。发布工作流现使用隔离 nupkg 消费者，但新增预检尚未在托管 CI 运行。 |

候选制品在 README 与迁移说明更新后重建；更早的本地 nupkg 摘要已被替代。完整 1.0
验收仍需稳定 API/legacy 保留审查、发布基线迁移运行、声明运行时/平台证据和实际取得的
发布制品验收。本次不改变 SDK 版本、支持范围或成熟度。
## Rust 候选后续检查（2026-12-08） {#rust-candidate-review-2026-12-08}

本地工作树检查基于 Rust 就绪分支的 `9f77b969`。源码为 `0.15.0`、契约为 `0.3.0`；
该本地 crate 不代表验证了不可变 `rust/v0.15.0` 标签或已发布 crates.io `0.15.0` 包。
crates.io 仍发布 `0.14.1`。

| 范围 | 结果 | 证据与剩余限制 |
| --- | --- | --- |
| 源码契约/API | 本地范围通过 | `cargo test --locked` 与 `cargo test --locked --features http-ureq` 通过；conformance 二进制报告全部 spec 向量通过，API 快照/parity 检查通过。首次快照检查与另一 Cargo 进程重叠并遇到文件锁，单独重跑通过。README 现已区分源码 `0.15.0` / `SPEC_VERSION` `0.3.0` 与已发布 `0.14.1` / `0.2.0`。 |
| 已安装治理 | 已测范围通过 | 打包 crate 在 checkout 外解包，由隔离消费者作为 path 依赖使用。检查准确 SDK 与 `SPEC_VERSION`、MIT 元数据和许可证、受治理构造、缺 Policy/Scope 拒绝、显式 None scope 且模型看不到工具、允许效果，以及 deny 后零效果。缺少必需文件会在 Cargo 运行前拒绝；这是本地制品，不是 registry 安装。 |
| 基线升级 | starter 通过 | `praxo-core-0.14.1.crate` SHA-256 为 `521b2663cb77a1dbca3ef6e52633fc588422a4d3814ee5fcd8c2242e7d721788`，候选 SHA-256 为 `0562f5d1509308a16e1bfe9a42e2cfc0414c31a370c617d72439032a5c6237da`；两者均运行同一 starter 的 allow 与 deny 检查。只覆盖显式 `allowed_tools` 加 policy 用法，不代表全部 API 兼容或有意默认值迁移。 |
| 运行时/发布 | 本地之外待完成 | Windows 上 rustc/cargo 1.96.0；不代表声明的 Rust 1.80 最低版本、已记录的 Ubuntu-only CI 矩阵、其他平台或生产证据。新增打包 crate 预检本次未在托管 CI 运行。 |

完整 1.0 验收仍需稳定 API/legacy 保留审查、更广的已发布版本到候选版本迁移审查、
声明最低运行时/平台证据和实际取得的发布制品验收。本次不改变 SDK 版本、支持范围或成熟度。

## Go v2 维护候选后续检查（2026-12-08） {#go-v2-candidate-review-2026-12-08}

本地工作树检查基于 `9fc953e9`。源码为 `2.15.0`、契约为 `0.3.0`；Go 仍使用 `v2`
模块线，不是 1.0 候选。注册表基线仍为 `v2.14.0`，其契约为 `0.2.0`。

| 范围 | 结果 | 证据与剩余限制 |
| --- | --- | --- |
| 源码契约/API | 本地范围通过 | README 现记录源码 `2.15.0` / `SPEC_VERSION` `0.3.0`、已发布 `v2.14.0` 及已发布安装 pin，替换过时的 `2.11.3` / `0.2.0` 声明。Go 测试通过所有已列包；被忽略的本地 `build/` 目录含非 Go probe 文件，会阻断无限定的 `./...` 扫描，因此核心包树单独检查。核心包树的 `go vet`、`go build` 通过，API 快照匹配 `2.15.0`。 |
| 候选包 | 已测范围通过 | 从源码暂存模块 ZIP，在 checkout 外通过模板代理消费：core `v2.15.0`，workspace 与 KELIVELA adapter `v0.1.0`。消费者无 `replace`；sandbox 授权 allow/deny 和治理检查（缺 Policy、空 Scope、最终参数再授权）通过，缺失运行时文件被拒绝。不是 registry 安装或已发布标签。 |
| 基线迁移 | 已发布 starter 通过 | 已发布 `v2.14.0` 消费者与同一消费者 `v2.5.0` -> `v2.14.0` 升级在本地通过，无模块 `replace`，治理负向检查通过。候选未发布，因此不宣称不改源码的 `v2.14.0` -> `v2.15.0` 升级。 |
| 运行时/发布 | 本地之外待完成 | Windows 本地 Go 1.25.0；CI 与发布工作流使用 Go 1.26.11，并保留既有平台矩阵。这不构成新候选在其他平台或 registry 验收的证据。 |

本次不将 Go 提升到 1.0，也不改变模块版本、标签或 registry 元数据。已发布
`v2.14.0` 仍为安装基线。

## R 候选后续检查（2026-12-08） {#r-candidate-review-2026-12-08}

本地工作树检查基于当前 main。源码为 `0.16.0`、契约为 `0.3.0`；r-universe
安装仍为 `0.14.0`。README 与 PUBLISHING 仍把源码写成 `0.2.0` / `0.11.0`；
现已区分源码与发布版本。本次不宣称 1.0 批准。

| 范围 | 结果 | 证据与剩余限制 |
| --- | --- | --- |
| 源码契约/API | 本地范围通过 | `Rscript language/r/conformance/run.R` 报告全部 spec 向量通过；`tests/run_tests.R` 与执行契约测试通过。治理候选运行器报告四项通过、一项不支持的 seam 跳过。API 快照匹配 `api/0.16.0.txt`。本地运行时为 Windows R 4.6.1。 |
| 包制品 | 本地范围通过 | `R CMD build language/r` 生成 `praxocore_0.16.0.tar.gz`，SHA-256 为 `7d34fdedea019d6b55d0520be0b0242d2450e54220ea8167ab6076f1a0c21c61`。`R CMD check --no-manual --no-build-vignettes` 以 `Status: OK` 完成；包测试运行了 `governance_candidate.R`、`package_consumer.R` 与 `run_tests.R`。CRAN 索引警告来自网络不可达。 |
| 发布基线 | 待完成 | r-universe 当前发布 `0.14.0`；本次未记录实际抓取 `0.14.0` tarball，也未运行不改源码的 `0.14.0` -> `0.16.0` 消费者安装。 |
| 运行时/发布 | 本地之外待完成 | 仅 Windows 本地 R 4.6.1。发布工作流构建并检查源码包，但本次没有单独的隔离 registry 消费者或 r-universe 已发布制品验收。 |

R 源码升至 `0.16.0`，发布准备期间 r-universe 仍为 `0.14.0`。本次不改变版本、registry 或成熟度；
完整验收仍需已发布基线抓取、更广平台证据和 STAB 审查。

## 门槛状态

本节是上述历史基线与带日期跟进的评估，不是当前版本的 STAB 验收矩阵。
较新的源码标签和注册表更新不会刷新这些门槛结果。

`pass` 表示在所述范围内有证据支持；`partial` 表示已有部分证据但仍缺明确条件；
`pending` 表示尚未作出验收决定。

| SDK | 01 契约 | 02 治理 | 03 错误 | 04 生命周期 | 05 API | 06 运行时 | 07 产物 | 08 交付 | 09 维护 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Go | pending | partial | partial | partial | partial | partial | pending | partial | pass |
| Python | pending | partial | partial | partial | partial | partial | partial | partial | pass |
| TypeScript | pending | partial | partial | partial | partial | partial | partial | partial | pass |
| Rust | pending | partial | partial | partial | partial | partial | partial | partial | pass |
| C# | pending | partial | partial | partial | partial | partial | partial | partial | pass |
| Java | pending | partial | partial | partial | partial | partial | partial | partial | pass |

局部治理/生命周期测试、分类器与快照一致不等于完整门槛验收。原生原因/脱敏覆盖、
上一版本 API 兼容审查、候选源码最低运行时/平台证据仍需逐项关联。下方矩阵包含
已发布包消费者，不能自动作为候选源码运行时通过证据。

历史基线中的 STAB-01 当时尚未激活新发布到规范的绑定。STAB-08 仍为 partial，因为已发布 Java jar
早于 LICENSE 修复，且尚未复核 registry 渲染页面。STAB-09 在组织级别通过：`MAINTAINERS.md` 将 AxisVela 指定为维护责任方，支持范围与迁移策略均已记录。

## STAB-06 运行时矩阵

以下 CI 系统在记录的修订上通过。

| SDK | 系统 | 运行时版本 | 状态 |
| --- | --- | --- | --- |
| Go | Ubuntu、Windows、macOS | Go 1.26.11 | pass |
| Python | Ubuntu、Windows、macOS | Python 3.11、3.12 | pass |
| TypeScript | Ubuntu、Windows、macOS | Node 20、22 | pass |
| Java | Ubuntu、Windows、macOS | Java 21；Ubuntu 另有 23 | pass |
| Rust | Ubuntu | stable | partial |
| C# | Ubuntu | .NET 8.0.x | partial |

Rust 与 C# 当前未在本仓库声明更广的 CI 运行时矩阵。

## STAB-07 打包消费者

以下本地候选产物在开发过程中构建，安装或解包到 checkout 之外，并从临时消费者运行。
每次运行覆盖：受治理构造、legacy 执行、缺 Policy 拒绝、named scope 下允许工具执行，
以及 deny 后工具不被调用。

| SDK | 产物 | SHA-256 |
| --- | --- | --- |
| C# | `Praxo.Core.0.14.0.nupkg` | `78AAC59D33025DF034A54C6948D8D1CBB515A38436DDC4009CDAFA62104B1DF1` |
| Python | `praxo_core-0.14.0-py3-none-any.whl` | `1914CF245F5F7051B128D0849C2E33DB1AE2B7D53E4F3E9B623A1768ADBC2565` |
| Java | `praxo-core-0.14.0.jar` | `C5F5454DA5379ED62A8150C2AA99FDCEBFEB1AE0DA0C9A3B70DEBD607166A4A1` |
| TypeScript | `axisvela-praxo-core-0.13.2.tgz` | `D0618F30B0DB8062347B783C843FE50F31B411660426F91B8B189F20E3F08EE8` |
| Rust | `praxo-core-0.14.1.crate` | `521B2663CB77A1DBCA3EF6E52633FC588422A4D3814EE5FCD8C2242E7D721788` |

并非每个产物都记录了构建 revision，不能将其哈希归属于上方 CI revision。这些产物
沿用现有版本标签，但不是同名同版本的已发布不可变包，不得覆盖已发布包。
Rust 使用解包后的 crate 作为 path 依赖，不是 registry 安装。Go、Java、Python 与
TypeScript 的已发布消费者任务在 CI 中通过。候选产物的首次运行与 registry 安装场景仍待完成。

## STAB-08 交付审计

六个 Core SDK 的版本字段、包内容、安装文档与许可证声明在本地一致。Go、Python、
TypeScript、Java、C# 与 Rust 产物包含许可证条款或等效包元数据，以及 README/registry
文档。Java jar 现已包含 `LICENSE`。

2026-12-05 registry 审计：

- Go proxy `v2.14.0`：标签 `v2.14.0`，origin `ce4c6db193d8931aaed238348e053ac8ada1b28b`。
- PyPI `0.14.0`：`License-Expression: MIT`；wheel SHA-256
  `7f90dc292b8fb51cb6c853501eaf562251fc718bfede47d2e5fa16dfa943a71c`。
  wheel 与 sdist 均带有 GitHub 工作流 `release-python.yml` 生成的 PEP 740 attestation，
  且 attested SHA-256 摘要与已发布文件一致。
- npm `0.13.2`：MIT，带 provenance attestation 与 integrity。
- crates.io `0.14.1`：MIT，checksum `ad3c81a8143dd6ccb2ade481f8062ad0c0414bbd4f41d22bb8a16584b0479dd6`，
  带 trusted-publishing 数据。
- NuGet `0.14.0`：MIT expression，README，仓库提交 `a8aa0de468288120279496fdf2ded6fbe09b94b5`。
- Maven Central `0.14.0`：MIT，标签 `java/v0.14.0`；已发布 jar 早于本地 `LICENSE` 打包修复。

该修订的标签、清单、发布说明、语言矩阵、支持页面、适配器状态与镜像同步检查均通过。
该门槛保持 partial，直到下一次发布包含 LICENSE 修复，并完成渲染页面复审。

## STAB-09 维护

- 支持范围：[语言实现支持](../../languages/support.md) 与
  [兼容性策略](../status/compatibility-policy.md)。
- 迁移策略：[执行契约演进](../../reference/contract-evolution.md)、
  [v2 迁移](../release/migration-v2.md) 与
  [受治理默认值迁移](../release/migration-governance.md)。
- 安全报告与范围：仓库根目录 `SECURITY.md`。
- 具名维护责任：仓库根目录 `MAINTAINERS.md` 指定 AxisVela。发布时可按 SDK 追加维护者。

## 限制

本页仅汇总证据，不承诺生产就绪、独立安全验证、registry 可用性，或与下一版规范的兼容性。
证据级别见[测试与证据分类](test-and-evidence-taxonomy.md)。
