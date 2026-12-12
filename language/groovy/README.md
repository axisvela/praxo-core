# Groovy Sample

Groovy consumes the Java Core classes. This is a sample, not an independent
contract implementation. Groovy adds no independent governance assembly and no
policy, tool-scope, or authorization path of its own; the Java Core `Agent`
resolves and enforces `requirePolicy`, `requireToolScope`, `ToolScope`, and
policy decisions.
The KELIVELA tool factory only implements the Java `Tool` interface and does not
broaden the governed tool set.

- [`examples/`](examples/): runnable sample and examples README.
