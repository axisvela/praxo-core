# KELIVELA Sandbox

This example uses the Go Core `adapters/kelivela` adapter to open a sandbox
session, write and read a UTF-8 file, list entries, execute a command, and close
the sandbox.

The example starts an in-process HTTP fixture, so it runs without a KELIVELA
endpoint, credentials, or network access. Point `Endpoint` at a real service and
pass an HTTP client for a deployment.

## Run the deterministic check

From this directory:

```bash
GOWORK=off go run .
```

Expected output:

```text
kelivela example: ok
```

## Wiring a real endpoint

Use an `https` endpoint (or loopback `http`), a bearer token, a template id and
version, and a TTL in `(0, 24h]`. `Open` waits for the sandbox to become `ready`.
`CleanupDestroy` waits for confirmed destruction; `CleanupDetach` leaves the
sandbox running. The adapter does not certify isolation or provide live-provider
evidence.
