# Go Candidate MCP Lifecycle Integration

This isolated integration module combines the internal Go `0.4.0` configuration
candidate with the optional MCP adapter. Core does not import adapter code.
It is maintainer source evidence, not an independent consumer, published artifact
or active release binding.

The tests use the shared Python fake MCP servers with real stdio and loopback
HTTP transports. They cover Agent allow/deny, exactly one owned close under
concurrent release, stdio process reaping, HTTP session DELETE, and cleanup after
a later extension activation failure. They do not contact a hosted provider.

From this directory, with Python and Go available:

```text
GOWORK=off go test -race -mod=readonly -count=1 -timeout 120s ./...
GOWORK=off go vet -mod=readonly ./...
```

Set `PRAXO_PYTHON` to a Python executable when it is not named `python`.
The dedicated `ci-mcp-candidate.yml` workflow selects only this integration's
dependencies; ordinary documentation and unrelated adapters do not start it.
Shared normative-contract changes retain their required full gates.
