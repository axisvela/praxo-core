# 兼容与弃用策略

**状态：** v2 模块线的公开策略。本页定义 PRAXO-CORE 视为兼容的范围、加法变更
的审查方式，以及移除流程。

## 相关页面

- [兼容性](version-compatibility.md)：兼容性行为参考。
- [契约状态](contract-status.md)：当前实现状态。
- [路线图](../planning/roadmap.md)：公开兼容性承诺。

## 版本

PRAXO-CORE 使用干净的语义化版本：

- `v2.x.y` 是当前模块线。
- 补丁版本修复行为，不改变导出声明。
- 次要版本新增向后兼容功能。
- 破坏性变更需要 `v3.0.0` 和新模块路径。

可选适配器使用独立标签，例如 `adapters/mcp/v0.3.0`。适配器版本不代表核心版本，
反之亦然。

tag 命名空间固定为：

- praxo-core 公共部分：根 `vX.Y.Z`，与 `VERSION` 一致。
- Go 参考核心源码：`go/vX.Y.Z`，与 `language/go/VERSION` 一致。
- Go 模块发布：`axisvela/praxo-core-go` 上的 `vX.Y.Z`（无前缀，模块代理要求）。
- 契约：`spec/vX.Y.Z`；active 契约的 tag 必须与 `spec/SPEC_VERSION` 一致。
- SDK：`<language>/vX.Y.Z`。
- 可选适配器：`adapters/<name>/vX.Y.Z`。
- 文档不单独打 tag；站点从 `main` 构建，并在发布说明与兼容矩阵中记录行为。

`2.20.0` 及之前的根 tag 曾与 Go 源码发布共用；这些 tag 保持不变。新的 Go 源码
发布必须使用 `go/vX.Y.Z`，不得复用根 `vX.Y.Z` tag。

`python -m scripts.checks.check_version_tags` 校验根、Go 源码和契约 tag 与各自
版本文件及注册表元数据的对应关系；`--no-tags` 在本地无 tag 时仅校验文件。

## 覆盖范围

兼容承诺覆盖导出的 `pkg/...` 声明：

- 导出接口及其方法集
- 导出结构体字段名、类型和 JSON 标签
- 导出函数和方法签名
- 导出常量和类型化字符串值
- 错误哨兵和类型化错误码
- 已文档化的线格式契约：
  - 插件 Manifest v1 和宿主信封
  - 事件名、负载字段和 stream kind
  - `pkg/tool/jsonschema` 文档化的 JSON Schema 子集语义
- 可选模块导入路径及其声明的最低核心版本

不覆盖：

- 声明适配器表面之外的具体适配器
- 未导出 helper
- 示例
- 仅测试包
- 明确标记为 experimental 的行为

## 加法变更

次要版本可以新增：

- 新包
- 新函数、类型、常量或变量
- 具体类型的新方法，且不改变导出接口
- 现有类型实现的新可选接口
- 新的导出结构体字段，仅当该结构体文档化为 keyed literal 且字段可选
- 新的可选 JSON 字段或事件 data 键

向导出接口添加方法是破坏性变更，除非接口明确文档化为可扩展。优先使用新的
可选接口。

向导出结构体添加字段可能破坏无键复合字面量。除非类型文档化为仅使用 keyed
literal，否则视为破坏性变更。

## 破坏性变更

以下变更需要主版本：

- 删除或重命名导出声明
- 修改函数或方法签名
- 修改导出接口方法集
- 删除或重命名字段或 JSON 标签
- 修改类型化常量字符串值或错误哨兵
- 修改事件类型字符串、stream kind、插件 manifest 字段或宿主信封字段
- 收紧校验，使之前有效的输入被拒绝
- 修改文档化默认值并改变行为
- 修改线格式且没有版本化兼容路径

## 行为与校验变更

### Legacy `SubagentManager` 移除例外（2026-12-30） {#legacy-subagentmanager-removal-exception-2026-12-30}

