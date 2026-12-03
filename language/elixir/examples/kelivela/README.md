# KELIVELA Sandbox

This example uses `Praxo.Kelivela` to open a sandbox session, write and read a
UTF-8 file, execute a command, expose the five `fs.*` tools, and close the
sandbox.

The example supplies an in-process transport, so it runs without a KELIVELA
endpoint, credentials, or network access. Replace the transport with the real
`KelivelaOpen.new(endpoint, token)` for a deployment.

## Run the deterministic check

From `language/elixir`, after compiling the Core:

```bash
KELIVELA_OPEN_SDK_PATH=../../kelivela-open/sdk/elixir \
  elixir -pa build/ebin examples/kelivela/main.exs
```

Expected output:

```text
kelivela example: ok
```

## Wiring a real endpoint

Use an `https` endpoint (or loopback `http`), a bearer token, a template id and
version, and a TTL in `(0, 86400]`. `open` waits for the sandbox to become
`ready`. `destroy` cleanup waits for confirmed destruction; `detach` leaves the
sandbox running. The adapter does not certify isolation or provide live-provider
evidence.
