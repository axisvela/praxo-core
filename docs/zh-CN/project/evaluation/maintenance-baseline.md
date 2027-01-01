# 当前维护基线证据

**状态：** 特定版本的维护与 STAB 证据记录（记录于 2026-12-24 至 2026-12-30）；本页记录指定版本的维护与 STAB 证据，不是 `1.0.0` 发布或生产认证。
活动契约为 `0.5.0`（于 2026-12-30 激活，见 [0.5.0](../../reference/contract-0-5.md)）；`0.4.0`、`0.3.0` 与 `0.2.0` 作为 `supported` 指向冻结快照。
历史 2026-12-24 运行基于 `00812fc5d` 工作区加状态、规范与测试驱动变更，不是新不可变标签的验证。
2026-12-27 新增的源码检查使用工作树 `6dcc4bef7`，并先核对所选运行时源码路径与
2026-12-27 当时的源码标签（`go/v2.25.0`、`python/v0.27.0`、`typescript/v0.27.0`、`java/v0.27.0`）
一致；仍是限定 revision 和版本范围的维护者证据，不是对当前 `0.28.0` / Go `2.26.0` 标签、新不可变标签 CI 或新 STAB 批准的验证。

**绑定核对：2026-12-30。** 当前清单共 153 个 `(language, releaseTag)` 对：
12 个绑定 `0.2.0`、31 个绑定 `0.3.0`、13 个条目绑定 `0.4.0`（COBOL 与 12 个
Bridge/Sample 快照）、30 个 Core 条目绑定 `0.5.0`，另有 67 个保留的历史 `0.4.0` Core 绑定。
12 个 Bridge/Sample 快照标签、COBOL、此前 Core 标签及 C 补丁标签 `c/v0.30.1` 存在于 origin；
全部 30 个当前 Core 源码标签（含 C#、Dart、Elixir、Lua、Perl 与 R 补丁标签）均已推送；
Objective-C CocoaPods 补丁 `objc/v0.22.1` 也已推送。本次元数据/标签核对不刷新下述历史运行或 STAB 结果。

## 当前源码检查（2026-12-27）

工作树 revision `6dcc4bef7`；`language/go/{pkg,internal,contract04}`、
`language/python/praxo`、`language/typescript/src` 与 `language/java/src/main`
在 2026-12-27 核对时相对其 2026-12-27 源码标签没有运行时源码差异（当时唯一差异是 `language/go/contract04/README.md`）。
本机 Windows 工具链：Go `go1.23.4`、Python `3.14.6`、Node `24.18.0`、
JDK `25.0.5`（Java 编译目标 21）。

| 实现 | 命令 | 结果 | 限制 |
| --- | --- | --- | --- |
| Go | `GOWORK=off go test ./...`；`GOWORK=off go vet ./...`；`GOWORK=off go build ./...` | 全量测试通过；vet/build 通过 | 2026-12-27 核对时源码/tag 运行时路径一致；示例/文档可能与 tag 不同；不是不可变标签 CI；本次未重跑 race/fuzz |
| Python | `python -m unittest discover -s tests -q`；`python conformance/run.py`；`python api-snapshot.py --check`；`python api-signatures.py --check` | 300 项测试 OK，6 项跳过；conformance/API 快照为最新 | 跳过项为既有的可选 KELIVELA 依赖与 Go 专有治理 seam；仅本地 Windows 行为 |
| TypeScript | `npm test`；`npm run build`；`npm run api:check`；`npm run conformance` | 275 项测试：274 通过、1 跳过；build、API 快照与 conformance 通过 | 既有 Go 专有治理 seam 跳过；仅本地 Windows 行为 |
| Java | 离线 `mvn -q -o -DskipTests test-compile`（stdin 重定向 NUL） | 编译通过 | 离线编译通过；特定 JVM launcher / Spring-Mockito 测试在本地 Windows 挂起，需使用已记录的 launcher workaround（如已记录的 `jdiagtest.exe` 启动器）；本地 `service-desk` 8/8 测试和 CI Java 21 测试套件有通过记录；本行本身是编译证据，不是新的 Java 21 运行时或 Maven Central 载荷验收 |

