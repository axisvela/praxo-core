# Delegation and Retrieval Seams

These are optional adapter seams. They do not add a durable worker service, a
vector database, or new Core wire contracts.

Source-boundary review: 2027-01-01. `contract04` is the retained engine name, not
the active contract version: 30 active Core implementations bind to `0.5.0`;
COBOL retains `0.4.0`. Source coverage does not imply every current registry
artifact or remote-worker integration was accepted.

## Delegation

Governed delegation is available through each Core implementation's versioned
`contract04` engine: inherited policy, narrowed frozen tool scope, shared
`childRuns`/`modelCalls`/`toolCalls` budgets, immutable depth, cancellation as a
request until the runner exits, late-result suppression, and bounded `close`.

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
`adapters/multiagent.Supervisor` manages its runner workers directly. The other
16 implementations expose only synchronous helper seams (for example
`subagent_run`), not named managers; those helper seams remain as documented and
are not governed delegation.

### Legacy cancellation and removal migration

The removed legacy managers had local lifecycle fixes documented in earlier
releases (queued cancellation before runner start, running cancellation kept
`running` until runner exit, terminal snapshots preserved, late output
discarded). Those legacy classes no longer exist in current source; callers must
migrate to `contract04` governed delegation or, for synchronous-helper-only
implementations, retain the documented non-governed seam and supply governance
at the application boundary. Governed delegation releases canceled queued slots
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
[adapter status](../languages/adapter-status.md#delegation) and
[retriever](../languages/adapter-status.md#retriever) tables. Current evidence
is deterministic fixture or fake-runner coverage, not live worker or search
systems.

## Testing

Delegation tests cover launch, completion, failure, cancel, optional update,
unknown tasks, and validation. Retrieval tests cover the document shape,
query/limit forwarding, and the function seam.
