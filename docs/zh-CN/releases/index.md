# 版本总览


当前框架核心版本为 `2.24.0`。根公共部分当前版本为 `2.24.0`（GitHub Latest，根标签 `v2.24.0`）；Go 源码与 Go 模块发布镜像 `axisvela/praxo-core-go` 当前发布版本为 `2.26.0`（单仓库标签 `go/v2.26.0`、模块标签 `v2.26.0`）。
[兼容政策](../project/status/compatibility-policy.md)。Core 和适配器独立版本化，分别见
[Core 支持政策](../languages/support.md)和[适配器目录](../integrations/index.md)。

根 `VERSION` 与根 `vX.Y.Z` 标签为 praxo-core 公共部分版本；Go 源码发布在单仓库中使用 `go/vX.Y.Z`。`2.20.0` 源码发布将 Go 参考实现迁移到 `language/go/`，模块路径 `github.com/axisvela/praxo-core-go/v2` 保持不变。可选 KELIVELA 模块的独立发布缺口和已移除
provider 的迁移与根发布分开处理。

GitHub **Latest Release** 仅代表根 praxo-core 公共部分发布（`vX.Y.Z`）。Go 源码发布在单仓库中使用 `go/vX.Y.Z`；Go 模块发布位于 `axisvela/praxo-core-go`。语言与适配器发布不得替换根 Latest 入口。
各注册表版本见[语言发布索引](../languages/registry-status.md)，源码标签和声明能力见
[语言实现目录](../languages/index.md)。发布时间先后不表示共享版本线。

| 核心版本 | 发布说明 |
| --- | --- |
| 2.24.0 | **已发布** [契约 0.4.0 激活与限定范围的治理、配置、委派](2.24.0.md) |
| 2.27.0 | **预备** [预备源码说明：执行关联包与公开受治理委派引擎](2.27.0.md) |
| 2.26.0 | **Go 源码/模块已发布** [中文 README 覆盖与各语言发布](2.26.0.md) |
| 2.25.0 | **source tagged** [公开配置/MCP 与委派入口；0.4.0 交付快照](2.25.0.md) |
| 2.23.0 | **released** [治理提案、Skill 信任边界与可移植配置 MCP](2.23.0.md) |
| 2.22.0 | **released** [有界事件脱敏与 OpenTelemetry 指标投影](2.22.0.md) |
| 2.21.1 | **source tagged** [发布制品路径修复与 Go 源码补丁](2.21.1.md) |
| 2.21.0 | **source tagged** [可移植 pattern、取消与执行契约收敛](2.21.0.md) |
| 2.20.0 | **released** [Go 模块迁移与镜像发布](2.20.0.md) |
| 2.19.1 | **source tagged** [发布对齐与运行时修复](2.19.1.md) |
| 2.19.0 | **source tagged** [Core 缺口完成与执行证据](2.19.0.md) |
| 2.18.0 | **source tagged** [安全与代码质量加固](2.18.0.md) |
| 2.17.0 | **source tagged** [可移植配置加固与发布自动化](2.17.0.md) |
| 2.16.0 | [可移植配置加载器](2.16.0.md) |
| 2.15.0 | **source tagged**；[契约 0.3.0 激活与默认治理执行](2.15.0.md) |
| 2.14.0 | [KELIVELA 边界与根行为修复](2.14.0.md) |
| 2.13.0 | [审批绑定执行、重定向与插件边界](2.13.0.md) |
| 2.12.0 | [VFS 限制、调度非阻塞控制与中间件修正](2.12.0.md) |
| 2.11.3 | [场景教程与参考应用 README](2.11.3.md) |
| 2.11.2 | [Registry 证据与发布元数据刷新](2.11.2.md) |
| 2.11.1 | [Go 参考 README 修正](2.11.1.md) |
| 2.11.0 | [参考应用与示例目录刷新](2.11.0.md) |
| 2.10.0 | [Provider Streaming and Process Plugin Hosts](2.10.0.md) |
| 2.9.0 | [记忆召回信任边界](2.9.0.md) |
| 2.8.0 | [安全默认值、HITL 与 checkpoint 示例](2.8.0.md) |
| 2.7.0 | [长运行操作与集成配方](2.7.0.md) |
| 2.6.0 | [经过验证的消费者路径与执行正确性证据](2.6.0.md) |
| 2.5.2 | [Rooted VFS 与受治理参考证据](2.5.2.md) |
| 2.5.1 | [安全与行为修正](2.5.1.md) |
| 2.5.0 | [conformance 包与 VFS 加固](2.5.0.md) |
| 2.4.0 | [流式 quickstart、MCP 示例与记忆召回基准](2.4.0.md) |
| 2.3.6 | [formatter 运行时与可变状态修复](2.3.6.md) |
| 2.3.5 | [scheduler 等待 in-flight dispatch](2.3.5.md) |
| 2.3.4 | [JSON Schema 语义与 HTTP 失败路径测试](2.3.4.md) |
| 2.3.3 | [最终工具授权与发布门禁](2.3.3.md) |
| 2.3.2 | [变更与升级说明](2.3.2.md) |
| 2.3.1 | [变更与升级说明](2.3.1.md) |
| 2.3.0 | [变更与升级说明](2.3.0.md) |
| 2.2.0 | [变更与升级说明](2.2.0.md) |
| 2.1.0 | [变更与升级说明](2.1.0.md) |

更早记录见[完整变更日志](https://github.com/axisvela/praxo-core/blob/main/CHANGELOG.md)，
工件验证规则见[发布要求](../project/release/releasing.md)。
