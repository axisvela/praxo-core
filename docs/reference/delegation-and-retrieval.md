# Delegation and Retrieval Seams

These are optional adapter seams. They do not add a durable worker service, a
vector database, or new Core wire contracts.

Source-boundary review: 2027-01-01. Active `SPEC_VERSION` is `0.5.0` (30 active Core
source bindings; COBOL is on `0.4.0`). There is no `contract05` package: `contract04`
is one retained historical namespace label, not the universal engine symbol across
languages. Version-numbered names are tracked for early versionless replacement in
the [roadmap](../project/planning/roadmap.md#current-priorities).

## Delegation

Governed delegation (DELEG4 policy inheritance, narrowed frozen tool scope, shared
`childRuns`/`modelCalls`/`toolCalls` budgets, immutable depth, cancellation and ledger
rules) is claimed in source across all 31 Core implementations: 30 bind `0.5.0` and
retain the `0.4.0` component surface, and COBOL binds `0.4.0`. Entry symbols vary:
Go `pkg/agent/governeddelegation` (also re-exported by `contract04`), R `governed_delegation`
and `delegation04_submit`, C `px_deleg04_manager_*`, Fortran `praxo_contract04_delegation_*`,
Nim `newDelegation04`, MATLAB/Octave `praxo.delegation04_manager`, and others (serial
admission and native worker forms included). See the [delegation matrix](../languages/adapter-status.md).
Source claims do not mean every current registry package already contains the entry.

Shared `SubagentMode`, `SubagentStatus`, `SubagentRequest`, `SubagentResult`,
`SubagentTask`, `SubagentRunner`, `ControllableRunner`, and update-unsupported
contracts remain for compatibility and adapters. These DTO/runner seams do not
enforce parent-to-child policy, tool-scope, budget, or recursion-depth narrowing
by themselves.

The legacy ungoverned named `SubagentManager` managers were removed on
2026-12-30 from Go (`pkg/agent/delegation.SubagentManager`,
`NewSubagentManager`, and `pkg/agent` aliases) under the narrow named exception
in [compatibility policy](../project/status/compatibility-policy.md#legacy-subagentmanager-removal-exception-2026-12-30),
and from Python, TypeScript, Java, Rust, C#, PowerShell, PHP, Swift, D, Dart,
Delphi, Elixir, Ruby, and V as documented in their migration changelogs. The Go
reference keeps shared DTOs in `pkg/agent/delegation` and exposes the public
governed engine in `pkg/agent/governeddelegation` (`New`, `NewManager`, `Node`,
`Manager`, `Handle`, `Limits`, `ParseLimits`), also re-exported by `contract04`;
`adapters/multiagent.Supervisor` manages its runner workers directly. Other languages
likewise expose governed delegation entry points (some as module functions, queue/handle
APIs or serial workers rather than an async `Manager` class). Low-level bare `subagent_run`
and `SubagentRunner` DTO seams retained for compatibility do not provide governance by
themselves; callers bypassing a governed engine must supply governance at the application boundary.

### Legacy cancellation and removal migration

The removed legacy managers had local lifecycle fixes documented in earlier
releases (queued cancellation before runner start, running cancellation kept
`running` until runner exit, terminal snapshots preserved, late output
discarded). Those legacy classes no longer exist in current source; callers must
migrate to the language's governed delegation entry point (prefer the versionless
`governed_delegation` entry where available, or the documented `contract04` compatibility
alias during migration) rather than treating a bare `subagent_run` helper as governed. Governed delegation releases canceled queued slots
without refunding cumulative `childRuns`, and bounded `close` reports incomplete
while entered work is still active. These are local lifecycle boundaries, not
remote stop, rollback, effect certainty, or a durable audit record.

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
[adapter status](../languages/adapter-status.md) and
[retriever](../languages/adapter-status.md#retriever) tables. Current evidence
is deterministic fixture or fake-runner coverage, not live worker or search
systems.

## Testing

Delegation tests cover launch, completion, failure, cancel, optional update,
unknown tasks, and validation. Retrieval tests cover the document shape,
query/limit forwarding, and the function seam.
