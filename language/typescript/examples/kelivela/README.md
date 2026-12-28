# KELIVELA Sandbox

This example uses `@axisvela/praxo-core` and its `adapters/kelivela` entry point
to open a sandbox session, write and read a UTF-8 file, execute a command, expose
the five `fs.*` tools, and close the sandbox.

The example supplies an in-process fake client, so it runs without an endpoint,
credentials, network access, or an installed `@axisvela/kelivela-open` package.
Replace it with `new Client(endpoint, token)` from `@axisvela/kelivela-open` (or
pass `clientFactory` in `Config`) for a real deployment; the default client
loads that optional SDK lazily and never changes the build.

## Run the deterministic check

From `language/typescript` after `npm run build`:

```bash
node examples/kelivela/main.js
```

Expected output:

```text
kelivela example: ok
```

## Wiring a real endpoint

Use an `https` endpoint (or loopback `http`), a bearer token, a template id and
version, and a TTL in `(0, 86400]`. `openSession` waits for the sandbox to become
`ready`. `cleanup: "destroy"` waits for confirmed destruction;
`cleanup: "detach"` leaves the sandbox running. The adapter does not certify
isolation or provide live-provider evidence.
