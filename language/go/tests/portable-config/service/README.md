# Portable Configuration Service Prototype

**Status: prototype under `tests/`; not published, not a supported service.**

This prototype assembles one portable definition with trusted host bindings and
serves `POST /run` with a JSON body `{"prompt": "..."}`. It is local-only:

- `ListenAndServe`/`ListenAndServeTLS` reject non-loopback addresses.
- Optional single bearer-token authentication, per-run timeout, and concurrent
  run limit can be supplied by the host.
- The definition cannot supply URLs, commands, module paths, or install scripts.
- Model, tool, policy, capability, and extension resolution come from the host.
- `Reload` atomically swaps an assembled agent. `WatchFile` is a polling
  prototype; there is no filesystem-event production integration.
- `TenantRouter` routes by `X-Praxo-Tenant` to separate Services. This is routing
  isolation only; there is no process, memory, or privilege sandbox.
- There is no certificate management, remote code loading, or extension
  installation endpoint.
- A failed run returns a generic error; policy denial does not invoke tools.

The service is evidence for the configuration-assembly boundary, not a
production hosting claim.
