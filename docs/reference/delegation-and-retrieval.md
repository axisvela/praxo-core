# Delegation and Retrieval Seams

These are optional adapter seams. They do not add a durable worker service, a
vector database, or new Core wire contracts.

## Delegation

A subagent manager owns local child runs:

- Modes: `isolated` starts with only the request; `fork` carries the parent
  message history.
- States: `queued`, `running`, `completed`, `failed`, `canceled`.
- Operations: launch, check, wait, optional mid-flight update, and cancel.
- Cancellation is local. It is not proof that remote work stopped.
- A terminal state is final for the local task; it is not an exactly-once or
  durable execution guarantee.
- The manager does not enforce parent-to-child policy, tool-scope, budget, or
  recursion-depth narrowing. The runner must derive the child scope from trusted
  parent context and must not let the child widen it. Policy, tool scope, and
  final-argument reauthorization stay in the child agent configuration.

The Go reference keeps shared delegation DTOs in `pkg/agent/delegation` and
exposes the public governed delegation engine in
`pkg/agent/governeddelegation` (`New`, `NewManager`, `Node`, `Manager`,
`Handle`, `Limits`, `ParseLimits`), also re-exported by `contract04`. The
legacy ungoverned `SubagentManager` symbols were removed on 2026-12-30 under
the narrow named exception in
[compatibility policy](../project/status/compatibility-policy.md#legacy-subagentmanager-removal-exception-2026-12-30);
`adapters/multiagent.Supervisor` manages its runner workers directly. Python provides
`praxo.delegation.SubagentManager` with an async runner seam; TypeScript
provides `src/delegation.ts` `SubagentManager`; Java provides
`agent.delegation.SubagentManager`; Rust provides
`delegation::SubagentManager`; C# provides
`Praxo.Core.Delegation.SubagentManager`; R provides a synchronous
`subagent_run` seam without an asynchronous manager; Ruby provides
`Delegation::SubagentManager`; PHP provides a synchronous
`SubagentManager::run` seam; Elixir provides `Praxo.SubagentManager`; Lua, C,
C++, Fortran, Haskell, OCaml, Swift, Dart, Perl, D, Delphi/Free Pascal, Objective-C, Nim, V, Zig, Julia, MATLAB/Octave, Erlang, and COBOL provide synchronous seams; PowerShell wraps the C# manager. Other
implementations do not have an in-tree delegation manager yet.

### TypeScript/Python/Java/Rust/C#/Ruby/Elixir cancellation migration

The TypeScript and Python source implementations now share a private local
lifecycle kernel between the legacy manager and the `contract04` manager.
`cancel` requests cancellation; it is not an exit acknowledgement. A queued
task can finish `canceled` without entering the runner. A running task remains
`running` until its runner settles, then finishes `canceled` without publishing
late output. An already completed or failed task keeps its terminal snapshot.

Use an explicit timeout when waiting. A timeout means the wait is incomplete,
not that the runner was stopped; callers that previously relied on immediate
legacy `wait` completion must migrate. Python requests cooperative task
cancellation; a coroutine can suppress it. The TypeScript legacy runner has no
cancel-signal seam and cannot be force-stopped by this manager.

Java `SubagentManager` follows the same request semantics for its legacy
manager: queued cancellation skips the runner, running cancellation signals the
cooperative `BooleanSupplier` seam and keeps `running` until the runner settles,
late output or errors do not replace `canceled`, terminal snapshots are
preserved, and `update` rejects after a cancel request. `CompletableFuture`
cancellation does not interrupt the runner thread, so callers must bound
`wait` and runners must observe the cancellation supplier. No governed Java
manager behavior or cross-language governance claim changes with this local
lifecycle correction.

Rust `SubagentManager` and C# `SubagentManager` apply the same request semantics:
queued cancellation skips the runner when it occurs before start; a running
task remains `running` after cancel until the runner returns, then becomes
`canceled` with late output or errors discarded; terminal snapshots are
preserved; updates reject after a cancel request. Their legacy runner seams do
not receive a cancellation signal, so the manager cannot force-stop a runner;
callers must bound wait timeouts. These are local lifecycle corrections and do
not change governed delegation or cross-language governance claims.

Ruby `Delegation::SubagentManager` applies the same request semantics: queued
cancellation skips the runner, running cancellation keeps `running` until the
runner returns, late output or errors become `canceled` without publication,
terminal snapshots are preserved, and updates reject after a cancel request.
Its legacy runner also has no cancel-signal seam and cannot be force-stopped.

Elixir `Praxo.SubagentManager` stops the runner process with `:kill` and only
records `canceled` after observing the process exit, or on completion raced
with a cancel request while suppressing late output or errors. If the exit
cannot be observed within the local 30-second observation window, the task
remains non-terminal rather than claiming cancellation confirmation. Terminal
snapshots are preserved. These are local lifecycle corrections and do not
change governed delegation or cross-language governance claims.

The governed manager releases canceled queued slots without refunding cumulative
`childRuns`. Its bounded `close` reports incomplete while entered work is still
active. This is local lifecycle evidence, not remote stop, rollback, effect
certainty or a durable audit record. These safety corrections add no wire
fields, states or public API symbols and do not change the frozen `0.4.0`
artifacts. They require release/migration review before publication; they are
not claims about previously published packages or other languages. The legacy
entry still does not inherit governance: sharing lifecycle code does not make it
equivalent to the governed entry.

## Retrieval

A retriever seam maps a query and limit to documents:

- `Document`: id, content, optional metadata, optional score.
- `Retriever`: retrieve query/limit and return documents.
- A function adapter is sufficient for local or caller-owned retrieval.

The Go reference is `pkg/retriever`. Python provides `praxo.retriever` with
`Document`, `Retriever`, and `FuncRetriever`; TypeScript provides
`src/retriever.ts` with the same shapes; Java provides `retriever.Document` and
`retriever.Retriever`; Rust provides `retriever::Document` and `Retriever`; C#
provides `Praxo.Core.Retriever.Document` and `Retriever`; R provides
`document` and `retriever_retrieve`; Ruby provides `Document` and
`FuncRetriever`; PHP provides `Document`, `Retriever`, and `FuncRetriever`;
Elixir provides `Praxo.Document` and `Praxo.FuncRetriever`; Lua provides
`document` and `retriever_retrieve`; C provides `PxDocument` and `PxRetriever`;
C++ provides `Document` and `Retriever`; Fortran provides `document` and
`retriever`; Haskell provides `Praxo.Retriever.Document` and `Retriever`; OCaml
provides `document` and `retrieve_documents`; Swift provides `Document`, `FuncRetriever`, and `retrieveDocuments`; Dart provides `Document`, `FuncRetriever`, and `retrieveDocuments`; Perl provides `document`, `func_retriever`, and `retrieve_documents`; D provides `Document`, `Retriever`, `FuncRetriever`, and `retrieveDocuments`; Delphi provides `TPraxoDocument`, `TPraxoRetriever`, and `PraxoRetrieveDocuments`; Objective-C provides `PXDocument`, `PXRetriever`, and `PXRetrieveDocuments`; Nim provides `Document`, `Retriever`, `FuncRetriever`, and `retrieveDocuments`; V provides `Document`, `Retriever`, `FuncRetriever`, and `retrieve_documents`; Zig provides `retriever.Document`, `retriever.Retriever`, and `retriever.retrieveDocuments`; Julia provides `Document`, `FuncRetriever`, and `retrieve_documents`; MATLAB and GNU Octave provide shared `praxo.document` and `praxo.retrieve_documents`; Erlang provides `praxo_retriever:document`, `func_retriever`, and `retrieve/3`; COBOL provides `praxo-retriever` over a caller-supplied callback. Other implementations do not have
an in-tree retriever yet.

Retrieval does not define an embedding model, vector store, ranking service, or
search-quality claim. Memory stores and context compaction remain separate Core
surfaces.

## Baseline Status

The canonical per-language list is the
[adapter status](../languages/adapter-status.md#delegation) and
[retriever](../languages/adapter-status.md#retriever) tables. Current evidence
is deterministic fixture or fake-runner coverage, not live worker or search
systems.

## Testing

Delegation tests cover launch, completion, failure, cancel, optional update,
unknown tasks, and validation. Retrieval tests cover the document shape,
query/limit forwarding, and the function seam.
