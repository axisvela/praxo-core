# KELIVELA Sandbox

This example uses the D Core `praxo.kelivela` adapter to write and read a UTF-8
file, execute a command, and expose the five `fs.*` tools.

The example supplies an in-process transport, so it runs without a KELIVELA
endpoint, credentials, or network access.

## Run the deterministic check

From the repository root:

```bash
dmd -i -Ilanguage/d/source -run language/d/examples/kelivela/main.d
```

Expected output:

```text
kelivela example: ok
```

The compiler may write a temporary executable while running. Do not commit that
artifact.

## Wiring a real endpoint

Use an `https` endpoint (or loopback `http`), a bearer token, a template id and
version, and a TTL in `(0, 86400]`. `destroy` cleanup waits for confirmed
destruction; `detach` leaves the sandbox running. The adapter does not certify
isolation or provide live-provider evidence.
