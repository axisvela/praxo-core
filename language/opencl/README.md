# OpenCL Sample

OpenCL is a compute API sample that reuses the C Core. It is not an independent
contract implementation and has no separate agent loop or governance layer.
`require_policy`, `require_tool_scope`, and `allowed_tools` enforcement stay in
the C Core; this sample only consumes its JSON functions.

- [`examples/`](examples/): runnable sample and README.
- [`../go/examples/`](../go/examples/): sample patterns in the Go reference.
