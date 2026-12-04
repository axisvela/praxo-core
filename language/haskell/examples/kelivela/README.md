# KELIVELA Sandbox

This example uses `Praxo.Kelivela.invokeKelivela` with a caller-supplied
transport. It performs one sandbox file read without a KELIVELA endpoint,
credentials, or network access.

## Run the deterministic check

From the repository root:

```bash
runghc -ilanguage/haskell/src -ikelivela-open/sdk/haskell \
  language/haskell/examples/kelivela/main.hs
```

Expected output ends with:

```text
kelivela example: ok
```

`runghc` may use a temporary compiled executable; do not commit build output.

## Wiring a real endpoint

Pass a transport that sends the method, URL, headers, and body with your HTTP
client. Use an `https` endpoint (or loopback `http`), a bearer token, a template
id and version, and a TTL in `(0, 86400]`. The adapter does not certify
isolation or provide live-provider evidence.
