# 当前维护基线证据

**状态：** 限定范围的维护者证据，2026-12-27；不是 STAB 批准或 `1.0`。
活动契约为 `0.4.0`（于 2026-12-24 激活，见 [0.4.0](../../reference/contract-0-4.md)）；`0.3.0` 作为 `supported` 指向冻结快照。
历史 2026-12-24 运行基于 `00812fc5d` 工作区加状态、规范与测试驱动变更，不是新不可变标签的验证。
2026-12-27 新增的当前源码检查使用工作树 `6dcc4bef7`，并先核对所选运行时源码路径与
当前源码标签（`go/v2.25.0`、`python/v0.27.0`、`typescript/v0.27.0`、`java/v0.27.0`）
一致；仍是限定 revision 的维护者证据，不是新不可变标签 CI 或 STAB 批准。

**绑定核对：2026-12-27。** 当前清单共 90 个 `(language, releaseTag)` 对：
12 个绑定 `0.2.0`、31 个绑定 `0.3.0`、43 个当前条目绑定 `0.4.0`
（31 个 Core 与 12 个 Bridge/Sample 快照），另有 4 个保留的历史 `0.4.0` Core 绑定。
31 个当前 Core 源码标签与 12 个 Bridge/Sample 快照标签均存在于 origin。
本次元数据/标签核对不刷新下述历史运行或 STAB 结果。

## 当前源码检查（2026-12-27）

工作树 revision `6dcc4bef7`；`language/go/{pkg,internal,contract04}`、
`language/python/praxo`、`language/typescript/src` 与 `language/java/src/main`
相对当前源码标签没有运行时源码差异（唯一差异是 `language/go/contract04/README.md`）。
本机 Windows 工具链：Go `go1.23.4`、Python `3.14.6`、Node `24.18.0`、
JDK `25.0.5`（Java 编译目标 21）。

| 实现 | 命令 | 结果 | 限制 |
| --- | --- | --- | --- |
| Go | `GOWORK=off go test ./...`；`GOWORK=off go vet ./...`；`GOWORK=off go build ./...` | 全量测试通过；vet/build 通过 | 源码/tag 运行时路径一致；示例/文档可能与 tag 不同；不是不可变标签 CI；本次未重跑 race/fuzz |
| Python | `python -m unittest discover -s tests -q`；`python conformance/run.py`；`python api-snapshot.py --check`；`python api-signatures.py --check` | 300 项测试 OK，6 项跳过；conformance/API 快照为最新 | 跳过项为既有的可选 KELIVELA 依赖与 Go 专有治理 seam；仅本地 Windows 行为 |
| TypeScript | `npm test`；`npm run build`；`npm run api:check`；`npm run conformance` | 275 项测试：274 通过、1 跳过；build、API 快照与 conformance 通过 | 既有 Go 专有治理 seam 跳过；仅本地 Windows 行为 |
| Java | 离线 `mvn -q -o -DskipTests test-compile`（stdin 重定向 NUL） | 编译通过 | 完整 Java 运行时套件与本地 Windows JVM 启动仍按既有说明 pending/blocked；不是 Java 21 运行时或 Maven Central 载荷验收 |

这些检查只刷新回归证据，不关闭下表中的任何 STAB 门槛；STAB-01 至 STAB-09 的判定仍为 `pending`。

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
| Java | Maven Central `0.20.0` -> `0.27.0` 延后到 2027 年初 | 未重跑；保留历史 `0.19.0` -> `0.20.0` 证据 | 当前 Java 源码标签为 `java/v0.27.0`；Maven Central 分发依据负责人决定保持 `0.20.0` |

这些是指定版本对的维护者消费者检查，不是独立采用或通用升级保证。

本次源码检查还通过 Go `internal/spec`、Python/TypeScript/Java 一致性与 parity，
以及共享治理提案测试。Go 执行声明的 hook seam；Python、TypeScript、Java 显式跳过
不支持的 Go 专有 seam，不跳过共同审批完整性向量。这些是活动 `0.3.0` 与提案检查，
不是 `0.4.0` 激活。

内部 Go 候选另有配置/委派共享场景回放、有界资源所有权测试，以及连接 stdio/HTTP
fake server 的隔离真实 transport MCP 测试；Python 私有候选也原生通过了 17 条委派轨迹
与八项配置场景，跨实现本地三向比对报告 `matched`。参见[候选证据](../../reference/contract-0-4.md)。
这些是源码检查，不是新发布 Go 载荷，也不新增已完成的 STAB 门槛；
下述发行版升级证据仍按版本限定。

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
`(language, releaseTag)` 对；后续扩展快照记录 53 与 62 对，早于上文当前 90 对清单）、
追加式新源码 tag 的 `0.4.0` 发行绑定
（既有绑定全部不变）、迁移评审以及声明范围内的原生/制品验收
（`spec/release-records/0.4.0/contract.json` 的 `activation` 门槛均已 `complete`）。契约激活不同于
下方的框架/SDK `1.0` 维护准入门槛；后者保持 `pending`，不因契约激活而提升。

## STAB-01 至 STAB-09

以下剩余门槛分别适用于 Go、Python、TypeScript。`pending` 是完整门槛的判定，
即使部分子检查已通过。历史矩阵不改写。

| 门槛 | Go | Python | TypeScript | 新证据及剩余验收 |
| --- | --- | --- | --- | --- |
| STAB-01 契约/范围 | pending | pending | pending | 保留 `0.3.0` 绑定；须按 `0.4.0` active 契约选择并评审稳定范围 |
| STAB-02 治理 | pending | pending | pending | 源码提案共同向量及发布 starter 负向通过；仍须追踪完整必需项，包括原生构造与显式 None 范围 |
| STAB-03 错误 | pending | pending | pending | Starter 拒绝通过；原生 cause、deadline、披露及候选错误映射待完整评审 |
| STAB-04 生命周期 | pending | pending | pending | 聚焦治理路径通过；取消、终态排序及清理仍需绑定 revision 的完整验收 |
| STAB-05 API | pending | pending | pending | 相邻发布版不改源码升级通过；不等于全部签名及有意迁移已评审 |
| STAB-06 运行时 | pending | pending | pending | 仅本地 Windows；最低版本及声明平台单独验证 |
| STAB-07 制品 | pending | pending | pending | 工作区外发布包 starter 检查通过；完整候选载荷、缺文件负向及所有选定能力仍须单独验证 |
| STAB-08 交付 | pending | pending | pending | 元数据、安装 pin、双语防漂移通过；候选许可证/来源与抓取发布载荷的验收待最终评审 |
| STAB-09 维护 | pending | pending | pending | 保留已有维护者/支持政策；不推断已由责任方接受选定稳定范围 |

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
