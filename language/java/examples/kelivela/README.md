# KELIVELA Sandbox

This example uses the published Maven artifact
`com.axisvela:praxo-core:0.16.0` to open a KELIVELA sandbox session, write and
read a UTF-8 file, execute a command, and close the sandbox.

The example supplies an in-process fake transport so it runs without a
KELIVELA endpoint, credentials, or network access. Replace the transport with an
HTTP transport for a real deployment.

## Run the deterministic check

```bash
mvn -q compile exec:java
```

Expected output:

```text
kelivela example: ok
```

## Wiring a real endpoint

Construct `Kelivela.Config` with an `https` endpoint (or loopback `http`), a
bearer token, a template id and version, and a transport that sends the request
method, URL, headers, and body with the caller's HTTP client. `open` waits for
the sandbox to become `ready`. The five exposed tools are `fs.read`, `fs.write`,
`fs.list`, `fs.delete`, and `fs.execute`.

`cleanup = "destroy"` sends the close request and waits for confirmed
destruction. `cleanup = "detach"` leaves the sandbox running and returns the last
observed sandbox object. The adapter does not certify isolation or provide live
provider evidence.
