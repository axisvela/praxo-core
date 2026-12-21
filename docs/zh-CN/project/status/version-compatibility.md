# 兼容性

## 相关页面

- [兼容性政策](compatibility-policy.md)：定义政策决策。
- [路线图](../planning/roadmap.md)：公开兼容性承诺。
- [契约状态](contract-status.md)：当前实现状态。

## 版本管理

- `v2` 使用 `github.com/axisvela/praxo-core-go/v2` 模块路径。
- 尚未迁移的使用方仍可使用 v1。
- 在 `2.0.0` 迁移时，导出的 API 与 v1.7.0 在功能上一致；参见
  [v2 迁移](../release/migration-v2.md)。
- `2.1.0` 的变更是 `pkg/...` 之外的增量；导出的 `pkg/...` API 仍与 `2.0.0`
  一致。
- `2.2.0` 的变更是 `pkg/...` 之外的增量；导出的 `pkg/...` API 仍与 `2.1.0`
  一致。
- `2.3.0` 新增 `SubagentManager.Wait` 和 `SubagentManager.Prune`；其余导出
  `pkg/...` 声明不变。
- `2.3.1` 是补丁版本；导出 `pkg/...` API 与 `2.3.0` 相同。
- `2.3.2` 是补丁版本；导出 `pkg/...` API 与 `2.3.1` 相同。
- `2.5.0` 新增 `pkg/conformance` 包并加固 `pkg/vfs/localfs`；`2.5.1` 是补丁
  版本，导出 `pkg/...` API 与 `2.5.0` 相同，修正 PII 历史参数、执行清理、流
  完成、调度/formatter 行为与一致性门禁。
- `2.9.0` 是次版本发布，修正 Go 记忆召回角色；不改变导出的 `pkg/...` API 或
  共享 Wire 形状，`api/2.9.0.txt` 与 `api/2.8.0.txt` 相同。

- Go 保持 `v2.x.y` 模块线。独立 SDK 分别版本化，各 0.x SDK 按自身验收门禁
  向 1.0 推进，不同步改变整个框架的版本。
- PRAXOVELA 产品版本独立。
- 外部使用方声明支持的框架范围。
- 对独立 0.x SDK，1.0.0 前的破坏性变更需要次要版本升级与迁移说明；这不是 Go v2 的兼容规则。

### 版本流与 tag 命名空间

PRAXO-CORE 对相互独立的产物分别进行版本管理。某一版本流中的数字更大，不代表
另一版本流也更大。

| 版本流 | 版本来源 | tag 形式 | 示例 |
| --- | --- | --- | --- |
| praxo-core 公共部分 | `VERSION` | 根 `vX.Y.Z` | `v2.22.0` |
| Go 参考核心源码 | `language/go/VERSION` | 单仓库内 `go/vX.Y.Z` | `go/v2.22.0` |
| Go 参考核心模块 | `language/go/VERSION` | `axisvela/praxo-core-go` 上的 `vX.Y.Z` | `v2.22.0` |
| 契约规范 | `spec/SPEC_VERSION` | `spec/vX.Y.Z` | `spec/v0.3.0` |
| 独立 SDK | 各实现 | `<language>/vX.Y.Z` | `python/v0.17.0` |
| 可选适配器 | 各模块 `go.mod` | `adapters/<name>/vX.Y.Z` | `adapters/mcp/v0.4.0` |

- 根 `VERSION` 与根 `vX.Y.Z` tag 表示 praxo-core 公共部分版本，覆盖共享文档、
  仓库自动化、workflow、元数据与共享契约集成；根 tag 不代表 Go 模块版本。
- Go 源码位于 `language/go/`，在规范单仓库中独立使用 `go/vX.Y.Z` 源码 tag。
  `github.com/axisvela/praxo-core-go/v2` 由 `axisvela/praxo-core-go` 仓库发布，
  该仓库的模块 tag 仍为无前缀 `vX.Y.Z`，以满足 Go 模块代理解析要求。
- `2.20.0` 及之前的根 tag 同时是历史 Go 源码 tag；既有 tag 不可移动。新的 Go
  源码发布使用 `go/` 命名空间，避免与根 tag 混淆。
- 契约独立版本化，可先于 Go 发布推进。每个处于 active 的 `SPEC_VERSION` 都有
  对应的 `spec/vX.Y.Z` tag。
