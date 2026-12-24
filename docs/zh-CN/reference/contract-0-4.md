# 执行契约 0.4.0 候选

**状态：** 提案，2026-12-24。活动契约仍为 `0.3.0`。
本文不升级任何已安装包或历史发行版绑定。

[候选规范](https://github.com/axisvela/praxo-core/blob/main/spec/proposals/0.4.0/README.md)
与[范围清单](https://github.com/axisvela/praxo-core/blob/main/spec/proposals/0.4.0/contract.json)
纳入以下三组内容。纳入范围不等于实现验收。

| 领域 | 候选范围 | 当前证据边界 |
| --- | --- | --- |
| 审批与最终授权 | GOV4-01 至 GOV4-03：最终目标/参数、审批快照完整性、显式编辑重新授权及历史一致性 | 声明方 Go、Python、TypeScript、Java 的原生与制品验收已完成：真实 Agent 11 条共同向量与边缘覆盖，并通过 module zip、wheel、npm tarball 与 JAR 验证 |
| 可移植配置与 MCP | CONFIG4-01 至 CONFIG4-04、MCP4-01 至 MCP4-03：严格 JSON、精确制品契约绑定、固定工具身份、预检、revision 所有权与宿主绑定声明 | 声明方 Go、Python 的原生与制品验收已完成（40 条 `0.4.0` 隔离清单、MCP/fake-server 生命周期、打包 wheel/module zip 与缺文件控制）。TypeScript/Java 未声明 |
| 受治理委派 | DELEG4-01 至 DELEG4-06：继承 Policy、工具范围收窄、共享计数预算、不可重置深度与取消 | 声明方 Go、Python 的原生与制品验收已完成（17 条原生轨迹、并发/取消/预算测试、第一方宿主组合及打包制品检查）。TypeScript/Java 未声明 |

## 已选择的语义

- 子范围不得超过父级固定的可委派范围与宿主上限。子任务不能替换或退出父级 Policy，
  子 Policy 只能进一步收紧权限。
- 根深度为 0，子深度由可信父上下文派生；子请求不能重置根的 `maxDepth`。
- 整棵树共享显式 `childRuns`、`modelCalls`、`toolCalls` 预算。子任务准入计费一次，
  取消不会退回；模型/工具预留仅可在开始派发前释放。已开始调用即使失败或效果未知也不退回。
- 可移植配置与受治理委派属于声明能力；一旦声明，就必须满足完整要求。不支持的必需能力
  必须拒绝，不能静默降级到 legacy。
- MCP 声明解析可信宿主绑定，不携带命令、URL 或内联凭据。只有缺失的可选绑定可跳过；
  已存在但身份或能力不匹配的绑定即使可选也必须拒绝。

这些是契约决策，不是新的 Go 公共 API、分布式预算服务、货币/token 记账、
exactly-once 保证或托管平台。

迁移是有意的：实验 loader 若跳过已存在但不匹配的可选 MCP 绑定，或缺少嵌套非有限数值
校验，就不满足候选。须补原生回归与分版本验收，不能提升旧 `0.3.0` 证据。

## 激活仍有门槛

### Go 原生候选证据

内部候选 `language/go/internal/governeddelegation` 已封装真实受治理 Agent 运行。
原生测试覆盖父子 Policy 继承、保留数值类型的私有参数、固定和空子范围、
根拥有的深度、准入与调用预算、预留释放、取消及已开始失败不退款。
并发测试使用 64 次准入或子运行，验证仅有一个可用模型/工具调用到达实际实现。
本地该包与 `internal/portableconfig` 均通过 Go race detector。

候选有界 worker 队列现使用既有 `SubagentRunner` 接口。准入先于入队；私有父句柄
避免不可信 JSON 选择另一个父级。测试覆盖排队取消零 runner 进入、原生并发排队运行、
后代取消，以及有界等待关闭；不会声称忽略取消的调用已停止。
内部输入测试拒绝遗漏或无效的可移植整数限制、重复键和根控制重置。
这个开发期输入封套不新增共享 wire API。

17 条委派轨迹另在暂停队列的条件下回放原生准入、预留及派发边界。
真实排队 Agent 运行与原生并发由单独测试覆盖，不从顺序回放推断。

`internal/portableconfig` 的 `AssembleCandidateWithReport` 是显式开发期 `0.4.0`
入口：在解析模型绑定前拒绝嵌套数值溢出、已存在但不匹配的可选 MCP 绑定。
缺失的可选 MCP 绑定须返回明确的缺失结果。普通 loader 仍只接受 `0.3.0`，
两入口均不降级到另一版本。

候选 planner 将元数据预检与 transport 打开分离。所有必需绑定及扩展计划解析完成，
才打开自有 transport。候选不关闭宿主借用资源；部分打开或迟到返回的自有资源仍获得
一次清理尝试。候选扩展须在激活前具备计划、验证及自有资源清理支持。
`ReleaseContext` 有界等待清理，保留准备失败的主错误，返回脱敏的清理失败/未完成诊断。
它不声称忽略取消的回调已停止，也不声称远程效果已回滚。
重复释放观察同一次尝试，不重试结果不明的关闭。

报告固定定义原始字节的摘要及私有资源所有权。这不是安装发行版绑定；
宿主须在释放前排空在途运行。测试覆盖调用者修改输入、独立组装、正常逆序清理、
部分安装和阻塞清理。

八项配置共享场景现通过原生组装回放，并发现、修复了既有 Go 校验偏差：
`catalog.v1` 等 MCP ID 应遵循已公布 schema，而非更严格的扩展 ID 规则；
扩展 ID 的原规则不放宽。隔离模块 `language/go/tests/portable-config/lifecycle`
使用真实 MCP stdio 和 loopback HTTP transport 连接共享 fake server。
六项场景覆盖 allow/deny 及后续扩展失败后的清理，包括 stdio 进程回收和 HTTP DELETE。
专用 `ci-mcp-candidate.yml` 门槛已配置，本次尚未在托管 CI 执行。

### Python 跨实现证据

Python 新增私有候选 `praxo._portable_candidate` 与 `praxo._delegation_candidate`
（以及 `praxo._candidate_resources`、`praxo._delegation_candidate_input`）。
它们不进入 Python API 快照，不修改公共 `portable_config.load_with_report`、
`SubagentManager` 或 `0.3.0` 绑定。

两个候选都原生回放共享场景：八项配置场景、严格数值夹具及全部 17 条委派轨迹。
Python 委派测试还运行真实 `Agent.run`，覆盖共享预算、父子 Policy 继承、
固定与空范围、不可变深度、排队与在途取消及已开始失败不退款。
Python 配置测试另通过既有 Python MCP client/transport 连接真实 stdio 与 loopback
HTTP fake MCP server，验证 allow/deny、并发幂等释放、进程/会话清理和后续扩展失败清理。

`python -m scripts.validation.run_spec04_crosscheck` 比对规范模型、Go 原生边界和
Python 原生边界的实际输出。2026-12-24 在未提交工作区本地运行时报告 `status: matched`，
覆盖全部 17 条委派轨迹与八项配置场景。双方还在交叉比对中发现并修复了同一个
MCP ID 正则偏离 `v1.schema.json` 的问题。

该跨进程脚本仅按需本地运行，不设 CI 任务：仓库 CI 纪律禁止单一 SDK 改动触发
跨 SDK 运行时任务。CI 在 `ci-core.yml` 跑 Go 原生测试、在 `ci-python.yml` 跑
Python 原生测试，并在 `docs.yml` 运行 `scripts.validation.test_spec04`
（规范模型及 Python 原生边界）。

这些是局部源码证据，不是新的公共委派 API 或已安装发行版声明。
通用 `SubagentManager` 不会自动获得候选治理。完整能力覆盖、错误映射、
第二实现及安装制品验收仍待完成。
不修改激活标志或历史发行绑定。

契约目录将 `0.4.0` 记录为 proposed，尚无发行版绑定。本地旧契约回归也通过 30/31 个
`0.3.0` 绑定与 7 个 `0.2.0` 绑定（MATLAB 原生未安装；五个 JVM/OpenCL sample 未运行），
精确排除项见[维护基线](../project/evaluation/maintenance-baseline.md)。
`check_contract_versions` 现禁止活动/受支持向量、wire 及 execution 路径位于 `spec/proposals/`。

**版本隔离准备（尚未激活）：** `spec/vectors-0.3.0`、`spec/wire-0.3.0`、`spec/execution-0.3.0`
已按当前 `0.3.0` 活动文件字节级落盘。`0.3.0` 目录项现声明 `"execution": "execution"`；
只要 `0.3.0` 仍为 active，`scripts.checks.check_contract_isolation` 就会校验冻结快照与活动目录
内容一致（将 CRLF 检出换行统一归一为 LF，不含 `PROVENANCE.md`），且 `0.3.0` 转为 `supported` 后必须指向这三个冻结目录。
经过测试的 `plan_catalog_activation` 已备好目录原子切换，但尚未在 `contract-versions.json`
或 `SPEC_VERSION` 上执行。Go 及 Julia/Lua/Elixir 执行错误测试现按各自声明契约解析 `execution` 目录。

**错误映射已定稿（零 wire 变更）：** `spec/proposals/0.4.0/errors.json` 只复用既有活动错误码
（`activation.errorMappings` 已为 `complete`），不新增任何 wire 错误码，也不改 `operations` 词表。
运行前 launch 准入拒绝（`childRuns` 预算耗尽与 launch 越权请求）映射到 `AGENT_INVALID_OPTIONS`
（`run.validate`）；运行中 `tool.invoke` 越权保持 `AGENT_TOOL_NOT_ALLOWED`，运行时模型/工具限额保持
`AGENT_MODEL_CALL_LIMIT`/`AGENT_TOOL_CALL_LIMIT`。`reservation-denied` 仅作内部前置条件
（`wireExposure: false`）；`CONFIG_*` 清理诊断仍为非 wire 组装诊断。全部映射与活动
`spec/execution/errors.json` 机器核对通过。

`runners.json` 收录全部 43 项发行绑定（30 项 `0.3.0` 本地原生通过、MATLAB 原生 1 项未运行、
7 项 `0.2.0` 桥/sample 通过、5 项共享运行时 sample 本地未运行），全部保持 `keep-bound-until-upgraded`。
`migration.json` 记录迁移不变量（不重绑既有标签、激活时不改既有发行绑定、不支持的必需能力必须拒绝、
不向未声明方强塞可选能力）。Go 和 Python 目标为 `0.4.0` 治理加当前私有局部配置/委派候选能力；
TypeScript 和 Java 目标为 `0.4.0` 治理，可选配置/委派明确 `not-claimed`。
`versionIsolation`、`runnerInventories`、`migrationReview` 与 `releaseBindings` 仍为 `pending`。

### 私有候选制品验收（局部）

两项隔离制品检查验证 Go 与 Python 候选作为打包产物而非源码目录导入的行为：

- `python -m unittest scripts.consumers.python.test_python_candidate_artifact -v`：
  从临时源码副本构建 wheel，用 `pip install --no-index --no-deps` 离线安装到三个独立 venv，
  在仓库外工作目录与精简环境变量下运行。验证 `praxo` 从 venv 加载、`SPEC_VERSION` 仍为 `0.3.0`、
  17 条委派轨迹与八项配置场景原生通过、真实 Agent allow/deny 生效。
  删除 `_delegation_candidate.py` 后导入报 `ModuleNotFoundError`；删除 `_candidate_resources.py`
  后候选无法导入，同时旧 loader `load_with_report` 仍拒绝 `contractVersion: "0.4.0"`（不静默回退）。
- `python -m unittest scripts.consumers.go.test_go_candidate_artifact -v`：
  构建本地 `file://` GOPROXY module zip，经 Go 官方 `go mod download` 下载到隔离 `GOMODCACHE`。
  解包模块在离线（`GOPROXY=off`、`GOTOOLCHAIN=local`）下通过两个候选包测试。
  从 zip 省略 `internal/governeddelegation/ledger.go` 或 `internal/portableconfig/candidate.go`
  时测试在编译期报 `undefined:` 失败，绝不把旧路径当候选通过。

两者分别在宿主 CI 运行（`ci-core.yml` 的 `go/candidate-artifact` 与 `ci-python.yml` 的
`python-conformance`），本地均已通过。由于 Go 包位于 `internal/`、Python 模块为下划线私有，
外部消费者无法据此导入新的公共 `0.4.0` API。TypeScript 与 Java 本批没有原生 `0.4.0` 候选包，
其已发布制品升级证据仍属 `0.3.0`/`0.20.0`。组件级 `artifactAcceptance` 保持 `pending`。

激活前仍须完成上述目录切换、`SPEC_VERSION` 同步、公共能力入口与迁移评审，并对各声明能力执行原生
正负向测试与最终制品消费者验证。既有不可变标签与安装版本不改写。

开发期委派与 MCP 模型只测试规范决策，不是框架实现运行时、并发账本、Agent 循环、
真实 transport 或外部消费者。原生并发、最终操作重新授权、清理失败及缺文件负向控制
仍须单独验收。

## 第一方消费 Owner 与剩余激活门槛

具名消费 owner 为 **`praxo-core` 自身（第一方框架运行时）**
（`consumer.owner: "praxo-core"`、`consumer.kind: "first-party-framework-runtime"`），
由项目负责人为完整三组范围选定。第一方宿主入口 `language/go/internal/praxohost` 与
`language/python/praxo/_candidate_host.py` 组合 `0.4.0` 候选配置与受治理委派，并通过原生和打包制品测试。
公共 Go `pkg/...` API 与公共 `SubagentManager` 均未扩张。这不等于独立外部采用：
外部采用仍为 `pending`，也不作为激活阻塞条件。

原生与打包制品验收在各自宿主 CI 运行：

- Go module zip（`test_go_candidate_artifact.py`）：`praxohost` 的 11 条治理共同向量、
  第一方宿主测试、17 条委派轨迹与原生并发、40 条 `0.4.0` 配置清单与八项场景；缺文件编译失败。
- Python wheel（`test_python_candidate_artifact.py` 加 `candidate_artifact_consumer.py`）：
  离线 venv 从已安装 `site-packages` 跑同一组覆盖；三类缺文件负向控制均无 legacy 回退失败关闭。
- TypeScript npm tarball（`test_typescript_governance_artifact.py`）：离线装入隔离消费者的 tarball
  跑 11 条治理共同向量，并核对加载路径来自该消费者的 `node_modules`。
- Java JAR（`test_java_governance_artifact.py`）：隔离 classpath 跑 11 条治理共同向量，
  核对 `Agent` code source 为该精确 JAR。

`errorMappings` 与 `runnerInventories` 已为 `complete`。只剩 `versionIsolation`
（执行 `plan_catalog_activation` 并同步 `SPEC_VERSION`）、`releaseBindings`
（仅绑定新发布 tag，不重绑旧 tag）与 `migrationReview`（审阅该最终原子 diff）仍为 `pending`。
在激活变更落地前，`0.4.0` 保持 `proposed`。

## 维护与采用

Go、Python、TypeScript 是首批维护基线范围；Java 同时参与共享契约与 Spring Boot
服务台验收。参见[当前证据](../project/evaluation/maintenance-baseline.md)。

外部消费者验证仍待完成：须记录独立安装、allow/deny、失败与协助，并跟进后续升级或
持续使用。维护者临时工程不算外部采用；这不阻塞安全修复或限定范围的稳定发布。
