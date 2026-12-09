# KELIVELA Sandbox

This example uses `praxo-kelivela` with `praxo-core@0.16.0` to open a sandbox
session, write and read a UTF-8 file, list entries, execute a command, and
close the sandbox.

The example starts an in-process HTTP fixture, so it runs without a KELIVELA
endpoint, credentials, or network access. Replace the endpoint with a real
service for a deployment.

## Run the deterministic check

From this directory:

```bash
cargo run --quiet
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
