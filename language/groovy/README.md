# Groovy Sample

Groovy consumes the Java Core classes. This is a sample, not an independent
contract implementation. Groovy adds no independent governance assembly and no
policy, tool-scope, or authorization path of its own; the Java Core `Agent`
resolves and enforces `requirePolicy`, `requireToolScope`, `ToolScope`, and
policy decisions.
The KELIVELA tool factory only implements the Java `Tool` interface and does not
broaden the governed tool set. The runnable sample uses explicit governed
`AgentOptions` with a policy and named tool scope, and checks allow and deny
paths with zero effects on denial. Sample source version `0.11.0` is bound to
`SPEC_VERSION` `0.4.0` and `java/v0.27.0`; no separate package.

- [`examples/`](examples/): runnable sample and examples README.
