# KELIVELA Sandbox

This example uses `praxo.adapters.kelivela` to open a sandbox session, write and
read a UTF-8 file, execute a command, expose the five `fs.*` tools, and close the
sandbox.

The example supplies an in-process fake KELIVELA client, so it runs without an
endpoint, credentials, or network access. Replace it with
`kelivela_open.Client(endpoint, token)` for a real deployment.

## Run the deterministic check

From `language/python`, with `kelivela-open` importable:

```bash
python examples/kelivela/main.py
```

If the SDK is not installed, point at its source tree:

```bash
KELIVELA_OPEN_SDK_PATH=../kelivela-open/sdk/python python examples/kelivela/main.py
```

Expected output:

```text
kelivela example: ok
```

## Wiring a real endpoint

Use an `https` endpoint (or loopback `http`), a bearer token, a template id and
version, and a TTL in `(0, 86400]`. `open_session` waits for the sandbox to
become `ready`. `cleanup="destroy"` waits for confirmed destruction;
`cleanup="detach"` leaves the sandbox running. The adapter does not certify
isolation or provide live-provider evidence.
