# PRAXO-CORE F# Sample

F# consumes the C# / .NET Core assembly; it is a sample, not a second contract
implementation. The sample runs on .NET 8.

## Build and run

From the repository root, use the .NET Core to run the sample:

```bash
dotnet run --project language/fsharp/examples/Praxo.FSharp.Sample.fsproj
```

CI runs the same command after building the C# Core.

## Usage

```fsharp
open Praxo.Core

let model = StaticModel("hello")
let agent = Agent(AgentOptions(model))
let result = agent.Run(Session("demo"), "hello")
printfn "%s" result.Output
```

Tools, middleware, memory, checkpoints, policy, and streaming are the C# Core
APIs; do not create a separate F# core.

## Governance inheritance

F# defines no independent governance assembly. The sample constructs the C#
`Agent` and `AgentOptions`, so `RequirePolicy`, `RequireToolScope`,
`AllowNoPolicy`, and `ToolScope` are enforced by the C# Core; F# cannot drop or
widen them. `Program.fs` uses governed non-legacy options with explicit `Policy` and
`Scope`, and checks an allowed tool effect plus a denied zero-effect path.

## Representative Chain and Governance

F# uses the C# Core directly. Run the host language examples instead of creating
a separate F# chain:

- [C# representative chain tests](../../csharp/Praxo.Tests/RepresentativeChainTests.cs)
- [C# advanced delegation](../../csharp/examples/advanced-delegation/README.md)

## Release

Sample source version `0.10.0`, bound to `SPEC_VERSION` `0.4.0` and
`csharp/v0.25.0`. No separate package; F# ships with the C# Core.
