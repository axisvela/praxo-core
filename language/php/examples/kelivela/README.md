# KELIVELA Sandbox

This example uses `Praxo\Core\Adapters\Kelivela` to open a sandbox session,
write and read a UTF-8 file, execute a command, expose the five `fs.*` tools,
and close the sandbox.

The example supplies an in-process transport, so it runs without a KELIVELA
endpoint, credentials, or network access. Replace the transport with the real
`Kelivela\Client` constructor for a deployment.

## Run the deterministic check

From `language/php`, with the KELIVELA Open PHP SDK available:

```bash
KELIVELA_OPEN_SDK_PATH=../../kelivela-open/sdk/php php examples/kelivela/main.php
```

Expected output:

```text
kelivela example: ok
```

## Wiring a real endpoint

Use an `https` endpoint (or loopback `http`), a bearer token, a template id and
version, and a TTL in `(0, 86400]`. `open` waits for the sandbox to become
`ready`. `cleanup = "destroy"` waits for confirmed destruction;
`cleanup = "detach"` leaves the sandbox running. The adapter does not certify
isolation or provide live-provider evidence.