这些检查只刷新其记录的 2026-12-27 revision 的回归证据，既不授予也不撤销 STAB 门槛：
STAB 状态按版本限定在下方 STAB-01 至 STAB-09 表中——Python `0.27.0` 与 TypeScript
`0.27.0` 于 2026-12-27 通过评审，当时 Go `v2` 维护范围通过，Java STAB-07/08 仍为 `pending`。

## 发布包升级

各驱动创建隔离消费者、解析指定发布版、检查 allow/deny，并保持升级前后消费者源码字节
不变。Go 不使用模块替换；Python 与 TypeScript 不导入工作区运行时源码。
这些是维护者消费者，不是独立采用。

| 框架实现 | 版本 | 命令；`PRAXO_UPGRADE_BASELINE` 设为旧版本 | 结果 |
| --- | --- | --- | --- |
| Go | `v2.22.0` -> `v2.23.0` | `python -m unittest scripts.consumers.go.test_go_upgrade -v` | 通过；allow/deny、治理负向、依赖图、vet/build/run |
| Python | `0.24.0` -> `0.25.0` | `python -m unittest scripts.consumers.python.test_python_upgrade -v` | 通过；发布 wheel 安装、allow/deny、兼容与治理检查 |
| TypeScript | `0.24.0` -> `0.25.0` | `python -m unittest scripts.consumers.typescript.test_typescript_upgrade -v` | 通过；npm 安装、依赖身份、allow/deny 与治理检查 |
| Java | `0.19.0` -> `0.20.0` | `python -m unittest scripts.consumers.java.test_java_upgrade -v` | 通过；Maven 制品、不改 starter 源码、allow/deny 与治理检查 |

Windows 工具链：Go `1.23.4` bootstrap 在 `GOTOOLCHAIN=auto` 下自动选择 `1.25.0`；
Python `3.14.6`、Node `24.18.0`、JDK `25.0.5`、Maven `3.9.10`。
Java 编译目标为 21，不是 Java 21 运行时测试。本次不推断最低版本及其他平台验收。
基线覆盖参数只接受精确发布版本；省略参数保留已有历史基线。

### 当前发布包升级（2026-12-27）

每次运行使用隔离消费者、精确的上一已发布版本、无源码/工作区替换，并使用注册表中的当前发布版本。

| 实现 | 版本 | 命令 | 结果 |
| --- | --- | --- | --- |
| Go | `v2.24.0` -> `v2.25.0`（新模块路径） | `PRAXO_UPGRADE_BASELINE=v2.24.0 python -m unittest scripts.consumers.go.test_go_upgrade -v` | 通过；不变消费者、无替换、治理检查通过。修复 `consumer-go/main_test.go` 与 `go.sum` 的陈旧 `v2.24.0` pin 到 `v2.25.0`；`check_consumer_pins` 现静态检查两者 |
| Python | `0.26.0` -> `0.27.0` | `PRAXO_UPGRADE_BASELINE=0.26.0 python -m unittest scripts.consumers.python.test_python_upgrade -v` | 通过；发布 wheel 安装、allow/deny、兼容与治理检查 |
| TypeScript | `0.26.0` -> `0.27.0` | `PRAXO_UPGRADE_BASELINE=0.26.0 python -m unittest scripts.consumers.typescript.test_typescript_upgrade -v` | 通过；npm 安装、依赖身份、allow/deny 与治理检查 |
| Java | Maven Central `0.20.0` -> 发布窗口选定的稳定 Java 源码版本（最低 `0.28.0` 或其后已评审候选版本；目标窗口为 2027 年初） | 未对新 Central 版本重跑；保留历史 `0.19.0` -> `0.20.0` 证据 | 早先的 `0.27.0` Central pin 已被 `java/v0.28.0` 取代；Maven Central 分发依据负责人决定保持 `0.20.0`，确切目标版本在发布窗口选定（验收基线：从 Central `0.20.0` 升级到该确切发布版本并复验 STAB-07/08 检索载荷） |

这些是指定版本对的维护者消费者检查，不是独立采用或通用升级保证。

**历史激活前候选背景（2026-12-24，Historical pre-activation candidate context）：**