2026-12-30 项目所有者批准对普通 v2 弃用规则的一项有限具名例外：立即从 Go `v2` 模块线移除旧的非受治理 `SubagentManager` 公开符号，而不是再保留一个 minor 版本。例外严格限于：

- `pkg/agent/delegation.SubagentManager`、`NewSubagentManager`，及其 `Launch`、`Check`、`Wait`、`Update`、`Cancel`、`Prune` 与 `List` 方法；
- 对应的 `pkg/agent` 别名 `SubagentManager` 与 `NewSubagentManager`。

本例外不移除其他 Go `v2` 声明。共享委派数据契约（`SubagentMode`、`SubagentStatus`、`SubagentRequest`、`SubagentResult`、`SubagentRunner`、`ControllableRunner`、`SubagentTask` 与 `ErrSubagentUpdateUnsupported`）继续可用，`contract04` 受治理委派别名保持有效。替代入口是 `pkg/agent/governeddelegation` 的公开受治理委派引擎（`New`、`NewManager`、`Node`、`Manager`、`Handle`、`Limits`、`ParseLimits`）及既有 `contract04` facade；`adapters/multiagent.Supervisor` 保留基于 runner 的便利 API，不依赖被移除符号。不提供兼容 shim：固定到 `v2.26.0` 的调用方保留旧声明，而此变更之后的源码发布要求迁移到受治理引擎。该具名移除不放宽其他任何 `pkg/...` API 的仅加法规则，也不改变共享 wire 格式。

### 非 Go 旧版管理器移除迁移（2026-12-30）

对于曾暴露旧的非受治理具名 `SubagentManager` 符号的 `0.x` Core 实现（Python、TypeScript、Java、Rust、C#、PowerShell、PHP、Swift、D、Dart、Delphi、Elixir、Ruby 与 V），2026-12-30 的迁移移除这些具名管理器符号，并把仓库内调用方、测试、示例和文档迁移到受治理委派入口（当时经 `contract04` facade 暴露；后续无版本 `governed_delegation` 命名迁移见下文专节）。共享 `Subagent*` DTO/runner 类型与 update-unsupported 错误契约保留。对这些 `0.x` 版本线而言这是破坏性源码变更，发布前需要 minor 源码版本与迁移说明；此前已发布包保留更早的 API。未暴露旧具名 `SubagentManager` 的其他实现也提供各自的受治理委派入口（名称可能不带 `contract04`，如 `px_deleg04_*` 或 `governed_delegation`）；低层裸 `subagent_run` helper 本身不受治理。未改变共享 wire 格式。

### 默认治理迁移例外

项目所有者于 2026-12-04 明确选择保留 Go v2 模块线完成拟议的默认治理迁移，
不引入 v3 路径。这是对默认值变更主版本规则的有限例外，不宣称向后兼容。
激活必须指定 v2 minor 版本，提供 Policy/工具范围显式退出、迁移说明、参考实现和
消费者测试，以及所支持的 spec 版本绑定。记录例外不会立即改变默认值。
源 API 删除、无关生命周期变更和共享 wire 破坏仍遵循普通规则。
参见[执行契约演进](../../reference/contract-evolution.md)。

### 通用规则

当文档化有效输入或文档化默认值变化时，收紧校验和行为变更默认属于破坏性变更。
仅当以下条件全部成立时，补丁版本才可修正行为：

- 规范或现有导出文档已经要求新行为，旧行为与其冲突；
- 被拒绝的输入不属于文档化有效范围，或属于畸形/不安全输入；
- 测试或消费者证据表明没有文档化有效用法依赖旧行为；
- changelog、兼容说明和发布说明记录修正内容与迁移步骤；
- 安全修复遵循相同证据规则，并说明为何此前输入在契约下无效。

如果必须破坏此前文档化的有效用法，应提供可选的兼容路径或使用主版本。无法保留
兼容路径的安全例外必须在发布审查中明确批准，并记录受影响行为和残余风险。

