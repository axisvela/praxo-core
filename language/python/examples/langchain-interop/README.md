# LangChain Interoperability Example

A bounded seam for using LangChain-style chat models inside a PRAXO-CORE agent.
Core owns the loop, tool authorization, scope, cancellation and terminal state;
the external framework supplies model inference.

Verified against pinned `langchain-core==1.9.2` message and model classes in
offline tests. This is an example, not a published adapter and not a claim of
full LangChain or LangGraph compatibility.

## Two adapters

| Module | Use |
| --- | --- |
| `langchain_model.LangChainModel` | Real `langchain-core` messages and `BaseChatModel`; converts Praxo messages/tool specs and binds tools when present |
| `langchain_adapter.LangChainChatAdapter` | Dependency-free duck-typed callable for a custom shim or a version not covered here |

`LangChainModel` requires the model to support `bind_tools` when Praxo supplies
tools. Models without tool support fail closed instead of silently dropping the
tool scope.

## Responsibility boundary

| Concern | Owner |
| --- | --- |
| Model invocation | LangChain-style model |
| Tool authorization and denial | PRAXO-CORE `policy.Hook` |
| Tool execution and scope | PRAXO-CORE |
| Retries, cancellation and terminal state | PRAXO-CORE |
| Graph orchestration outside the Core run | External framework, separate boundary |

Do not run two agent loops over the same effect, and do not describe an external
graph as governed merely because one node calls Core.

## Install and run

```bash
python -m pip install -r language/python/examples/langchain-interop/requirements.txt
PYTHONPATH=language/python python -m unittest discover \
  -s language/python/examples/langchain-interop -p 'test_*.py' -v
```

The eight tests cover payload conversion, sync/async responses, real
`AIMessage`/`HumanMessage`/`SystemMessage`/`ToolMessage` mapping, tool binding,
a governed read-only round trip, policy denial of a forbidden tool with zero
effects, and unsupported-role failure.

## Limits

- No live provider, real model endpoint, streaming, retrieval, LangGraph
  orchestration or checkpoint integration.
- `response_format` is not mapped by this example.
- Not a published adapter and no change to the Python SDK API.
