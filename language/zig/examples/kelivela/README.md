# KELIVELA Sandbox

The Zig Core exposes `kelivela_adapter.Session` and its five `fs.*` tools in
`language/zig/src/kelivela_adapter.zig`. The KELIVELA client in
`language/zig/src/kelivela.zig` accepts a caller-supplied `Transport`.

Use an in-process transport for deterministic checks and an HTTPS transport for
deployments. Do not build locally if endpoint protection blocks new executables;
validate the example on a CI runner.

The adapter validates endpoint scheme, token, template, TTL, cleanup mode, and
capabilities. It does not certify isolation or provide live-provider evidence.
