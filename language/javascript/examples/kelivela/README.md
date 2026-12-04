# KELIVELA Sandbox

This example uses the TypeScript Core KELIVELA adapter from JavaScript. It
writes and reads a UTF-8 file, executes a command, and exposes the five `fs.*`
tools.

The example supplies an in-process fake client, so it runs without a KELIVELA
endpoint, credentials, or network access.

## Run the deterministic check

Build the TypeScript Core first, then run from the repository root:

```bash
node language/javascript/examples/kelivela/main.mjs
```

Expected output:

```text
kelivela example: ok
```

## Wiring a real endpoint

Use an `https` endpoint (or loopback `http`), a bearer token, a template id and
version, and a TTL in `(0, 86400]`. The `destroy` cleanup waits for confirmed
destruction; `detach` leaves the sandbox running. The adapter does not certify
isolation or provide live-provider evidence.
