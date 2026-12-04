# KELIVELA Adapter

Optional client adapter for the KELIVELA sandbox service. It maps a KELIVELA
session to `vfs.Backend`, `vfs.Executor`, `sandbox.Sandbox`, and the workspace
`contract.Session`.

The service owns provider credentials, provider selection, idempotency,
persistence, and isolation policy. This adapter only maps the wire contract and
does not prove isolation or live provider compatibility.

Source preparation targets adapter `v0.1.0`, workspace `v0.1.0`, and Core
`v2.14.0`. These coordinates are not yet a claim of tagged or published modules.
Checkout tests use development replacements; downstream consumers do not inherit
them. See the [candidate consumer](../../tests/sandbox-consumer/README.md) for
staged ZIP allow/deny and cleanup verification without consumer replacements.
Public module installation remains a separate release gate.

## Usage

```go
import (
	"github.com/axisvela/praxo-core/adapters/kelivela"
	kelivelasdk "github.com/axisvela/kelivela-open/sdk/go"
)

client, err := kelivela.New(kelivela.Config{
	Endpoint:        "https://kelivela.example.com",
	Token:           token,
	TemplateID:      "reference",
	TemplateVersion: "1",
	TTL:             time.Hour,
	Capabilities:    []string{"files.read", "files.write", "commands.execute"},
	Requirements:    kelivelasdk.Controls{Network: "deny", Isolation: "none"},
	Cleanup:         kelivela.CleanupDestroy,
})
if err != nil {
	return err
}
session, err := client.Open(ctx, "run-123")
if err != nil {
	return err
}
defer session.Close(ctx)
```

`Open` waits for the sandbox to become ready. `Attach` reconnects to an existing
sandbox. `CleanupDetach` leaves the sandbox running on close; `CleanupDestroy`
requests close and waits for confirmed destruction.

## Test

```bash
cd adapters/kelivela
GOWORK=off go test ./...
GOWORK=off go vet ./...
GOWORK=off go build ./...
```

Tests use a local HTTP fixture and do not call a provider.
