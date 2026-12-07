# LangChain Interoperability Example

An experimental, duck-typed seam for using a LangChain-style chat model inside a
PRAXO-CORE agent. The adapter does not import LangChain: you supply a callable
that accepts a documented payload and returns a message-like object or dict.

This example is **not** verified against a specific LangChain or LangGraph
version. It demonstrates the boundary, not full framework parity.

## Responsibility boundary

PRAXO-CORE keeps the agent loop, tool authorization, cancellation, checkpoints
and events. The external framework supplies model inference, and optionally
retrieval or prompt templates. Do not run two agent loops over the same effect.

| Concern | Owner |
| --- | --- |
| Model invocation | LangChain-style callable |
| Tool authorization and denial | PRAXO-CORE `policy.Hook` |
| Tool execution and scope | PRAXO-CORE |
| Retries, cancellation and terminal state | PRAXO-CORE |
| Graph orchestration outside the Core run | External framework, separate boundary |

## Payload contract

The callable receives:

```python
{
  "messages": [
    {"role": "user", "content": "...", "tool_calls": [], "tool_call_id": None}
  ],
  "tools": [
    {"name": "lookup", "description": "...", "parameters": {...}}
  ],
  "tool_choice": "auto",          # optional
  "response_format": {...}         # optional
}
```

Return a dict or object with `content` and `tool_calls`. Each tool call may use
`arguments` or `args`, and may be a dict or attribute object. Dict responses and
LangChain-style `AIMessage` objects are both accepted.

## Run

```bash
PYTHONPATH=language/python python -m unittest discover \
  -s language/python/examples/langchain-interop -p 'test_*.py' -v
```

The tests use a fake chat callable. They verify payload conversion, sync and async
responses, a governed read-only tool round trip, and policy denial of a forbidden
tool with zero effects.

## Limits

- No real LangChain/LangGraph dependency or version verification.
- No live provider, graph orchestration, streaming, retrieval or checkpoint test.
- The example is not a published adapter and does not change the Python SDK API.