在 2026-12-24 的激活前检查点（基于 `00812fc5d` 的未提交工作区，当时 `SPEC_VERSION` 仍为
`0.3.0`，`0.4.0` 仍是提案），源码检查还通过了 Go `internal/spec`、Python/TypeScript/Java
一致性与 parity，以及共享治理提案测试。Go 执行声明的 hook seam；Python、TypeScript、Java 显式跳过
不支持的 Go 专有 seam，不跳过共同审批完整性向量。这些是当天的活动 `0.3.0` 与提案检查，
不是 `0.4.0` 激活；`0.4.0` 随后在 2026-12-24 当天随 `2.24.0` 激活。

在该激活前检查点，内部 Go 候选另有配置/委派共享场景回放、有界资源所有权测试，以及连接 stdio/HTTP
fake server 的隔离真实 transport MCP 测试；Python 私有候选也原生通过了 17 条委派轨迹
与八项配置场景，跨实现本地三向比对报告 `matched`。参见[候选证据](../../reference/contract-0-4.md)。
这些是历史激活前源码检查，不是新发布 Go 载荷，也不新增已完成的 STAB 门槛；
上文发行版升级证据仍按版本限定。

## 本地全运行时旧契约回归

2026-12-24 在未提交工作区（`00812fc5d` 加变更）执行：`SPEC_VERSION` 仍为 `0.3.0`，
`implementation-bindings.json` 无未提交修改：31 项绑定 `0.3.0`、12 项绑定 `0.2.0`、
0 项绑定 `0.4.0`。`spec/vectors`、`spec/wire`、`spec/execution`、`spec/vectors-0.2.0`
与 `spec/wire-0.2.0` 相对 HEAD 的 `git diff` 为空。
Python 与 TypeScript `select_vectors` 拒绝 `proposed` 契约，`check_implementation_bindings`
拒绝向 `proposed` 版本的发行绑定；`check_contract_versions` 现也拒绝 `active` 或 `supported`
条目把 `vectors`/`wire` 指向 `spec/release-records/`，并附测试。

**31 个 `0.3.0` 发行绑定中有 30 个通过本地原生一致性与 API/自测**：
C（`ctest` 39/39 及 API 快照）、C#（conformance `--check-api`、conformance 与测试程序）、
C++（`ctest` 与 API 快照）、COBOL、D、Dart、Delphi、Elixir、Erlang、Fortran
（含 11/11 组共 63 个向量及 API 快照）、Go（`internal/spec` 与 `pkg/...`）、Haskell、
Java（离线 Maven 编译、API 快照/签名、`conformance.Run`，用 `jdiagtest.exe`）、
Julia（`--compile=min` 一致性、API 快照与 `runtests.jl`）、Lua、Nim（本地编译并执行，
输出 `all spec vectors passed`）、OCaml（MSVC+DkML `run-tests.py` 与 API 快照）、
Objective-C（MSYS2 clang，1367 项检查 0 失败）、Octave、PHP、Perl、
PowerShell（`pwsh` 7.7.1 运行 `run.ps1`）、Python（一致性、parity、API 快照/签名、295 项单测）、
R、Ruby、Rust（离线 `cargo test`、一致性程序与 API 快照）、
Swift（`run-windows-contract-tests.ps1` 真实 Windows XCTest 运行器与 API 快照）、
TypeScript（build、一致性、API 检查与五个测试文件）、V 与 Zig。

- **MATLAB 原生未运行**：本机未安装 MATLAB；Octave 通过了共享 `matlab-octave-core` 测试，
  不作为 MATLAB 原生验证声明。
- Swift 验证使用仓库自带的定向 Windows XCTest 脚本，不是 macOS `swift test` 或完整
  SwiftPM 构建。上述均为本机 Windows 源码运行，不是跨平台制品验收。

**12 个 `0.2.0` 绑定中有 7 个本地通过**：Lisp（SBCL 桥测试，经 Go `praxo-bridge` 报告
`specVersion=0.2.0`）、TCL 与 Prolog 桥、Shell（`praxo-bridge.sh` 调用 Go `praxo-bridge`）、
JavaScript（`node examples/sample.mjs`）、F# 与 Visual Basic（.NET sample）。
其余 **5 个未执行**：Kotlin、Scala、Groovy、Clojure 和 OpenCL。其 README 声明它们是消费
Java Core 或 C Core 的 sample，而非独立契约实现；Java Core 与 C Core 一致性上文已通过，
但本机未安装对应 sample 编译器（`kotlinc`、`scalac`、`groovyc`、`clojure`）及 OpenCL 头文件/库。