- 注册表版本可滞后于源码 tag；语言矩阵记录各实现的当前源码 tag 与注册表状态。
- `python -m scripts.checks.check_version_tags` 根据 `VERSION`、
  `language/go/VERSION`、`SPEC_VERSION` 与注册表元数据校验根、Go 源码和契约
  命名空间；`--no-tags` 只校验文件而不要求本地 tag。

不存在统一的“产品版本”。使用 `spec/implementation-bindings.json` 将某个 SDK
源码发布映射到它所实现的契约版本。

### 文档版本策略

公共文档不单独使用语义化版本。站点从 `main` 构建，描述当前源码。按版本的行为
由以下内容记录：

- Go 核心的 `docs/releases/X.Y.Z.md` 发布说明；
- 语言矩阵与发布索引记录的 SDK 版本和注册表状态；
- `spec/SPEC_VERSION` 与本兼容矩阵记录的契约版本。

若需长期支持旧安装版本，应增加日期化文档快照或版本选择器，而不是新增
`docs/vX.Y.Z` 版本流；文档版本本身不承载兼容契约。

## 2.9.0 的记忆召回变更

Go `2.9.0` 将 `Recall` 结果从 system 角色移到 user 数据块，使用 `73da5139`
记录的修复。已发布 `2.8.0` 不包含该变更，不新增公共 API 或共享 Wire 形状；
其他 SDK 需单独审计行为。

使用召回的消费者需复核模型请求快照和依赖角色的自定义压缩。历史记录无需重写，缺少
来源元数据时显示 `unknown`；存储中的 trust 标签不能给召回内容提权。可信应用指令
应与召回内容分离，不应恢复模型或外部文本的 system 权威。此修复只移除角色抬升，
不防止所有提示注入。需要更严格边界的应用应自行组装上下文或关闭自动召回。

## 使用方矩阵

| 使用方 | 预期集成方式 |
| --- | --- |
| PRAXOVELA | 嵌入框架基础能力；仍为 AGPL |
| AKROVELA | 通过产品侧适配器嵌入框架基础能力；仍为 AGPL |
| 外部产品 | 直接实现接口 |

## API 稳定性

导出的接口是稳定表面。具体适配器和内部辅助函数可能在次要版本之间变化。

历史 Go 迁移：`0.16.0` 中添加的规范包路径是 `pkg/toolcall`、`pkg/formatter` 和
`pkg/tool/jsonschema`。之前的路径（`pkg/output`、`pkg/format`、
`pkg/tool/schema`）是废弃别名。PRAXOVELA 已在 `0.16.0` 完成迁移；
这些别名已在 Go `1.0.0` 中移除，详见
[API 冻结清单](api-stability.md)。

冻结的插件 v1 表面包括：

- Manifest v1（`pkg/plugin.ParseManifest`）
- 契约类型与 `Host.Invoke` 边界
- 生命周期转换表
- 受保护的 `AdapterRegistry`
- 进程/WASM 线格式信封
- 契约级 TCK

物化、签名验证、SBOM/证据、信任存储和滚动更新归产品所有，可以独立演进。

## 多语言 Core 兼容性

Python、TypeScript 和 Java Core 共享 `spec/` 中的契约，并独立版本化。规则如下：

- wire 契约在各语言中完全相同。重命名 JSON 字段、事件、stream kind 或插件信封
  字段对所有 Core 都是破坏性变更。
- 源码 API 一对一映射，但使用各语言惯用名称。
- 每个 Core 声明其实现的 `spec/SPEC_VERSION`。
- 任何 Core 不得实现 Go 参考实现尚不具备的契约能力。
- Core 版本不隐含 Go 模块版本，反之亦然。

Go 表面仍受上述 `v2` 规则约束。多语言 Core 是增量包，不改变 Go 模块路径或
`pkg/...` 冻结。

参见[多语言 Core 设计](../../contributing/core-design.md)和
[Core 支持政策](../../languages/support.md)。

## 兼容性测试

每个使用方应维护：

- 编译期接口一致性
- Agent 循环的冒烟测试
- 策略拒绝测试
- 事件 Sink 测试
- 使用记忆适配器时的记忆适配器测试
- 使用插件宿主时通过 `pkg/plugin/tck` 进行的一致性测试
