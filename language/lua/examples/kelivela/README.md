# KELIVELA Sandbox

This example uses `praxo.adapters.kelivela` to write and read a UTF-8 file, list
entries, execute a command, expose the five `fs.*` tools, and close the sandbox.

The example supplies an in-process transport, so it runs without a KELIVELA
endpoint, credentials, or network access. Replace the transport with the real
`kelivela.new` constructor for a deployment.

## Run the deterministic check

From `language/lua`, with the KELIVELA Open Lua SDK available:

```bash
KELIVELA_OPEN_SDK_PATH=../../kelivela-open/sdk/lua \
  lua examples/kelivela/main.lua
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
