# F# Sample

F# consumes the C# / .NET Core assembly. This is a sample, not an independent
contract implementation.

## Governance inheritance

F# has no separate governance assembly. `Agent` and `AgentOptions` come from
`Praxo.Core`, so `RequirePolicy`, `RequireToolScope`, `AllowNoPolicy`, and
`ToolScope` keep the C# Core behavior. F# code cannot drop those requirements or
widen the tool scope without changing the shared C# Core.

- [`examples/`](examples/): runnable sample and README. The sample uses explicit governed `AgentOptions` with policy and named tool scope, checking allow and deny paths; sample source version `0.10.0`, bound to `SPEC_VERSION` `0.4.0` and `csharp/v0.24.0`; no separate package.
