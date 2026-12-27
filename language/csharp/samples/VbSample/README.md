# VB.NET Sample

This is a Visual Basic .NET consumer sample over the C# Core. It is not an
independent agent loop, contract implementation, or separately versioned
package.

## Governance Inheritance

The sample references `Praxo.Core/Praxo.Core.csproj` directly and declares no
governance assembly, policy hook, tool scope, or `RequirePolicy` /
`RequireToolScope` handling of its own. It inherits all require flags, policy,
and tool-scope enforcement from the C# Core (`Praxo.Core/Agent.cs`,
`Praxo.Core/AgentOptions.cs`, and `Praxo.Core/Governance.cs`). The sample cannot
drop or widen those checks without changing the C# Core.

The `Program.vb` entry point uses governed non-legacy `AgentOptions` with an
explicit `Policy` and `Scope`, and checks an allowed tool effect plus a
policy-denied zero-effect path. Sample source version `0.10.0`, bound to
`SPEC_VERSION` `0.4.0` and `csharp/v0.24.0`; no separate package.

## Run

From the repository root:

```bash
dotnet run --project language/csharp/samples/VbSample
```

See the [C# Core](../Praxo.Core) for runtime requirements, contract version, and
limitations. No separate Visual Basic package or release is implied.
