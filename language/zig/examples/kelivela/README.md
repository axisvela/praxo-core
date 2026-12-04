# KELIVELA Sandbox

Standalone Zig example: `main.zig` uses `kelivela_adapter.Session` and the five
`fs.*` tools with an in-process transport.

From the repository root:

```bash
zig run language/zig/examples/kelivela/main.zig
```

Expected output:

```text
kelivela example: ok
```

`zig run` writes compiler output to the Zig cache, not to the repository. Do not
compile locally if endpoint protection blocks new executables; validate on a CI
runner instead.

The adapter does not certify isolation or provide live-provider evidence.
""",
)
