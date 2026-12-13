# Portable Configuration Service Prototype

**Status: prototype under `tests/`; not published, not a supported service.**

This prototype assembles one portable definition with trusted host bindings and
serves `POST /run` with a JSON body `{"prompt": "..."}`. It is local-only:

- `ListenAndServe` rejects non-loopback addresses.
- The definition cannot supply URLs, commands, module paths, or install scripts.
- Model, tool, policy, capability, and extension resolution come from the host.
- There is no config reload, authentication, TLS, multi-tenant isolation,
  remote code loading, or extension installation endpoint.
- A failed run returns a generic error; policy denial does not invoke tools.

The service is evidence for the configuration-assembly boundary, not a
production hosting claim.
