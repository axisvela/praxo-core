# KELIVELA Sandbox

This example uses `PraxoCore` and `KelivelaAdapter` to write and read a UTF-8
file, list entries, execute a command, expose the five `fs.*` tools, and close
the sandbox.

The example supplies an in-process transport, so it runs without a KELIVELA
endpoint, credentials, or network access. Replace the transport with the real
`KelivelaOpen.Client` constructor for a deployment.

## Run the deterministic check

From `language/julia`:

```bash
julia --project=language/julia language/julia/examples/kelivela/main.jl
```

Expected output:

```text
kelivela example: ok
```

## Wiring a real endpoint

Use an `https` endpoint (or loopback `http`), a bearer token, a template id and
version, and a TTL in `(0, 86400]`. `destroy` cleanup waits for confirmed
destruction; `detach` leaves the sandbox running. The adapter does not certify
isolation or provide live-provider evidence.
