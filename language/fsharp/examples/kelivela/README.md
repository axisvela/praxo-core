# KELIVELA Sandbox

F# consumes the C# Core and the `Praxo.Core.Kelivela` adapter. The C# example at
`language/csharp/examples/kelivela` shows the deterministic fake-handler
walkthrough.

Use the same package and adapter from F#:

```fsharp
open Praxo.Core.Adapters
open Kelivela
```

The adapter exposes `KelivelaProvider.OpenAsync`, `KelivelaSession`, and the five
`fs.*` tools. Do not run a local build if endpoint protection blocks new
executables; validate on a CI runner.

The adapter does not certify isolation or provide live-provider evidence.
