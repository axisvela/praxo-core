# KELIVELA Sandbox

This example uses the V Core `praxo.kelivela_adapter` to open a sandbox session,
write a UTF-8 file, execute a command, and expose the five `fs.*` tools.

The example supplies an in-process transport, so it runs without a KELIVELA
endpoint, credentials, or network access.

## Run the deterministic check

From the repository root:

```bash
v -d kelivela -path "@vlib|kelivela-open/sdk/v" run language/v/examples/kelivela/main.v
```

The adapter is compiled only when `-d kelivela` is set and the external
`kelivela-open/sdk/v` module is on the path.

This uses V's temporary build output and does not write an executable into the
repository.

Expected output:

```text
kelivela example: ok
```

## Wiring a real endpoint

Use an `https` endpoint (or loopback `http`), a bearer token, a template id and
version, and a TTL in `(0, 86400]`. `destroy` cleanup waits for confirmed
destruction; `detach` leaves the sandbox running. The adapter does not certify
isolation or provide live-provider evidence.