事件顺序、生命周期回调、重试/取消语义和 checkpoint 投影即使导出声明不变，也与
兼容性相关。它们需要行为测试、契约覆盖范围内的一致性向量更新、发布说明和受影响
范围的消费者验证。不能仅因 `api/` 未变就把补丁归类为无行为变化。

## 弃用

1. 在声明的 doc comment 和 `CHANGELOG.md` 中标记弃用。
2. 旧声明至少保持一个次要版本的可用性。
3. 记录替代方案和迁移路径。
4. 仅在下一个主版本移除；安全原因需要更快移除时，必须在发布说明中记录。

弃用声明在移除前仍受兼容承诺保护。不得静默改变其行为。

## 可选模块规则

- 可选模块标签为 `adapters/<name>/vX.Y.Z`。
- 不得移动或复用已有模块标签。
- 在模块 `go.mod` 中声明最低兼容核心版本。
- 提供商 Core 不进入核心模块。
- 提供商或协议变化时，模块可以独立发布。
- 适配器兼容性针对声明的核心版本和已发布 consumer 模块测试。

## 多语言 Core

`spec/` 树是 Python、TypeScript 和 Java Core 的规范契约。Go 仍是参考实现。

- `spec/SPEC_VERSION` 独立于 Core 版本，对契约进行版本化。
- 每个 Core 声明其实现的 `SPEC_VERSION`，并独立版本化。
- wire 变更（JSON 字段名与大小写、事件类型、stream kind、插件 Manifest v1 与
  信封、错误码）对所有 Core 都是破坏性变更。
- 行为变更需要更新一致性向量。向后兼容的行为变更以 Core 次要版本发布；改变
  文档化有效输入、文档化默认值或已承诺行为时，遵循本页兼容性规则，可能需要
  主版本或显式兼容路径。
- Core 处于 `0.x` 时，破坏性源码或行为变更需要次要版本和迁移说明；补丁版本不得
  静默破坏文档化有效用法。无论 Core 版本如何，wire 变更仍需同步 `spec/`。
