# KELIVELA Sandbox

Standalone F# example: `Program.fs` uses the C# `Praxo.Core.Kelivela` adapter
with an in-process `HttpMessageHandler`.

From the repository root:

```bash
dotnet run --project language/fsharp/examples/kelivela/Praxo.Kelivela.Example.fsproj
```

Expected output:

```text
kelivela example: ok
```

Do not run a local build if endpoint protection blocks new executables; validate
on a CI runner. The adapter does not certify isolation or provide live-provider
evidence.
""",
)
