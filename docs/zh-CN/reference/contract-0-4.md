# 执行契约 0.4.0

**状态：** 已激活（active），2026-12-25。`spec/SPEC_VERSION` 为 `0.4.0`；`0.3.0`
转为 `supported` 并仅指向冻结的 `vectors-0.3.0`、`wire-0.3.0` 与 `execution-0.3.0`
目录。规范激活本身不等于发布软件包或升级任何已安装发行版。

[0.4.0 规范记录](https://github.com/axisvela/praxo-core/blob/main/spec/proposals/0.4.0/README.md)
与[范围清单](https://github.com/axisvela/praxo-core/blob/main/spec/proposals/0.4.0/contract.json)
在各自声明范围内激活以下三组内容。

| 领域 | 激活范围 | 已验证证据边界 |
| --- | --- | --- |
| 审批与最终授权 | GOV4-01 至 GOV4-03：最终目标/参数、审批快照完整性、显式编辑重新授权及历史一致性 | 全部 31 个 Core 实现在 `0.4.0` 发行组中绑定，并通过各自受支持的公开 Agent 入口验收。各实现均覆盖真实 Agent 路径上的 11 条共同向量及边界（Go 专属 `on-tool-call` seam 不由其他实现声明）；新绑定波次均以 live GitHub CI 原生套件与隔离打包制品消费者（含缺文件负控与恢复）通过为准入门槛。MATLAB 共享核心代码在 GNU Octave 11.3.0 下验证，原生 MATLAB 未验证。仅原有激活/已发布 tag 在远端存在；暂存源码 tag 绑定不创建 git tag |
| 可移植配置与 MCP | CONFIG4-01 至 CONFIG4-04、MCP4-01 至 MCP4-03：严格 JSON、精确制品契约绑定、固定工具身份、预检、revision 所有权及宿主绑定声明 | 29 个实现声明、其中 27 个公开 release claim：Go/Python 为第一方内部宿主（第一方声明为 true、公开 release claim 为 false），其余 27 个公开声明方提供公开原生入口。TypeScript/Java 未声明（`notClaimedBy`）。声明方具备 40 条清单、8 个场景、MCP/生命周期、原生与隔离制品检查；legacy `0.3.0` loader 仅接受 `0.3.0` 文档并拒绝 `0.4.0` 文档 |
| 受治理委派 | DELEG4-01 至 DELEG4-06：继承 Policy、工具范围收窄、共享计数预算、不可重置深度与取消 | 29 个实现声明、其中 27 个公开 release claim，边界与配置相同（Go/Python 第一方内部宿主，TypeScript/Java `notClaimedBy`）。声明方具备 17 条原生轨迹、真实 Agent 策略/预算继承、线程并发或如实记录的串行准入与串行任务执行（如 MATLAB/Octave、Fortran、COBOL）、原生/制品与缺文件负控证据。声明的受控委派与通用 `SubagentManager` 分开 |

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

内部包 `language/go/internal/governeddelegation` 封装真实受治理 Agent 运行。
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
`SubagentManager` 或 `0.3.0` 绑定；旧 loader 仍只接受 `0.3.0` 并拒绝 `0.4.0`。

两个候选原生回放全部八项配置场景、严格数值夹具、`config-manifest.json` 全部 40 条以及全部
17 条委派轨迹。Python 委派测试还运行真实 `Agent.run` 实例，覆盖共享预算、父子 Policy 继承、
固定与空范围、不可变深度、排队与在途取消及已开始失败不退款。Python 配置测试通过既有 Python
MCP client/transport 连接真实 stdio 与 loopback HTTP fake MCP server。

`python -m scripts.validation.run_spec04_crosscheck` 比对规范模型、Go 原生边界和 Python
原生边界的实际输出，17 条委派轨迹与八项配置场景均报告 `status: matched`。CI 在各宿主工作流中
运行 Go/Python 原生测试与制品验收，并在 `docs.yml` 运行 `scripts.validation.test_spec04`，
遵守 CI 资源纪律。

通用 `SubagentManager` 不会因本候选自动获得治理；宿主须显式组合接入受治理委派。

### 第二批公开原生实现（Rust、C#、C、PHP、Ruby、Lua）

六种第二批实现现已面向 `SPEC_VERSION` `0.4.0`，为三组能力提供公开原生入口，并完成原生与打包制品验收：

- Rust（`rust/v0.26.0`，`praxo-core` 0.26.0）：`contract04::governance` 在真实 `Agent` 路径运行 11 条共同向量；`contract04::config` 与公开 `portableconfig` 覆盖 40 条清单、8 个 MCP 场景与预检/自有/借用生命周期；`contract04::delegation` 覆盖 17 条轨迹、真实 Agent 共享预算与线程并发/取消。打包验收使用隔离 `.crate` 消费者。
- C#（`csharp/v0.24.0`，`Praxo.Core` 0.24.0）：`Praxo.Core.Config04`、`Praxo.Core.Delegation` 与公开 Agent 路径覆盖11 条治理向量、40 条配置清单、8 个 MCP 场景、生命周期、并发/取消测试与打包 `.nupkg` 消费者验收。
- C（`c/v0.29.0`，源码 0.29.0）：`include/praxo_config04.h` 与 `include/praxo_delegation04.h` 提供公开原生配置/MCP生命周期与受治理委派，覆盖 40 条清单、8 个场景、17 条轨迹、11 条治理向量、真实 Agent 预算/取消测试以及基于已安装头文件和静态库编译的安装包消费者验收。
- PHP（`php/v0.26.0`，0.26.0）：`Praxo\Core\Contract04` 提供公开原生治理、配置/MCP 预检/生命周期与基于 Fiber 的委派，覆盖 11/40/8/17 原生测试与打包消费者验收。
- Ruby（`ruby/v0.25.0`，0.25.0）：`Praxo::Contract04` 提供公开原生治理、配置/MCP 生命周期与受治理委派，覆盖 11/40/8/17 原生测试与安装 gem/独立包验收。
- Lua（`lua/v0.22.0`，rock 0.22.0-1）：`praxo.contract04` 提供公开原生治理、配置/MCP 生命周期与受治理委派，覆盖 11/40/8/17 原生测试并在暂存独立包中执行。

这些实现中的旧 `0.3.0` loader 与 candidate 绑定继续限定为 `0.3.0` 并拒绝 `0.4.0` 文档。

### 后续经 CI 验收的扩展波次绑定

其余 12 个 Core 语言仅在 live GitHub CI 原生套件与隔离打包制品消费者（含缺文件负控与恢复）
于各自绑定源码树通过后，才绑定进 `0.4.0` 组：

- 波次 A（`ba18a20be` CI 运行）：C++（`cpp/v0.24.0`）、D（`d/v0.21.0`）、Nim（`nim/v0.21.0`）、
  Objective-C（`objc/v0.21.0`）、Zig（`zig/v0.22.0`）、OCaml（`ocaml/v0.23.0`）、Haskell（`haskell/v0.22.1`）、V（`v/v0.21.0`）。
- 波次 B：Delphi / Free Pascal（`delphi/v0.22.0`）。
- 波次 C：Swift（`swift/v0.23.0`）。
- 波次 F1：Fortran（`fortran/v0.23.0`）。
- COBOL 波次：COBOL（`cobol/v0.20.0`，包版本 `0.20.0`，GnuCOBOL 原生 CI `cobol-conformance` 覆盖 11 条治理共同向量、
  40 条清单、8 个场景、17 条委派轨迹与 11 组真实 Agent 委派，并运行
  `language/cobol/tests/run_spec04_artifact_consumer.py` 原生制品与负控检查）。COBOL 与 Fortran 如实记录原生串行准入与串行任务执行。

每种语言精确的 `nativeTests` 与 `artifactTests` 记录在 `spec/proposals/0.4.0/contract.json` 的
`components[].sourceEvidence`，绑定 tag 记录在 `spec/implementation-bindings.json` 的 `0.4.0` 组。
上述暂存 tag 均不由本集成创建，也不向任何注册表发布软件包。

## 版本隔离与错误映射（已落地）

激活将经过测试的 `plan_catalog_activation` 与 `spec/SPEC_VERSION`（`0.4.0`）一并应用：

- `0.4.0` 为 `active`，`vectors`/`wire`/`execution` 分别指向 `"vectors"`、`"wire"`、`"execution"`。
  活动向量与 wire 文件声明 `"specVersion": "0.4.0"`，`spec/execution` 声明
  `"baseSpecVersion": "0.4.0"`。
- `0.3.0` 为 `supported`，分别指向 `vectors-0.3.0`、`wire-0.3.0` 与 `execution-0.3.0`。
  三个冻结快照保留激活前 `0.3.0` 的精确内容（除 `PROVENANCE.md` 与 CRLF 归一化），
  `scripts.checks.check_contract_isolation` 强制 `0.3.0` 永不指向可变的活动目录。
- `0.2.0` 继续作为 `supported` 指向 `vectors-0.2.0` 与 `wire-0.2.0`。只有 `0.2.0` 发行组的 12 个桥接实现
  位于 `0.4.0` 发行组之外，保留 `SPEC_VERSION` `0.2.0` 并选择自己的目录项与冻结目录。全部 31 个 Core 实现
  均已绑定在 `0.4.0` 发行组（`SPEC_VERSION` `0.4.0`）；`0.3.0` 组保留 31 个冻结 tag 并指向 `vectors-0.3.0`，
  暂存的 `0.4.0` 源码 tag 绑定不创建 git tag。

**错误映射（零 wire 变更）：** `spec/proposals/0.4.0/errors.json` 只复用既有活动错误码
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
`SubagentManager` 均未扩张。这不等于独立外部采用：外部采用仍为 `pending`，不阻塞激活。

为如实满足 `migration.json` 的 `publicSurfaceGate`，`runners.json` 与 `migration.json` 明确区分
两组声明：

- **外部公共发行声明（`spec04Claims` / `publicReleaseClaims`）**：原有四个 `0.4.0` 激活 tag 保持只声明治理的公开 release claim（`governance: true`、`portable-configuration: false`、`governed-delegation: false`），因为 Go/Python 的配置与委派仍为私有第一方宿主模块（`internal/`、下划线模块），TypeScript/Java 未实现它们。27 个源码发行 tag 以公开原生入口声明三组能力（第二批六个、此前九个扩展 tag 与最新 12 个经 CI 验收的扩展 tag）；最新 12 个及其他暂存波次 tag 仅在源码中绑定，不创建 git tag 也不发布到注册表。
- **第一方 `praxo-core` 声明（`firstPartyPraxoCoreClaims`）**：Go 与 Python 声明治理、可移植配置与受治理委派（通过 `praxohost` / `_candidate_host.py` 组合，属内部宿主而非公开 release claim）；TypeScript 与 Java 仅声明治理；其余 27 个已绑定实现通过公开原生入口声明三组能力。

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

`0.4.0` 组包含全部 31 个 Core 实现的源码 tag 绑定（四个激活 tag、六个第二批 tag 与 21 个后续经验证源码 tag）：

| 语言 | 源码版本 | 源码 tag（绑定 `0.4.0`） | `SPEC_VERSION` | 记录的已发布注册表版本 |
| --- | --- | --- | --- | --- |
| Go | `v2.24.0` | `go/v2.24.0` | `0.4.0` | Go module proxy `v2.23.0` |
| Python | `0.26.0` | `python/v0.26.0` | `0.4.0` | PyPI `0.25.0` |
| TypeScript | `0.26.0` | `typescript/v0.26.0` | `0.4.0` | npm `0.25.0` |
| Java | `0.26.0` | `java/v0.26.0` | `0.4.0` | Maven Central `0.20.0` |
| Rust | `0.26.0` | `rust/v0.26.0` | `0.4.0` | crates.io `0.25.0` |
| C# | `0.24.0` | `csharp/v0.24.0` | `0.4.0` | NuGet `0.23.0` |
| C | `0.29.0` | `c/v0.29.0` | `0.4.0` | source `0.16.0` |
| PHP | `0.26.0` | `php/v0.26.0` | `0.4.0` | Packagist `0.24.0` |
| Ruby | `0.25.0` | `ruby/v0.25.0` | `0.4.0` | RubyGems `0.24.0` |
| Lua | `0.22.0-1` | `lua/v0.22.0` | `0.4.0` | LuaRocks `0.21.0-1` |
| C++ | `0.24.0` | `cpp/v0.24.0` | `0.4.0` | xmake `0.12.0` |
| COBOL | `0.20.0` | `cobol/v0.20.0` | `0.4.0` | 未发布到包注册表 |
| D | `0.21.0` | `d/v0.21.0` | `0.4.0` | DUB `0.11.0` |
| Dart | `0.21.0` | `dart/v0.21.0` | `0.4.0` | pub.dev `0.20.0` |
| Delphi | `0.22.0` | `delphi/v0.22.0` | `0.4.0` | GitHub release (OPM listing unverified) `0.12.2` |
| Elixir | `0.25.0` | `elixir/v0.25.0` | `0.4.0` | Hex `0.24.0` |
| Erlang | `0.24.0` | `erlang/v0.24.0` | `0.4.0` | Hex `0.23.0` |
| Fortran | `0.23.0` | `fortran/v0.23.0` | `0.4.0` | 未发布到包注册表 |
| Haskell | `0.22.1` | `haskell/v0.22.1` | `0.4.0` | Hackage `0.21.0` |
| Julia | `0.23.0` | `julia/v0.23.0` | `0.4.0` | 未发布到包注册表 |
| MATLAB | `0.22.0` | `matlab/v0.22.0` | `0.4.0` | MATLAB File Exchange `0.10.0` |
| Nim | `0.21.0` | `nim/v0.21.0` | `0.4.0` | 未发布到包注册表 |
| OCaml / Caml | `0.23.0` | `ocaml/v0.23.0` | `0.4.0` | 未发布到包注册表 |
| Objective-C | `0.21.0` | `objc/v0.21.0` | `0.4.0` | 未发布到包注册表 |
| Octave | `0.22.0` | `octave/v0.22.0` | `0.4.0` | Octave Packages `0.15.0` |
| Perl | `0.21.0` | `perl/v0.21.0` | `0.4.0` | CPAN (MetaCPAN index) `0.20.0` |
| PowerShell | `0.20.0` | `powershell/v0.20.0` | `0.4.0` | PowerShell Gallery `0.19.0` |
| R | `0.26.1` | `r/v0.26.1` | `0.4.0` | r-universe `0.25.0` |
| Swift | `0.23.0` | `swift/v0.23.0` | `0.4.0` | Swift Package Index `0.13.0` |
| V | `0.21.0` | `v/v0.21.0` | `0.4.0` | VPM `0.11.0` |
| Zig | `0.22.0` | `zig/v0.22.0` | `0.4.0` | 未发布到包注册表 |

SDK manifest、`SPEC_VERSION` 常量、API 快照、`spec/languages.md`、`registry-metadata.json` 与 `runners.json` 均引用这些源码 tag。原有激活 tag 与更早的已发布 tag 此前已单独创建发布；各波次暂存源码 tag 绑定仅在源码中记录，本集成不为它们创建 git tag，也不向注册表发布任何包，其 `published_version` 保持上表所列既有发布版本（从未发布者标为未发布）。`0.3.0` 组（31 个 tag，含各 Core 实现原 `0.3.0` tag）与 `0.2.0` 组（12 个桥接 tag）保持不变。

`contract.json` 中全部五个 `activation` 门槛（`versionIsolation`、`runnerInventories`、
`errorMappings`、`releaseBindings`、`migrationReview`）均为 `complete`。契约激活之外仍未完成的
事项为：独立外部采用、托管真实模型验收，以及上述暂存源码 tag 绑定的 git tag 创建与注册表发布。

## 维护与采用

Go、Python、TypeScript 是首批维护基线范围；Java 同时参与共享契约与 Spring Boot 服务台验收。
参见[当前证据](../project/evaluation/maintenance-baseline.md)。激活前旧契约本地回归通过了 30/31 个
`0.3.0` 原生绑定（MATLAB 原生未安装，Octave 共享套件通过）与 7/12 个 `0.2.0` 绑定（五个共享运行时
JVM/OpenCL sample 因本地缺工具链未运行，其 Java/C 宿主 Core 通过）。

外部消费者验证仍待完成：须记录独立安装、allow/deny、失败与协助，并跟进后续升级或持续使用。
维护者临时工程与第一方宿主组合都不算独立外部采用；这不阻塞安全修复或契约激活。
