# 委派与检索 Seam

这些是可选适配器 seam，不新增持久化 worker 服务、向量数据库或 Core wire 契约。

2027-01-01 核对源码边界。活动契约是 `0.5.0`（30 个活动 Core 源码绑定，COBOL 为 `0.4.0`），
没有 `contract05` 包；`contract04` 只是 `0.4.0` 时期保留的命名空间别名之一，不是所有语言唯一的引擎名。
带 `04` 的命名已列入[roadmap P0 无版本迁移计划](../project/planning/roadmap.md)。
源码覆盖不等于所有当前注册表制品或远端 worker 集成都已验收。

## 委派

受治理委派（DELEG4-01..06：策略继承、收窄且冻结的工具范围、共享 `childRuns`/`modelCalls`/`toolCalls` 预算、不可重置深度、取消/台账规则）在源码层面对全部 31 个 Core 实现均有声明：30 个活动 Core 绑定 `0.5.0` 并复用该保留组件，COBOL 在受支持的 `0.4.0` 绑定下提供 `praxo-contract04-delegation`。**入口符号不统一叫 `contract04`**：例如 Go 主入口为无版本 `pkg/agent/governeddelegation`（`contract04` 也重导出），R 为 `governed_delegation`/`delegation04_submit`，C 为 `px_deleg04_manager_*`，Fortran 为 `praxo_contract04_delegation_*`，Nim 为 `newDelegation04`，MATLAB/Octave 为 `praxo.delegation04_manager`；部分实现采用串行准入或原生线程 worker，而非统一异步 manager 对象。逐语言真实符号见[委派矩阵](../languages/adapter-status.md)。源码声明不等于所有当前注册表包均已包含该版本入口。

共享的 `SubagentMode`、`SubagentStatus`、`SubagentRequest`、`SubagentResult`、`SubagentTask`、`SubagentRunner`、`ControllableRunner` 与 update-unsupported 契约继续保留，供兼容层和适配器使用。这些 DTO/runner seam 本身不强制父子策略、工具范围、预算或递归深度收窄。

旧版非受治理命名 `SubagentManager` 已于 2026-12-30 从 Go（`pkg/agent/delegation.SubagentManager`、`NewSubagentManager` 与 `pkg/agent` 别名）依据[兼容性策略](../project/status/compatibility-policy.md#legacy-subagentmanager-removal-exception-2026-12-30)中的窄命名例外移除，并从 Python、TypeScript、Java、Rust、C#、PowerShell、PHP、Swift、D、Dart、Delphi、Elixir、Ruby、V 移除（详见各语言迁移变更日志）。Go 参考实现将共享 DTO 保留在 `pkg/agent/delegation`，将公开受治理引擎放在 `pkg/agent/governeddelegation`（`New`、`NewManager`、`Node`、`Manager`、`Handle`、`Limits`、`ParseLimits`），并由 `contract04` 重导出；`adapters/multiagent.Supervisor` 直接管理 runner worker。其他语言同样有各自的治理委派入口（详见矩阵），部分以模块级函数、队列/句柄接口或串行 worker 暴露，而不一定命名为异步 `Manager` 类。各语言保留的低层裸 `subagent_run` / `SubagentRunner` DTO seam 本身不提供治理，调用方若直接绕过治理引擎使用该低层 seam，必须自行在应用边界提供治理。

### 旧版取消与移除迁移

已移除的旧管理器在历史版本中修复了本地生命周期语义（排队派发前取消、运行中取消保持 `running` 直到 runner 退出、终态快照保留、丢弃迟到输出）。这些旧类在当前源码中已不存在；调用方必须迁移到该语言的受治理委派入口（优先使用无版本 `governed_delegation` 入口；迁移完成前也可使用文档列出的 `contract04` 兼容入口），不要把裸 `subagent_run` helper 当作受治理引擎。受治理委派释放已取消的排队槽位但不退还累计 `childRuns`；有进入中的工作时，有界 `close` 报告未完成。这些是本地生命周期边界，不证明远程已停止、回滚、效果确定性或持久审计记录。

## 检索

Retriever seam 将 query 和 limit 映射为 documents：

- `Document`：id、content、可选 metadata、可选 score。
- `Retriever`：retrieve query/limit 并返回 documents。
- Function adapter 足以支持本地或调用方自有检索。

Go 参考为 `pkg/retriever`。Python 提供 `praxo.retriever` 的 `Document`、
`Retriever` 和 `FuncRetriever`；TypeScript 提供 `src/retriever.ts` 的同名形状；
Java 提供 `retriever.Document` 和 `retriever.Retriever`；Rust 提供
`retriever::Document` 和 `Retriever`；C# 提供
`Praxo.Core.Retriever.Document` 和 `Retriever`；R 提供 `document` 和
`retriever_retrieve`；Ruby 提供 `Document` 和 `FuncRetriever`；PHP 提供
`Document`、`Retriever` 和 `FuncRetriever`；Elixir 提供 `Praxo.Document` 和
`Praxo.FuncRetriever`；Lua 提供 `document` 和 `retriever_retrieve`；C 提供
`PxDocument` 和 `PxRetriever`；C++ 提供 `Document` 和 `Retriever`；Fortran 提供
`document` 和 `retriever`；Haskell 提供 `Praxo.Retriever.Document` 和
`Retriever`；OCaml 提供 `document` 和 `retrieve_documents`；Swift 提供
`Document`、`FuncRetriever` 和 `retrieveDocuments`；Dart 提供 `Document`、
`FuncRetriever` 和 `retrieveDocuments`；Perl 提供 `document`、`func_retriever`
和 `retrieve_documents`；D 提供 `Document`、`Retriever`、`FuncRetriever` 和
`retrieveDocuments`；Delphi 提供 `TPraxoDocument`、`TPraxoRetriever` 和
`PraxoRetrieveDocuments`；Objective-C 提供 `PXDocument`、`PXRetriever` 和
`PXRetrieveDocuments`；Nim 提供 `Document`、`Retriever`、`FuncRetriever` 和
`retrieveDocuments`；V 提供 `Document`、`Retriever`、`FuncRetriever` 和
`retrieve_documents`；Zig 提供 `retriever.Document`、`retriever.Retriever` 和
`retriever.retrieveDocuments`；Julia 提供 `Document`、`FuncRetriever` 和
`retrieve_documents`；MATLAB 和 GNU Octave 提供共享 `praxo.document` 和
`praxo.retrieve_documents`；Erlang 提供 `praxo_retriever:document`、
`func_retriever` 和 `retrieve/3`；COBOL 提供基于调用方 callback 的
`praxo-retriever`。其他实现尚无 in-tree retriever。

检索不定义 embedding model、vector store、ranking service 或搜索质量承诺。
Memory store 和 context compaction 仍是独立的 Core 表面。

## 基线状态

权威逐语言列表见 [adapter status](../languages/adapter-status.md) 和
[retriever](../languages/adapter-status.md) 表。当前证据是确定性
fixture 或 fake-runner 覆盖，不是 live worker 或真实搜索系统。

## 测试

Delegation 测试覆盖 launch、完成、失败、取消、可选 update、未知任务和校验。
Retrieval 测试覆盖 document 形状、query/limit 转发和 function seam。
