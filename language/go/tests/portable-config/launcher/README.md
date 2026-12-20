# Portable Configuration Launcher Prototype

**Status: prototype under `tests/`; not published, not a supported CLI.**

This prototype demonstrates the configuration-assembly boundary without claiming
a production launcher. It parses and validates one definition and performs a
static implementation/capability preflight. It does not execute an Agent.

## Commands

```text
go run ./tests/portable-config/launcher validate --file agent.json [--json] [--allow-no-policy]
go run ./tests/portable-config/launcher check --file agent.json --implementation go|python [--json] [--allow-no-policy]
go run ./tests/portable-config/launcher run --file agent.json [--json] [--allow-no-policy]
```

Exit codes: `0` valid/supported/ok, `1` invalid/unsupported/run error, `2` usage or
I/O error.

## Reference-Only `run`

A production run needs trusted model, tool, policy, and secret bindings supplied
by the host. There is no agreed binding protocol or credential policy yet, so
this prototype's `run` is deliberately narrow:

- It accepts model adapter `reference` (deterministic) or `openai-compatible`.
- `openai-compatible` requires `model.baseUrl`; the API key is read only from the
  environment variable named by `model.credentials.apiKeyEnv` and is never logged.
  An empty configured environment variable rejects before a request.
- Tool/policy bindings remain reference-only: `policy.catalog-read.v1`,
  `policy.deny-tools.v1`, `tool.catalog-lookup.v1`. Any other binding rejects
  before execution.
- It loads no arbitrary code, commands, or modules.

The result is a normalized `{outcome, output, invocations}` report. This is
prototype evidence, not a provider integration or production `run`.

## Implementation Preflight

`check` uses a static table (`go`, `python` at contract `0.3.0`) and a small
supported-capability set. Unknown implementations, unsupported contract
versions, and unknown mandatory capabilities are rejected. The implementation
name is never treated as a command, path, or import.

This is a conservative **false-positive** check: it does not prove a binding is
resolvable, a capability is fully enforced, or a packaged artifact matches. It
reports `bindingResolution: host-required`. A successful `check` is not runtime
conformance.

## Security

- Reads one file path; no environment interpolation, includes, or downloads.
- No shell, `eval`, reflection, plugin start, or network access.
- Diagnostics omit input values; validation is otherwise read-only.
- `--allow-no-policy` represents a trusted host decision, not a config grant.

## Isolated Binary Consumer

`TestLauncherBinaryIsSelfContained` builds the launcher binary and runs
`validate`, `check`, and allow/deny `run` cases on configs copied to a temporary
directory whose working directory has no repository checkout. This checks that
the binary is self-contained and does not depend on the source tree at runtime.

It is a binary-level isolation check, not a module-proxy or registry packaged
consumer. Because the prototype is internal and unpublished, a full Go
module-proxy consumer does not apply yet.

## CI

The Go binary compiles under `go build ./...`/`go vet ./...`, and these tests run
in `go test ./...`. Proposal-only fixture changes remain docs-only and do not
trigger the core Go job.