首轮并行批量有 12 个套件失败，逐一排查均为本机执行条件而非契约断言失败：
.NET 并发写 `Praxo.Core.dll`/`obj/`、C/C++ 单线程编译全部示例超过 300s、
Windows 相对可执行路径按父进程 cwd 解析、Windows PowerShell 5.1 不满足要求的 `pwsh` 7.4、
Fortran 编译 RE2 桥时 PATH 缺 `cmake`、OCaml 的 `cmd` 引号与 MSVC 环境 `Path` 大小写覆盖。
串行执行 .NET 构建、改用绝对可执行路径并补齐环境后，12 个重跑全部完整通过。

上述历史回归本身并不等于完成 `0.4.0` 激活隔离。此后在 `0.4.0` 激活变更中，
已将 `0.3.0` 冻结到 `vectors-0.3.0`、`wire-0.3.0`、`execution-0.3.0`，将 `spec/SPEC_VERSION`
更新为 `0.4.0`，并完成错误映射审阅、`runnerInventories`（历史 pre-activation 快照记录 47 个
`(language, releaseTag)` 对；后续扩展快照记录 53 与 62 对，早于上文当前 153 对清单）、
追加式新源码 tag 的 `0.4.0` 发行绑定
（既有绑定全部不变）、迁移评审以及声明范围内的原生/制品验收
（`spec/release-records/0.4.0/contract.json` 的 `activation` 门槛均已 `complete`）。契约激活不同于
框架/SDK `1.0` 就绪决策；后者按实现、按版本独立评审，结果记录在下方按版本划定的
STAB-01 至 STAB-09 表中，契约激活既不授予也不撤销这些 STAB 结果。

## STAB-01 至 STAB-09

**就绪评审：2026-12-27（历史记录，版本限定于 `0.27.0`）。** 在该有日期的评审中，Python `0.27.0` 与 TypeScript `0.27.0` 在声明的 `0.4.0`
范围内通过 STAB-01 至 STAB-09，被记录为已具备单独 `1.0` 发布决策条件；该次评审不提升版本号、
未发布包（未发布 `1.0.0`），也不创建响应时间 SLA。Go 保持 `v2` 线，不新设 `1.0`；其在该 revision 的维护范围证据通过。
Java `0.27.0` 源码范围通过 STAB-01 至 STAB-06 与 STAB-09；制品与交付门槛（STAB-07/08）保持
`pending`，因为 Maven Central 仍为 `0.20.0`，且当时 `0.27.0` Central 分发延后（该 `0.27.0` pin 此后已被 `java/v0.28.0` 取代）。
历史矩阵不改写。

维护者接受（2026-12-27 记录）：`MAINTAINERS.md` 指定 AxisVela 为维护所有者；2026-12-27 项目负责人方向选择
Python 与 TypeScript `0.27.0` 进行 `1.0` 就绪评审，Go 保持 `v2` 线，Java Maven Central 分发延后。
这代表接受选定版本范围用于该次按版本划定的就绪评审，不代表生产认证、发布 `1.0.0` 或响应时间 SLA。

**1.0 基线决定（2026-12-30，负责人裁决）：**

Python `0.27.0` / TypeScript `0.27.0` 的 2026-12-27 STAB 全过保留为该版本的历史“ready for a separate 1.0 release decision”评审记录，未发布 `1.0.0`。当前 `0.28.0` **不是已批准的 `1.0` 候选版本**：它在 `0.27.0` 评审后加入了只读执行关联和策略/委派生命周期收紧，而项目紧接着将激活契约 `0.5.0`（Execution Correlation Profile）、引入跨进程传播并移除旧 `SubagentManager`，收敛到统一受治理委派引擎；若现在发 `1.0.0`，紧接着的公开 API 移除会立即迫使 `2.0.0` 破坏升级。因此正式决定：**下一次 `1.0` 就绪评审放在 `0.5.0` 与统一委派引擎落地后的稳定 API 基线上**，对各实现独立评审；当前 `0.28.0` 只按维护基线做回归与已发布包消费者核验。`0.28.0` 的 STAB 表不可直接从 `0.27.0` 继承；下表各列保持版本限定标签（`Python 0.27.0`、`TypeScript 0.27.0`、`Java 0.27.0 source scope` 与 `Go v2 maintenance scope`）。