- 源码 API 一对一映射，名称符合语言习惯；一致性记录在 `spec/parity.md`。
- 任何 Core 不得实现 Go 参考实现尚不具备的契约能力。
- 改变文档化 wire 行为的 `pkg/...` 变更必须在同一次变更中更新 `spec/`。
- Go 结构体的可选字段加法规则不能单独授权在共享 `spec/wire/` 中新增字段。
  遵循 [`spec/README.md`](https://github.com/axisvela/praxo-core/blob/main/spec/README.md)
  的规范规则。若已有消费者拒绝未知字段、现有向量失败或行为变化，共享 Wire 加法属于
  破坏性变更。可选 Profile 不能绕过该审查。
- implemented、proposed、experimental、verified 等状态词见
  [契约与证据状态](contract-status.md)，不替代 `spec/parity.md` 的覆盖标签。

### 稳定性阶段

Core 实现可以在尚未发布 `1.0` 前声明稳定 API；承诺范围由声明的源码和包范围
决定，而不是版本号。以下规则按实现分别适用，而不是按语言矩阵整体适用：

- `0.x`：破坏性源码或行为变更需要次要版本和迁移说明；补丁版本不得静默破坏
  文档化有效用法。
- `1.x` 及以后：
  - 补丁版本只有在满足本页“行为与校验变更”中的证据规则时，才可修正行为；
  - 向后兼容的加法属于次要版本；
  - 改变文档化有效输入、文档化默认值、事件顺序、生命周期语义或 wire 行为，
    需要主版本或文档化的可选兼容路径。
- `SPEC_VERSION` 独立于任何 SDK 版本。
- 语言矩阵中的 `complete` 只表示声明范围内的契约一致性，不提升版本、不表示
  包已发布，也不改变上述规则。

## 发布门禁

### SDK 1.0 准入 {#sdk-1-0-readiness}

项目进入维护导向。独立版本化的 `0.x` Core SDK 分别迈向 `1.0`，Go 保持现有 `v2` 模块线。
维护导向不声明任何 SDK 已就绪，也不改变尽力支持政策。清单用于所选 SDK，不作为全组合
同步发布门禁。

唯一准入清单为 [SDK 稳定性验收](../../contributing/sdk-stability.md) 的 STAB-01 至 STAB-09，
覆盖范围、治理、错误、生命周期、API、运行时、制品、交付和维护。候选审查先于发布；
实际取得的发布制品另做后续验收。源码标签或 `complete` 成熟度不是批准。未就绪 SDK
保留 `0.x` 并遵循既有兼容规则。广泛采用、独立复现与生产部署是独立里程碑，不是范围
明确的 `1.0` 的统一前置条件，也不隐含生产安全认证。

### 既有发布检查 {#existing-release-checks}

候选版本必须通过：

- `api/` 快照与差异审查
- 根模块 test、vet、build、race、fuzz、staticcheck 和 govulncheck
- 独立适配器 test、vet 和 build
- 无本地 `replace` 的已发布 consumer 测试
- 每个已发布 Core 的 `spec/` 一致性向量和一致性 linter
- 严格文档构建
- `CHANGELOG.md`、`VERSION`、兼容说明和发布说明已更新
- 发布工作流生成 SBOM 和校验和

## 如何审查变更 {#_14}

合并前回答：

1. 哪些导出声明发生变化？
2. 变更是加法、行为变化还是破坏性变更？
3. 是否影响现有接口方法集？
4. 无键结构体字面量是否失效？
5. JSON 标签、事件类型、stream kind 或插件字段是否变化？
6. 默认值或校验规则是否收紧？被拒绝的输入在此前文档化契约下是否有效？
7. 是否有 API 快照差异和 consumer 测试覆盖？
8. 是否需要弃用期？
9. 可选模块是否需要新标签？
10. 发布说明是否写明该变更没有证明什么？

## 相关文档 {#_15}

- [兼容性](version-compatibility.md)
- [API 冻结清单](api-stability.md)
- [发布流程](../release/releasing.md)
- [事件 schema](../../reference/events.md)
- [插件编写](../../guides/plugins.md)
- [插件信任与 SBOM](../../security/plugin-trust.md)

## 无版本 API 命名（`contract04` 迁移计划）

2027-01-01 记录：用契约版本命名公共 API（`contract04` 及 `*04*` 符号）是设计失误。契约版本表示共享规范基线，不是永久包标识；`0.5.0` 绑定已经在复用这套 `0.4.0` 表面。

后续约束：
1. **新增公共名称禁止带版本数字。** 新包、模块、命名空间、类、函数和方法不得嵌入契约版本数字（`04`、`05`、`0_5` 等），不创建 `contract05`。
2. **受治理委派规范名：** 统一采用无版本 `governed_delegation` 语义，按语言惯例书写（Go 包/模块 `governeddelegation`，snake_case 语言 `governed_delegation`，camelCase 模块/函数 `governedDelegation`，PascalCase 类型 `GovernedDelegation`）。`contract04` 委派入口改为兼容重导出/别名。
3. **其余 `0.4.0` 组件保持分离：** 可移植配置与 MCP 迁入各自无版本配置/MCP 命名空间，不并入委派命名；其余公开 `*04*` 符号在所属领域提供无版本等价名。
4. **先兼容、后退役顺序：** 在各实现下一合适 minor 版本提供经测试的无版本 facade（Go v2 变更仍遵守 Go v2 兼容政策；未经正常评审不扩大冻结的 `pkg/...` 根目录），facade 可用后文档、示例、`REGISTRY`/`llms` 默认入口立即切换为无版本名，并把带版本数字的旧名标为已弃用别名、写明计划移除版本策略。别名移除只发生在符合兼容政策的破坏性版本（新 Go major 线，或按 `0.x` 规则做有迁移说明的 minor 递增），绝不改写已发布 tag 或不可变注册表制品。

