# KELIVELA Sandbox

This example uses the Erlang Core `kelivela` adapter to write and read a UTF-8
file, execute a command, and expose the five `fs.*` tools.

The example supplies an in-process transport, so it runs without a KELIVELA
endpoint, credentials, or network access.

## Run the deterministic check

Compile the Core and the KELIVELA Open Erlang SDK first:

```bash
python language/erlang/run-tests.py
erlc -o kelivela-open/sdk/erlang/ebin kelivela-open/sdk/erlang/src/kelivela_open.erl
escript language/erlang/examples/kelivela/kelivela.escript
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
