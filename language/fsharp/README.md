# F# Sample

F# consumes the C# / .NET Core assembly. This is a sample, not an independent
contract implementation.

## Governance inheritance

F# has no separate governance assembly. `Agent` and `AgentOptions` come from
`Praxo.Core`, so `RequirePolicy`, `RequireToolScope`, `AllowNoPolicy`, and
`ToolScope` keep the C# Core behavior. F# code cannot drop those requirements or
widen the tool scope without changing the shared C# Core.

- [`language/go/examples/`](language/go/examples/): runnable sample and README.
