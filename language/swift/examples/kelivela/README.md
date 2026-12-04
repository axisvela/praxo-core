# KELIVELA Sandbox

This example uses the Swift Core KELIVELA adapter with a caller-supplied
transport. It reads one sandbox file without a KELIVELA endpoint, credentials,
or network access.

## Run the deterministic check

From the repository root:

```bash
swift run --package-path language/swift praxo-kelivela-example
```

Expected output:

```text
kelivela example: ok
```

The Swift build writes under `.build/`; do not commit build output.

## Wiring a real endpoint

Pass a transport that sends the request with your HTTP client. Use an `https`
endpoint (or loopback `http`), a bearer token, a template id and version, and a
TTL in `(0, 86400]`. The adapter does not certify isolation or provide
live-provider evidence.
