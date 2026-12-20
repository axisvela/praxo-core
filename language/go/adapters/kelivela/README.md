# KELIVELA Adapter

Optional client adapter for the KELIVELA sandbox service. It maps a KELIVELA
session to `vfs.Backend`, `vfs.Executor`, `sandbox.Sandbox`, and the workspace
`contract.Session`.

The service owns provider credentials, provider selection, idempotency,
persistence, and isolation policy. This adapter only maps the wire contract and
does not prove isolation or live provider compatibility.

Adapter `v0.1.0`, workspace `v0.1.0`, and Core `v2.14.0` are tagged. A
no-replacement consumer resolved the tags and passed allow/deny and cleanup;
registry proxy mirroring may lag the tags. Checkout tests use development
replacements, which downstream consumers do not inherit. See the
[sandbox consumer](../../tests/sandbox-consumer/README.md) for the fixture. Live
provider compatibility and isolation strength remain unverified.

## Usage

```go
import (
	"github.com/axisvela/praxo-core-go/adapters/kelivela"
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
