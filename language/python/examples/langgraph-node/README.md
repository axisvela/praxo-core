# LangGraph Node Example

A bounded example of using one complete PRAXO-CORE run as a LangGraph node. The
graph owns orchestration and resumability; the Core node owns tool authorization,
scope, execution and denial. Verified against pinned `langgraph==1.2.25` and
`langchain-core==1.9.2` in offline tests.

## Boundary

| Concern | Owner |
| --- | --- |
| Graph state, edges and node ordering | LangGraph |
| Model call and tool execution | PRAXO-CORE inside the node |
| Tool authorization and denial | PRAXO-CORE policy |
| Human review after the run | Application (the `review` node here) |
| External effects | Application, never the graph or Core alone |

Do not treat a LangGraph checkpointer as a Core checkpoint. Do not claim the whole
graph is governed because one node embeds Core. This example runs one Core run per
`core` node and keeps review outside it.

## Run

```bash
python -m pip install -r language/python/examples/langgraph-node/requirements.txt
PYTHONPATH=language/python python -m unittest discover \
  -s language/python/examples/langgraph-node -p 'test_*.py' -v
PYTHONPATH=language/python python language/python/examples/langgraph-node/core_node.py
```

Expected output:

```text
graph: draft=review_only; review=approved; effects=0
deny: policy rejected; effects=0
```

## Limits

- Deterministic fixture model; no live provider, streaming, retrieval or deployed graph.
- No LangGraph checkpointer, durable graph state, parallel branches or cancellation test.
- Not a published adapter and no change to the Python SDK API.
