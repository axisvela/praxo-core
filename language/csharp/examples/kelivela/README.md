# KELIVELA Sandbox

This example uses `Praxo.Core.Kelivela` with `Praxo.Core==0.13.0` to open a
sandbox session, write and
read a UTF-8 file, execute a command, expose the five `fs.*` tools, and close
the sandbox.

The example supplies an in-process fake HTTP handler, so it runs without a
KELIVELA endpoint, credentials, or network access. Replace the handler with a
real `HttpClient` for a deployment.

## Run the deterministic check

From this directory:

```bash
dotnet run
```

Expected output:

```text
kelivela example: ok
```

## Wiring a real endpoint

Use an `https` endpoint (or loopback `http`), a bearer token, a template id and
version, and a TTL in `(0, 86400]`. `KelivelaProvider.OpenAsync` waits for the
sandbox to become `ready`. `cleanup = "destroy"` waits for confirmed
destruction; `cleanup = "detach"` leaves the sandbox running. The adapter does
not certify isolation or provide live-provider evidence.