**Java early-2027 Maven Central 裁决（2026-12-30）：** 固定的 `0.20.0 -> 0.27.0` pin 已被 `java/v0.28.0` 取代。2027 年初 Maven Central 发布目标是**发布窗口选定的 Java 稳定源码版本（最低 `0.28.0` 或其后已评审候选版本）**。验收基线统一为从 Maven Central `0.20.0` 升级到该确切发布版本并复验 STAB-07/08 检索载荷。在检索到 Central 不可变新版本载荷并验证前，STAB-07/08 保持 `pending`。

按版本划定的 STAB 列（2026-12-27 评审证据；**不可**被 `0.28.0` 直接继承）：

| 门槛 | Go v2 maintenance scope | Python 0.27.0 | TypeScript 0.27.0 | Java 0.27.0 source scope | 证据与剩余限制 |
| --- | --- | --- | --- | --- | --- |
| STAB-01 契约/范围 | pass | pass | pass | pass | 源码绑定 `SPEC_VERSION` `0.4.0`、11 组向量及声明的公开配置/MCP 与委派范围；限制见语言矩阵/支持页。Java 源码标签为 `java/v0.27.0`，注册表分发单独记录 |
| STAB-02 治理 | pass | pass | pass | pass | 真实 Agent 路径上的 `0.4.0` 共同向量、显式 Policy/scope、显式 None 范围与审批完整性负向在当前源码套件及隔离制品中通过（Python wheel、TypeScript tarball、Go 模块 zip、Java CI 自测） |
| STAB-03 错误 | pass | pass | pass | pass | 错误分类与安全默认套件覆盖原生 cause、deadline/取消映射、Policy 失败关闭与披露边界；当前源码全量套件通过（Go 全量、Python 300/6 skipped、TypeScript 275/1 skipped、Java CI 自测） |
| STAB-04 生命周期 | pass | pass | pass | pass | 流式中间件、最终调用/历史一致性、批量失败、取消、终态排序与清理套件在当前源码与 owner CI 通过 |
| STAB-05 API | pass | pass | pass | pass | `0.26.0 -> 0.27.0` 主 API 快照仅版本头变化；独立公开 `contract04` 快照为最新；Go `2.24.0 -> 2.25.0` `pkg/...` 快照不变；Java `0.26.0 -> 0.27.0` 仅版本头变化；API 快照/签名检查通过 |
| STAB-06 运行时 | pass | pass | pass | pass | Python CI run `52120818085` 通过 Ubuntu/Windows/macOS Python 3.11/3.12；Java run `52120818191` 通过 Ubuntu/Windows/macOS Java 21 与 Ubuntu 23；Go run `52120818223` 通过 Ubuntu/Windows/macOS 及 race/fuzz/quality；TypeScript run `52120818039` 在 macOS Node 20 源码运行时出现一次 fixture 启动超时，已在测试中修复，修复后本地套件 274 通过/1 跳过，且当前运行的 Ubuntu/Windows 源码运行时与 macOS Node 20/22 consumer 任务通过。替代 macOS 源码运行时任务因 hosted runner 分配排队/取消（非测试失败），记录为外部 CI runner 限制而非代码失败 |
| STAB-07 制品 | pass | pass | pass | pending | Go 模块 zip omission/consumer 检查通过，已发布模块 `v2.24.0 -> v2.25.0` 升级通过；Python 候选 wheel 隔离/omission 检查通过，已发布 `0.26.0 -> 0.27.0` 升级通过；TypeScript npm tarball 治理检查通过，已发布 `0.26.0 -> 0.27.0` 升级通过；Java 新不可变 Maven Central 载荷（发布窗口选定版本，最低 `0.28.0`）待发布后方可抓取，在抓取并复验该载荷前 STAB-07 保持 `pending` |
| STAB-08 交付 | pass | pass | pass | pending | 所评审的 2026-12-27 源码 release workflow 通过（Go 模块/`go/v2.25.0`、Python `0.27.0` PyPI、TypeScript `0.27.0` npm）；PyPI 0.27.0 为 MIT 且无运行时依赖，wheel/sdist 哈希 `2777f8ff...`/`4505c78c...`；npm 0.27.0 为 MIT、Node `>=20`、shasum `176a0fe6...`；发布说明、pin、生成文档与许可证检查通过。Java Maven Central 仍为 `0.20.0`；`0.27.0` 目标 pin 已被 `java/v0.28.0` 取代，Central 交付目标为发布窗口选定版本（最低 `0.28.0` 或其后已评审候选版本） |
| STAB-09 维护 | pass | pass | pass | pass | `MAINTAINERS.md` 指定 AxisVela；支持范围与迁移政策已记录；2026-12-27 负责人方向接受 Python/TypeScript 就绪范围；Java 分发延后不改变维护所有权 |

