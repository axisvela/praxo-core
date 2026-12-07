# LangChain and LangGraph Interoperability

**Status:** experimental example verified against pinned `langchain-core` `1.9.2`
message and model classes in offline tests. No live provider, real model endpoint
or LangGraph orchestration is verified. This page defines the boundary.

PRAXO-CORE (praxo-core, praxocore) and LangChain are different layers. Core owns a
governed agent run: tool authorization, scope, cancellation, checkpoints and
events. LangChain-style libraries provide model access, prompts, retrievers and
optional graph orchestration. Combining them is useful only when each side keeps
its responsibility.

## Responsibility Boundary

| Concern | Owner |
| --- | --- |
| Model inference | LangChain-style model or a delegated provider |
| Prompt templates and retrieval | External application or framework |
| Tool authorization and denial | PRAXO-CORE `policy.Hook` |
| Tool execution and scope | PRAXO-CORE registry and run |
| Retries, cancellation, terminal state | PRAXO-CORE |
| Multi-step graph outside the Core run | External framework, separate boundary |

Do not run two agent loops over the same tool effect. Do not let an external graph
use a Core tool without passing through the Core policy boundary, and do not
describe a whole LangGraph run as governed merely because one node calls Core.

## Patterns

### Implemented example: chat-model seam

The [LangChain interoperability example](https://github.com/axisvela/praxo-core/tree/main/language/python/examples/langchain-interop)
provides two adapters. `LangChainModel` uses pinned `langchain-core` `1.9.2`
messages and a `BaseChatModel`, binds tool specs when present, and maps
`AIMessage` responses back. `LangChainChatAdapter` remains a dependency-free
duck-typed seam for a custom shim. Core still authorizes and executes every tool
call.

Offline tests exercise real `AIMessage`/`HumanMessage`/`SystemMessage`/`ToolMessage`
classes, tool binding, and a governed round trip. No live provider or real model
endpoint is used.

### Proposed pattern: Core as a graph node

An application may call a complete Core run from one LangGraph node. That preserves
one Core-owned execution boundary per run, but the surrounding graph state,
fan-out, retries and side effects remain application-owned. This pattern is design
only; no implementation or evidence exists.

### Not supported

- Mirroring Core policy into arbitrary LangChain tools automatically.
- Treating a LangGraph checkpointer as a Core checkpoint.
- Claiming exactly-once effects across two orchestration layers.
- Replacing Core's loop with a graph while retaining Core governance claims.

## Evidence and Promotion

Current evidence is limited to the example's deterministic tests against pinned
`langchain-core` `1.9.2`: message conversion, tool binding, sync and async
response handling, a governed read-only tool round trip, and denial of a forbidden
tool with zero effects. No live provider, streaming, retrieval, LangGraph
orchestration or checkpoint integration is verified.

Promotion to a supported adapter requires a pinned dependency and version, a
published-or-external consumer, conformance tests for tool and message mapping,
streaming behavior, cancellation, error classification, and an isolated packaged
consumer check. Until then, keep the claim at "example" and keep it outside the
Core public API.

See [Adapter Directory](index.md) for supported adapters and
[Status Reporting](../contributing/status-reporting.md) for claim levels.
