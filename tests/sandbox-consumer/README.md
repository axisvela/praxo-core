# Sandbox Candidate Consumer

This fixture checks praxo-core (praxocore) Go sandbox composition using staged
module ZIP payloads, not checkout replacements or a published installation.
The source manifests prepare core `v2.15.0`, workspace `v0.1.0`, and KELIVELA
adapter `v0.1.0`. These are candidate coordinates, not evidence that public tags
or registry artifacts exist. Publication of that complete module closure and a
separate registry-backed consumer check remain release gates.

Run from the repository root with an existing supported Go toolchain on PATH:

```sh
python -m unittest scripts.consumers.go.test_go_sandbox_candidate -v
```

The harness builds standard-library file-proxy archives from source runtime
trees (`pkg`, `internal`, and `cmd` for core; the optional module trees for the
adapters), module manifests, and license files. Nested modules, secrets, and
build outputs are excluded. It does not rewrite manifests. The optional source
modules retain local development `replace` directives so their direct tests
work before the candidate versions are published. Those directives remain
unchanged in the ZIPs; Go ignores replacements in dependency manifests.
The temporary consumer and module cache are outside the checkout and run
with `GOWORK=off`. The consumer manifest has no `replace`, and the harness
asserts every module graph entry has an empty `.Replace`, with candidate
modules loaded only from the temporary cache, not the checkout.
Only candidate module checksum verification is bypassed;
external dependencies use the normal proxy and checksum database. Set
`GOTOOLCHAIN` to an already installed toolchain if necessary; the harness pins
its resolved executable and does not install a toolchain.

The `adapters` job in `.github/workflows/ci-adapters.yml` runs this harness for
candidate script/fixture changes and adapter/core dependencies.

Both allow and deny cases open an authenticated local KELIVELA HTTP fixture,
compose workspace profile tools, and run the Agent policy boundary. Allow
submits exactly one command operation; deny submits none. Both destroy the
session exactly once. No provider, host command, or isolation boundary is
exercised. The profile isolation value is a fixture claim, not verified isolation.
A second consumer with a fresh cache must fail when `session.go` is omitted
from the KELIVELA payload, proving the checkout cannot mask a broken archive.
