# Reference Workspace Agent

A small runnable example that combines the OpenAI-compatible adapter with:

- a confined local VFS and `fs.*` tools
- policy authorization
- event delivery
- memory recall
- a context budget

The agent can list, read, write, edit, delete, glob, and grep files inside the
workspace. Path traversal and symlink escapes are rejected by `localfs`.

## Run with Ollama

From the Go module root (`language/go` in the monorepo):

```bash
cd language/go/examples/reference
GOWORK=off go run -mod=readonly . -workspace ./workspace
```

## Run with a hosted endpoint

Set the model configuration, then run the example module:

```bash
export PRAXO_BASE_URL=https://api.openai.com/v1
export PRAXO_API_KEY=...
export PRAXO_MODEL=gpt-4o-mini

cd language/go/examples/reference
GOWORK=off go run -mod=readonly . \
  -workspace ./workspace \
  -prompt "Create notes.md with a short status report."
```

## Flags

| Flag | Default | Description |
| --- | --- | --- |
| `-workspace` | `workspace` | Directory exposed to the agent |
| `-prompt` | inspect and summarize | Request sent to the agent |
| `-base-url` | `PRAXO_BASE_URL` or Ollama | OpenAI-compatible endpoint |
| `-model` | `PRAXO_MODEL` or `llama3.2` | Model name |
| `-otel` | `false` | Enable OpenTelemetry event spans |

`PRAXO_API_KEY` is read from the environment.

## OpenTelemetry

OpenTelemetry is opt-in. Without `-otel`, the example keeps its existing event
logging behavior and does not initialize a trace provider or exporter.

Enable local span output with the stdout exporter:

```bash
cd language/go/examples/reference
GOWORK=off go run -mod=readonly . -otel
```

When `-otel` is enabled, `PRAXO_OTEL_EXPORTER` selects the exporter. It
defaults to `stdout`; the other supported value is `otlp`.

- `stdout` prints readable span records to the console. It is useful for local
  development and does not require a collector.
- `otlp` sends spans over OTLP/HTTP protobuf to a collector. Configure the
  endpoint with `OTEL_EXPORTER_OTLP_ENDPOINT` (the SDK default is
  `http://localhost:4318`). The exporter also honors standard OTLP headers
  configuration such as `OTEL_EXPORTER_OTLP_HEADERS`.

For example, to send spans to a local collector:

```bash
cd language/go/examples/reference
PRAXO_OTEL_EXPORTER=otlp \
OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4318 \
GOWORK=off go run -mod=readonly . -otel
```

The optional `adapters/otel` module maps events to spans. The example test
uses an in-memory exporter and checks `praxo.event.type`,
`praxo.session.id`, and `praxo.run.id`; it does not require a live collector.

## Module boundary

This example has its own `go.mod` so its OpenTelemetry dependencies remain
local to the example. It uses local `replace` directives for the optional
`adapters/otel` module and the root PRAXO-CORE module. The root module does
not acquire an OpenTelemetry dependency.

## Test

From the Go module root (`language/go` in the monorepo):

```bash
GOWORK=off go test ./...
```

Then test the example module:

```bash
cd language/go/examples/reference
GOWORK=off go test -mod=readonly ./...
GOWORK=off go build -mod=readonly ./...
```

## Safety

- File access is confined to `-workspace` by `pkg/vfs/localfs`.
- The policy hook allows the example's workspace actions; replace it with your
  own authorization system in production.
- There is no shell or network tool in this example.
- Credentials are read from the environment and are not logged.
