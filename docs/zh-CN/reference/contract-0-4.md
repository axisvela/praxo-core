# 执行契约 0.4.0

**状态：** 已激活（active），2026-12-25。`spec/SPEC_VERSION` 为 `0.4.0`；`0.3.0`
转为 `supported` 并仅指向冻结的 `vectors-0.3.0`、`wire-0.3.0` 与 `execution-0.3.0`
目录。规范激活本身不等于发布软件包或升级任何已安装发行版。

[0.4.0 规范记录](https://github.com/axisvela/praxo-core/blob/main/spec/release-records/0.4.0/README.md)
与[范围清单](https://github.com/axisvela/praxo-core/blob/main/spec/release-records/0.4.0/contract.json)
在各自声明范围内激活以下三组内容。

| 领域 | 激活范围 | 已验证证据边界 |
| --- | --- | --- |
| 审批与最终授权 | GOV4-01 至 GOV4-03：最终目标/参数、审批快照完整性、显式编辑重新授权及历史一致性 | 全部 31 个 Core 实现在 `0.4.0` 发行组中绑定，并通过各自受支持的公开 Agent 入口验收。各实现均覆盖真实 Agent 路径上的 11 条共同向量及边界（Go 专属 `on-tool-call` seam 不由其他实现声明）；新绑定波次以原生 CI 套件与含缺文件负控的隔离打包制品检查为准入门槛。MATLAB 共享核心代码在 GNU Octave 11.3.0 下验证，原生 MATLAB 未验证。全部 31 个新 minor 源码标签均已推送；注册表验收另行记录 |
| 可移植配置与 MCP | CONFIG4-01 至 CONFIG4-04、MCP4-01 至 MCP4-03：严格 JSON、精确制品契约绑定、固定工具身份、预检、revision 所有权及宿主绑定声明 | 在全部 31 个当前 Core 源码绑定上激活（已推送 `0.4.0` 标签上的 31 个公开 release claim）：Go、Python、TypeScript、Java 通过公开原生入口（`contract04`、`praxo.contract04`、`dist/contract04`、`portableconfig.Contract04`）声明，其余 27 个当前 Core 实现同样声明 CONFIG4/MCP4；全部 31 个当前 Core 公开 claim 在治理、配置/MCP 与受治理委派三项上均为 true。当前已发布包为 Go 模块 `v2.26.0`、PyPI `0.28.0` 与 npm `0.28.0`；Java `java/v0.28.0` 有 GitHub Release JAR 资产而 Maven Central 仍为 `0.20.0`。12 个 Bridge/Sample 快照携带 `0.4.0` 标签，但对 Core 组件不在声明集合内（`notClaimedBy`）。声明方具备 40 条清单、8 个场景、MCP/生命周期、原生与隔离制品检查及缺项负控；legacy `0.3.0` loader 拒绝不兼容的版本声明 |
| 受治理委派 | DELEG4-01 至 DELEG4-06：继承 Policy、工具范围收窄、共享计数预算、不可重置深度与取消 | 全部 31 个 Core 对当前 0.4.0 绑定声明受治理委派（源码标签均已推送）；12 个 Bridge/Sample 快照不声明 Core 能力。声明方具备 17 条原生轨迹、真实 Agent 策略/预算继承、线程并发或如实记录的串行准入与串行任务执行（如 MATLAB/Octave、Fortran、COBOL）、原生/制品与缺文件负控证据。旧版非受治理命名 `SubagentManager` 已于 2026-12-30 从 Go 及 14 个实现移除；共享 DTO 和裸 `subagent_run` helper 本身不受治理（与各实现的受治理委派入口分开） |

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
校验，就不满足 `0.4.0`。其旧 `0.3.0` 证据继续绑定在 `0.3.0` 上，绝不提升为新契约证据。

## 原生实现证据

### Go

内部包 `language/go/pkg/agent/governeddelegation` 封装真实受治理 Agent 运行。
原生测试覆盖父子 Policy 继承、保留数值类型的私有参数、固定和空子范围、根拥有的深度、
准入与调用预算、预留释放、取消及已开始失败不退款。并发测试使用 64 次准入或子运行，
验证仅有一个可用模型/工具调用到达实际实现。该包与 `internal/portableconfig`
本地均通过 Go race detector。

有界 worker 队列使用既有 `SubagentRunner` 接口。准入先于入队；私有父句柄避免不可信 JSON
选择另一个父级。测试覆盖排队取消零 runner 进入、原生并发排队运行、后代取消与有界等待关闭，
不会声称忽略取消的调用已停止。内部输入测试拒绝遗漏或无效的整数限制、重复键和根控制重置。
该内部封套不新增共享 wire API。

17 条委派轨迹另在暂停队列的条件下回放原生准入、预留及派发边界；真实排队 Agent 运行与
原生并发由单独测试覆盖，不从顺序回放推断。

`internal/portableconfig` 的 `AssembleCandidateWithReport` 是显式 `0.4.0` 入口：
在解析模型绑定前拒绝嵌套数值溢出、已存在但不匹配的可选 MCP 绑定；缺失可选 MCP 绑定须返回
明确缺失结果。公共普通 loader 仍只接受 `0.3.0`；两入口均不降级到另一版本。

候选 planner 将元数据预检与 transport 打开分离。所有必需绑定及扩展计划解析完成后才打开
自有 transport。候选不关闭宿主借用资源；部分或迟到打开的自有资源仍获得一次清理尝试。
`ReleaseContext` 有界等待清理，保留准备失败的主错误并返回脱敏的清理失败/未完成诊断；
不声称忽略取消的回调已停止或远程效果已回滚。

八项共享配置场景与版本隔离的 `spec/contract-0.4.0/config-manifest.json` 全部 40 条在 Go
原生组装通过。隔离模块 `language/go/tests/portable-config/lifecycle` 使用真实 MCP stdio 与
loopback HTTP transport 连接共享 fake server（六项场景覆盖 allow/deny、stdio 进程回收、
HTTP DELETE 与后续扩展失败后的清理）。专用 `ci-mcp-candidate.yml` 保留为按需门禁。

### Python 第二实现

Python 私有候选位于 `praxo._portable_candidate` 与 `praxo._delegation_candidate`
（以及 `praxo._candidate_resources`、`praxo._delegation_candidate_input`）。
它们不进入 Python API 快照，不修改公共 `portable_config.load_with_report`、
`portable_config.load_with_report` 或 `0.3.0` 绑定；旧 loader 仍只接受 `0.3.0` 并拒绝 `0.4.0`。旧版 `SubagentManager` 已随后续 2026-12-30 迁移移除。

两个候选原生回放全部八项配置场景、严格数值夹具、`config-manifest.json` 全部 40 条以及全部
17 条委派轨迹。Python 委派测试还运行真实 `Agent.run` 实例，覆盖共享预算、父子 Policy 继承、
固定与空范围、不可变深度、排队与在途取消及已开始失败不退款。Python 配置测试通过既有 Python
MCP client/transport 连接真实 stdio 与 loopback HTTP fake MCP server。

`python -m scripts.validation.run_spec04_crosscheck` 比对规范模型、Go 原生边界和 Python
原生边界的实际输出，17 条委派轨迹与八项配置场景均报告 `status: matched`。CI 在各宿主工作流中
运行 Go/Python 原生测试与制品验收，并在 `docs.yml` 运行 `scripts.validation.test_spec04`，
遵守 CI 资源纪律。

旧版通用 `SubagentManager` 已于 2026-12-30 移除；受治理委派通过 `contract04` 显式提供，共享 DTO 保留。

### 第二批公开原生实现（Rust、C#、C、PHP、Ruby、Lua）

六种第二批实现现已面向 `SPEC_VERSION` `0.4.0`，为三组能力提供公开原生入口，并完成原生与打包制品验收：

- Rust（`rust/v0.26.0`，`praxo-core` 0.26.0）：`contract04::governance` 在真实 `Agent` 路径运行 11 条共同向量；`contract04::config` 与公开 `portableconfig` 覆盖 40 条清单、8 个 MCP 场景与预检/自有/借用生命周期；`contract04::delegation` 覆盖 17 条轨迹、真实 Agent 共享预算与线程并发/取消。打包验收使用隔离 `.crate` 消费者。
- C#（`csharp/v0.24.0`，`Praxo.Core` 0.24.0）：`Praxo.Core.Config04`、`Praxo.Core.Delegation` 与公开 Agent 路径覆盖11 条治理向量、40 条配置清单、8 个 MCP 场景、生命周期、并发/取消测试与打包 `.nupkg` 消费者验收。
- C（`c/v0.29.1`，源码 0.29.1）：`include/praxo_config04.h` 与 `include/praxo_delegation04.h` 提供公开原生配置/MCP生命周期与受治理委派，覆盖 40 条清单、8 个场景、17 条轨迹、11 条治理向量、真实 Agent 预算/取消测试以及基于已安装头文件和静态库编译的安装包消费者验收。
- PHP（`php/v0.26.0`，0.26.0）：`Praxo\Core\Contract04` 提供公开原生治理、配置/MCP 预检/生命周期与基于 Fiber 的委派，覆盖 11/40/8/17 原生测试与打包消费者验收。
- Ruby（`ruby/v0.25.0`，0.25.0）：`Praxo::Contract04` 提供公开原生治理、配置/MCP 生命周期与受治理委派，覆盖 11/40/8/17 原生测试与安装 gem/独立包验收。
- Lua（`lua/v0.22.0`，rock 0.22.0-1）：`praxo.contract04` 提供公开原生治理、配置/MCP 生命周期与受治理委派，覆盖 11/40/8/17 原生测试并在暂存独立包中执行。

这些实现中的旧 `0.3.0` loader 与 candidate 绑定继续限定为 `0.3.0` 并拒绝 `0.4.0` 文档。

### 后续经 CI 验收的扩展波次绑定

其余 12 个 Core 语言仅在 live GitHub CI 原生套件与隔离打包制品消费者（含缺文件负控与恢复）
于各自绑定源码树通过后，才绑定进 `0.4.0` 组：

- 波次 A（`ba18a20be` CI 运行）：C++（`cpp/v0.24.1`）、D（`d/v0.21.0`）、Nim（`nim/v0.21.0`）、
  Objective-C（`objc/v0.21.0`）、Zig（`zig/v0.22.0`）、OCaml（`ocaml/v0.23.0`）、Haskell（`haskell/v0.22.1`）、V（`v/v0.21.0`）。
- 波次 B：Delphi / Free Pascal（`delphi/v0.22.0`）。
- 波次 C：Swift（`swift/v0.23.0`）。
- 波次 F1：Fortran（`fortran/v0.23.0`）。
- COBOL 波次：COBOL（`cobol/v0.20.0`，包版本 `0.20.0`，GnuCOBOL 原生 CI `cobol-conformance` 覆盖 11 条治理共同向量、
  40 条清单、8 个场景、17 条委派轨迹与 11 组真实 Agent 委派，并运行
  `language/cobol/tests/run_spec04_artifact_consumer.py` 原生制品与负控检查）。COBOL 与 Fortran 如实记录原生串行准入与串行任务执行。

每种语言精确的 `nativeTests` 与 `artifactTests` 记录在 `spec/release-records/0.4.0/contract.json` 的
`components[].sourceEvidence`，绑定 tag 记录在 `spec/implementation-bindings.json` 的 `0.4.0` 组。
契约激活本身不创建 tag 或发布软件包；后续源码 tag 已存在于 origin，分发版本与验收另行记录。

## 版本隔离与错误映射（已落地）

激活将经过测试的 `plan_catalog_activation` 与 `spec/SPEC_VERSION`（`0.4.0`）一并应用：

- `0.4.0` 为 `active`，`vectors`/`wire`/`execution` 分别指向 `"vectors"`、`"wire"`、`"execution"`。
  活动向量与 wire 文件声明 `"specVersion": "0.4.0"`，`spec/execution` 声明
  `"baseSpecVersion": "0.4.0"`。
- `0.3.0` 为 `supported`，分别指向 `vectors-0.3.0`、`wire-0.3.0` 与 `execution-0.3.0`。
  三个冻结快照保留激活前 `0.3.0` 的精确内容（除 `PROVENANCE.md` 与 CRLF 归一化），
  `scripts.checks.check_contract_isolation` 强制 `0.3.0` 永不指向可变的活动目录。
- `0.2.0` 继续作为 `supported` 指向 `vectors-0.2.0` 与 `wire-0.2.0`。旧的 12 个 Bridge/Sample 标签保留在
  `0.2.0` 组作为历史快照；新的 12 个 0.4.0 快照标签位于当前 `0.4.0` 组且不声明 Core 能力。全部 31 个
  Core 实现均绑定在 `0.4.0` 组（`SPEC_VERSION` `0.4.0`）；31 个当前 Core 标签均已推送，包括
  Go/Python/TypeScript/Java 的新标签。`0.3.0` 组保留 31 个冻结 tag 并指向 `vectors-0.3.0`。

**错误映射（零 wire 变更）：** `spec/release-records/0.4.0/errors.json` 只复用既有活动错误码
（`activation.errorMappings` 为 `complete`），不新增 wire 码，不改 `operations` 词表。
运行前 launch 准入拒绝（`childRuns` 预算耗尽与 launch 越权）映射 `AGENT_INVALID_OPTIONS`
（`run.validate`）；运行中 `tool.invoke` 越权保持 `AGENT_TOOL_NOT_ALLOWED`，模型/工具限额保持
`AGENT_MODEL_CALL_LIMIT`/`AGENT_TOOL_CALL_LIMIT`。`reservation-denied` 仅内部使用
（`wireExposure: false`）；`CONFIG_*` 清理码仍为非 wire 组装诊断。

## 第一方消费 Owner、公共入口边界与发行绑定

具名消费 owner 为 **`praxo-core` 自身（第一方框架运行时）**
（`consumer.owner: "praxo-core"`、`consumer.kind: "first-party-framework-runtime"`）。
第一方宿主入口 `language/go/internal/praxohost` 与 `language/python/praxo/_candidate_host.py`
组合 `0.4.0` 配置与受治理委派，并通过原生与打包制品测试。公共 Go `pkg/...` API 与公共
均未扩张；后续 2026-12-30 迁移只移除命名旧 `SubagentManager` 声明并保留共享 DTO。这不等于独立外部采用：外部采用仍为 `pending`，不阻塞激活。

为如实满足 `migration.json` 的 `publicSurfaceGate`，`runners.json` 与 `migration.json` 明确区分
两组声明：

- **外部公共发行声明（`spec04Claims` / `publicReleaseClaims`）**：作为有日期的历史事件，2026-12-27 扩展在当时四个当前标签（`go/v2.25.0`、`python/v0.27.0`、`typescript/v0.27.0`、`java/v0.27.0`，当时均存在于 origin）上为 Go、Python、TypeScript、Java 增加公开原生配置/MCP 与受治理委派入口，从而把公开声明扩展到全部 31 个 Core 绑定。该 2026-12-27 事件属于历史记录；该历史段绑定表记录当时的绑定（`go/v2.27.0`、`python/v0.28.0` 等；最新 `0.5.0` 绑定以 Language Release Bindings 为准），全部已推送到 origin 并绑定 `0.4.0`，且全部 31 个当前 Core 公开 claim 在治理、配置/MCP 与受治理委派三项上均为 true。历史标签保留各自记录的较窄声明。12 个当前 Bridge/Sample 快照携带 `0.4.0` 标签且 Core 能力声明均为 false。该段 0.4.0 更新时点记录的分发为 Go 模块 `v2.26.0`、PyPI `0.28.0`、npm `0.28.0` 及 Java Central `0.20.0`（已过时；当前注册表版本见发布状态页，当前源码绑定见发布绑定表）。源码标签发布与注册表验收不由这些能力声明推断。
- **第一方 `praxo-core` 声明（`firstPartyPraxoCoreClaims`）**：全部 31 个 Core 实现对当前源码绑定声明治理、可移植配置与受治理委派；Go 与 Python 另保留 `praxohost` / `_candidate_host.py` 第一方宿主组合路径。Bridge/Sample 快照不声明这些 Core 组件。

打包制品验收在各宿主 CI 运行：

- Go module zip（`scripts.consumers.go.test_go_candidate_artifact`，`ci-core.yml` 的
  `go/candidate-artifact`）：通过 `go mod download` 从本地 `file://` GOPROXY 下载 module zip 到
  隔离 `GOMODCACHE`，离线运行 `praxohost` 治理/宿主测试、17 条委派轨迹与原生并发、40 条配置清单
  与八项场景；省略 `ledger.go`、`candidate.go` 等运行时文件导致编译失败。
- Python wheel（`scripts.consumers.python.test_python_candidate_artifact`，`ci-python.yml` 的
  `python-conformance`）：离线安装 wheel 到隔离 venv，验证 `praxo.SPEC_VERSION == "0.4.0"`，
  从 `site-packages` 跑 17 条委派、8 项配置、40 条清单与 11 条治理向量。删除对应候选模块时
  以 `ModuleNotFoundError` / 候选拒绝失败关闭，而旧 loader 仍拒绝 `contractVersion: "0.4.0"`。
- TypeScript npm tarball（`scripts.consumers.typescript.test_typescript_governance_artifact`，
  `ci-typescript.yml` 的 `typescript-conformance`）：离线把 `npm pack` tarball 装入隔离消费者，
  跑 11 条治理共同向量并核对模块路径来自该消费者的 `node_modules`。
- Java JAR（`scripts.consumers.java.test_java_governance_artifact`，`ci-java.yml` 的
  `java-conformance`）：在隔离 classpath 跑 11 条治理共同向量，核对 `ProtectionDomain` code source
  为该精确 JAR。
- Rust `.crate`（`scripts.release.rust_artifact_consumer`，`release-rust.yml`）：在隔离消费者中验证打包 crate，包括 `0.4.0` 配置/委派公开入口与受治理 allow/deny。
- C# `.nupkg`（`scripts.release.csharp_artifact_consumer`，`release-csharp.yml`）：在隔离 NuGet 消费者中验证打包包，包括 `0.4.0` 配置装配、治理与受治理委派冒烟检查。
- C 已安装包（`tests/install_consumer.c`，`ci-native.yml`）：针对已安装头文件与 `libpraxo_core.a` 编译运行，覆盖已安装的 `Config04` 与 `Delegation04` 入口。
- PHP/Ruby/Lua 独立包（`ci-php.yml`、`ci-ruby.yml`、`ci-lua.yml`）：暂存拆分包并在包内运行完整原生测试套件（`tests/run.php`、`tests/run.rb`、`tests/run.lua`），包含全部 `0.4.0` 夹具与打包消费者测试。

### 发布标签与注册表发布（激活提交不创建）

`implementation-bindings.json` 保留**所有既有 release group 完全不变**
（`existingReleaseBindingsUnchanged: true`、`noTagRebinding: true` 字面成立）。
Go `go/v2.23.0`、Python `python/v0.25.0`、TypeScript `typescript/v0.25.0`、Java `java/v0.25.0`
仍在 `0.3.0` 组中并解析到 `vectors-0.3.0`。

当前 `0.4.0` 组包含全部 31 个 Core 实现的源码 tag 绑定与 12 个 Bridge/Sample 快照。被取代的 Core tag 保留在 `historicalReleaseBindings`；下表列出 31 个新的 minor 源码绑定。
十二个快照 tag 与此前的 31 个 Core 源码 tag 已于 2026-12-27 在 origin 核验；全部 31 个原始 minor Core 标签、C 补丁 `c/v0.30.1` 与 Objective-C 补丁 `objc/v0.22.1` 均已推送到 origin。下表仅记录源码绑定；分发版本统一查阅[语言发布索引](../languages/registry-status.md)，不在本页复制易漂移的注册表快照。

| 语言 | 源码版本 | 源码 tag（绑定 `0.4.0`） | `SPEC_VERSION` |
| --- | --- | --- | --- |
| Go | `v2.27.0` | `go/v2.27.0` | `0.4.0` |
| Python | `0.29.0` | `python/v0.29.0` | `0.4.0` |
| TypeScript | `0.29.0` | `typescript/v0.29.0` | `0.4.0` |
| Java | `0.29.0` | `java/v0.29.0` | `0.4.0` |
| Rust | `0.28.0` | `rust/v0.28.0` | `0.4.0` |
| C# | `0.26.0` | `csharp/v0.26.0` | `0.4.0` |
| C | `0.30.1` | `c/v0.30.1` | `0.4.0` |
| PHP | `0.28.0` | `php/v0.28.0` | `0.4.0` |
| Ruby | `0.27.0` | `ruby/v0.27.0` | `0.4.0` |
| Lua | `0.23.0-1` | `lua/v0.23.0` | `0.4.0` |
| C++ | `0.25.0` | `cpp/v0.25.0` | `0.4.0` |
| COBOL | `0.21.0` | `cobol/v0.21.0` | `0.4.0` |
| D | `0.23.0` | `d/v0.23.0` | `0.4.0` |
| Dart | `0.23.0` | `dart/v0.23.0` | `0.4.0` |
| Delphi | `0.24.0` | `delphi/v0.24.0` | `0.4.0` |
| Elixir | `0.27.0` | `elixir/v0.27.0` | `0.4.0` |
| Erlang | `0.25.0` | `erlang/v0.25.0` | `0.4.0` |
| Fortran | `0.24.0` | `fortran/v0.24.0` | `0.4.0` |
| Haskell | `0.23.0` | `haskell/v0.23.0` | `0.4.0` |
| Julia | `0.24.0` | `julia/v0.24.0` | `0.4.0` |
| MATLAB | `0.23.0` | `matlab/v0.23.0` | `0.4.0` |
| Nim | `0.22.0` | `nim/v0.22.0` | `0.4.0` |
| OCaml / Caml | `0.24.0` | `ocaml/v0.24.0` | `0.4.0` |
| Objective-C | `0.22.1` | `objc/v0.22.1` | `0.4.0` |
| Octave | `0.23.0` | `octave/v0.23.0` | `0.4.0` |
| Perl | `0.22.0` | `perl/v0.22.0` | `0.4.0` |
| PowerShell | `0.22.0` | `powershell/v0.22.0` | `0.4.0` |
| R | `0.27.0` | `r/v0.27.0` | `0.4.0` |
| Swift | `0.25.0` | `swift/v0.25.0` | `0.4.0` |
| V | `0.23.0` | `v/v0.23.0` | `0.4.0` |
| Zig | `0.23.0` | `zig/v0.23.0` | `0.4.0` |

SDK manifest、`SPEC_VERSION` 常量、API 快照、`spec/languages.md`、`registry-metadata.json` 与 `runners.json` 均引用这些源码 tag。31 个原始 minor Core 标签及十二个快照标签均已推送；C `c/v0.30.1` 与 Objective-C `objc/v0.22.1` 均已推送到 origin。Go 模块 `v2.26.0`、PyPI `0.28.0` 与 npm `0.28.0` 已通过公开包检查；Java `java/v0.28.0` 已有 JAR/Release 资产而 Maven Central 仍为 `0.20.0`。注册表发布、复取载荷验收与可选能力范围仍是独立声明。`0.3.0` 组（31 个 tag，含各 Core 实现原 `0.3.0` tag）与 `0.2.0` 组（12 个历史 Bridge/Sample tag）保持不变。

`contract.json` 中全部五个 `activation` 门槛（`versionIsolation`、`runnerInventories`、
`errorMappings`、`releaseBindings`、`migrationReview`）均为 `complete`。契约激活之外仍未完成的
事项为：独立外部采用、托管真实模型验收，以及各实现剩余的注册表/制品验收缺口。

## 维护与采用

Go、Python、TypeScript 是首批维护基线范围；Java 同时参与共享契约与 Spring Boot 服务台验收。
参见[当前证据](../project/evaluation/maintenance-baseline.md)。激活前旧契约本地回归通过了 30/31 个
`0.3.0` 原生绑定（MATLAB 原生未安装，Octave 共享套件通过）与 7/12 个 `0.2.0` 绑定（五个共享运行时
JVM/OpenCL sample 因本地缺工具链未运行，其 Java/C 宿主 Core 通过）。

外部消费者验证仍待完成：须记录独立安装、allow/deny、失败与协助，并跟进后续升级或持续使用。
维护者临时工程与第一方宿主组合都不算独立外部采用；这不阻塞安全修复或契约激活。
