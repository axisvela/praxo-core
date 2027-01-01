# 委派与检索 Seam

这些是可选适配器 seam，不新增持久化 worker 服务、向量数据库或 Core wire 契约。

2027-01-01 核对源码边界。`contract04` 是保留的引擎名称，不是活动契约版本：
30 个活动 Core 实现绑定 `0.5.0`，COBOL 保留 `0.4.0`。
源码覆盖不等于所有当前注册表制品或远端 worker 集成都已验收。

## 委派

全部 31 个 Core 实现通过带版本号的 `contract04` 引擎提供受治理委派：策略继承、收窄且冻结的工具范围、共享 `childRuns`/`modelCalls`/`toolCalls` 预算、不可重置深度、取消作为请求直到 runner 退出、抑制迟到结果，以及有界 `close`。

共享的 `SubagentMode`、`SubagentStatus`、`SubagentRequest`、`SubagentResult`、`SubagentTask`、`SubagentRunner`、`ControllableRunner` 与 update-unsupported 契约继续保留，供兼容层和适配器使用。这些 DTO/runner seam 本身不强制父子策略、工具范围、预算或递归深度收窄。

旧版非受治理命名 `SubagentManager` 已于 2026-12-30 从 Go（`pkg/agent/delegation.SubagentManager`、`NewSubagentManager` 与 `pkg/agent` 别名）依据[兼容性策略](../project/status/compatibility-policy.md#legacy-subagentmanager-removal-exception-2026-12-30)中的窄命名例外移除，并从 Python、TypeScript、Java、Rust、C#、PowerShell、PHP、Swift、D、Dart、Delphi、Elixir、Ruby、V 移除（详见各语言迁移变更日志）。Go 参考实现将共享 DTO 保留在 `pkg/agent/delegation`，将公开受治理引擎放在 `pkg/agent/governeddelegation`（`New`、`NewManager`、`Node`、`Manager`、`Handle`、`Limits`、`ParseLimits`），并由 `contract04` 复用；`adapters/multiagent.Supervisor` 直接管理 runner worker。其余 16 个实现只提供同步 helper seam（例如 `subagent_run`），不存在命名 manager；这些 helper seam 按文档保留，不属于受治理委派。

### 旧版取消与移除迁移

已移除的旧管理器在历史版本中修复了本地生命周期语义（排队派发前取消、运行中取消保持 `running` 直到 runner 退出、终态快照保留、丢弃迟到输出）。这些旧类在当前源码中已不存在；调用方必须迁移到 `contract04` 受治理委派，或在仅有同步 helper 的实现中保留文档化的非受治理 seam 并在应用边界提供治理。受治理委派释放已取消的排队槽位但不退还累计 `childRuns`；有进入中的工作时，有界 `close` 报告未完成。这些是本地生命周期边界，不证明远程已停止、回滚、效果确定性或持久审计记录。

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
