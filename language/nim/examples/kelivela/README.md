# KELIVELA Sandbox

This example uses the Nim Core `praxo/adapters/kelivela_adapter` to write and
read a UTF-8 file, execute a command, and expose the five `fs.*` tools.

The example supplies an in-process transport, so it runs without a KELIVELA
endpoint, credentials, or network access. Replace the transport with the real
`kelivela` SDK client for a deployment.

## Run the deterministic check

From the repository root, after building the C core:

```bash
nim r --path:language/nim/src --path:kelivela-open/sdk/nim \
  --hints:off language/nim/examples/kelivela/main.nim
```

This uses Nim's cache and does not write an executable into the repository.

Expected output:

```text
kelivela example: ok
```

## Wiring a real endpoint

Use an `https` endpoint (or loopback `http`), a bearer token, a template id and
version, and a TTL in `(0, 86400]`. `destroy` cleanup waits for confirmed
destruction; `detach` leaves the sandbox running. The adapter does not certify
isolation or provide live-provider evidence.
