# OpenCL Sample

OpenCL is a compute API sample that reuses the C Core. It is not an independent
contract implementation and has no separate agent loop or governance layer.
`require_policy`, `require_tool_scope`, and `allowed_tools` enforcement stay in
the C Core; this sample consumes its JSON functions and verifies
`PRAXO_SPEC_VERSION` `0.4.0`. Sample source version `0.11.0`, bound to
`SPEC_VERSION` `0.4.0` and `c/v0.29.1`; no separate package.

- [`examples/`](examples/): runnable sample and README.
- [`../go/examples/`](../go/examples/): sample patterns in the Go reference.