STAB 状态按实现和版本独立记录。上述通过项属于具名的 2026-12-27 评审范围（`Python 0.27.0`、
`TypeScript 0.27.0`、STAB-01..06/09 的 `Java 0.27.0 source scope` 以及该 revision 的
`Go v2 maintenance scope`）。根据 2026-12-30 基线决定，`0.28.0` 不是已批准的 `1.0` 候选版本，
也不继承 Python/TypeScript `0.27.0` 的 STAB 通过结果；Go 保持 `v2.x.y` 线；Java 只有在从
Central `0.20.0` 升级到发布窗口选定的确切发布版本并复验 STAB-07/08 检索载荷通过后，才算完成
2027 年初 Central 步骤。

## Spring Boot 与候选 JAR

`scripts.consumers.java.test_java_service_desk_upgrade` 把真实 Spring Boot 服务台源码
复制到临时工程。已发布 `0.14.0` 与 `0.20.0` 均通过八项宿主/Provider 测试，
另加第九项精确运行时 JAR 身份检查；源码字节不变，每阶段执行 `clean test`。
Provider 使用 loopback stub，不是托管模型；不声明修复效果、SSO、真实工单或生产数据库。

另行构建的 Java `0.25.0` 最终候选 JAR 曾在工作区外通过
`scripts.release.java_artifact_consumer`，覆盖必需载荷、受治理构造、allow/deny，
以及对已发布 `0.20.0` 编译一次后的不改 starter 二进制升级。该 `0.25.0` 本地摘要为历史记录，
不作为 `0.26.0` 候选摘要改写。

| 制品 | SHA-256 |
| --- | --- |
| 已发布基线 `praxo-core-0.20.0.jar` | `84fa9942860acb8b44903904a2fa3536468df8d850b4faa99c609a748a6633bd` |
| 历史本地候选 `praxo-core-0.25.0.jar` | `9c6644d6b25051eb0524cc2833df91072714c47fdd56a75d2deb6aaf2e712c44` |

历史 `0.25.0` 候选另通过 `scripts.release.java_service_desk_candidate` 的九项 Spring Boot
宿主检查，使用隔离候选仓库与独立 Maven 缓存；运行时身份测试核对实际加载 JAR 的版本、
文件名及 SHA-256。既有缓存仅作为只读依赖来源，不是工作区源码回退。

当前 `java/v0.26.0` 源码候选的 GitHub Actions 运行 `51606184975`（`release-java`）已完成
`build` 作业，其中封存最终载荷步骤运行了 `java_artifact_consumer` 与
`java_service_desk_candidate`；由于 dispatch 使用 `target=build-only`，`publish` 作业被跳过。
Maven Central 仍发布 `0.20.0`；托管 Provider 验收及新发布不可变载荷复取仍待完成。

## 独立消费者

未运行。沿用 issues #30 至 #33 跟踪，使用
[消费者验证模板](../../guides/consumer-test-template.md)记录独立选择的任务、
精确安装制品、allow/deny、失败、协助，以及后续升级或持续使用。
不得把上述维护者临时工程计作外部消费者。
