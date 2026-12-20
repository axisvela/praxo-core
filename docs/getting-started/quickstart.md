# Quickstart

There are two paths. Do the first one before reading the full matrix.

1. **Deterministic embed:** install a published package, use a fixture model,
   register one tool, and run one allow/deny check. Five minutes is a target with
   the toolchain already installed, not an independently measured result.
2. **Governed acceptance:** add final tool reauthorization, HITL, negative tests,
   and zero-effect denial checks.

Start with the [independent Go consumer](consumer-go.md) to install a published
package in your own application and verify allow/deny behavior without a source
checkout, API key, or model service.

For Python, use the [independent Python consumer](consumer-python.md) with the
published PyPI package and isolated-environment acceptance tests.

For TypeScript, use the [independent TypeScript consumer](consumer-typescript.md)
with the published npm package, a pinned lockfile, and Node.js 20 or newer.

For Java, use the [independent Java consumer](consumer-java.md) with the
published Maven Central artifact and Java 21 or newer.

For a published-package path with a real OpenAI-compatible model, use the
[Live Model Golden Path](live-model-golden-path.md).

The live-path target is 15-30 minutes with an endpoint and credentials already
available. Record model download/account setup separately, and record any author
assistance when measuring completion.

The endpoint example below runs an agent against an OpenAI-compatible service.
It requires a PRAXO-CORE source checkout; run its commands from the repository
root. No provider SDK is required. Its permissive policy is not a production
authorization configuration.

## Prerequisites

- Go 1.26.11 (the tested CI/release toolchain; use a complete installation)
- An OpenAI-compatible endpoint:
  - local Ollama, or
  - a hosted OpenAI-compatible API

## Run with Ollama

```bash
ollama pull qwen3.5:4b
export PRAXO_BASE_URL=http://localhost:11434/v1
export PRAXO_MODEL=qwen3.5:4b
cd language/go
GOWORK=off go run ./examples/quickstart
```

If `qwen3.5:4b` is not available in your Ollama installation, use another
installed model such as `llama3.2` and set `PRAXO_MODEL` accordingly.

## Run with a hosted endpoint

```bash
export PRAXO_BASE_URL=https://api.openai.com/v1
export PRAXO_API_KEY=...
export PRAXO_MODEL=gpt-4o-mini
cd language/go
GOWORK=off go run ./examples/quickstart
```

On PowerShell use `$env:PRAXO_BASE_URL = "..."` and the same variable names.
Set `PRAXO_PROMPT` to change the request.

## What the example shows

- a model adapter built on the standard library
- a `get_time(zone)` tool with a parameter schema exposed through `tool.Registry`
- streamed text deltas through `agent.Options.OnDelta`
- event delivery through `event.Sink` (written to stderr)
- policy authorization through `policy.Hook`
- the governed agent loop

## Next steps

- [OpenAI-compatible adapter](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/openaicompat)
- [MCP tool gateway](https://github.com/axisvela/praxo-core/tree/main/language/go/adapters/mcp)
- [Reference workspace agent](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/reference)
- [AxisVela ecosystem integration](../integrations/ecosystem.md)
- [Comparison with other Go agent frameworks](../project/evaluation/comparison.md)
- [Plugin authoring](../guides/plugins.md)
