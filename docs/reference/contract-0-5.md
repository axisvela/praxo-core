# Execution Contract 0.5.0

**Status:** active, 2026-12-30. `spec/SPEC_VERSION` is `0.5.0`; `0.4.0`,
`0.3.0` and `0.2.0` remain `supported` on their frozen version-scoped
directories. Activation of a specification does not by itself publish a package
or upgrade an installed release.

The [0.5.0 specification record](https://github.com/axisvela/praxo-core/blob/main/spec/release-records/0.5.0/README.md)
and [scope manifest](https://github.com/axisvela/praxo-core/blob/main/spec/release-records/0.5.0/contract.json)
activate the execution correlation profile for its declared scope. The Go
reference source candidate `go/v2.27.0` and 29 non-Go Core Framework
Implementations carry active `0.5.0` source bindings with staged source tags;
COBOL remains bound to the supported `0.4.0` contract.

## Activated Scope

| Area | Activated scope | Verified evidence boundary |
| --- | --- | --- |
| Execution correlation profile | Trusted snapshot/run/action/attempt identity, causal and domain references, cross-process HTTP/worker/MCP propagation codecs, strict W3C traceparent/tracestate validation and product mapping fixtures | Active for the Go reference source candidate `go/v2.27.0` and 29 non-Go Core source implementations; all 30 pass the 56 correlation/propagation/mapping vectors and 24 COR model scenarios in native suites, with lifecycle-v1 OTel source adapters present in all 30 active Core implementations (Go, Python, TypeScript, Java, Rust, C, C++, C#, D, Elixir, Julia, MATLAB/Octave, PHP, R, Ruby, Swift, V, Dart, Delphi, Erlang, Fortran, Haskell, Lua, Nim, Objective-C, OCaml, Perl, PowerShell and Zig). Local lifecycle tests use injected transports; the OCaml full gate and lifecycle suite pass with the existing VS 2022 BuildTools environment. COBOL remains bound to `0.4.0`. Real cross-product services, sandbox, identity/policy/world systems, native MATLAB and live OTLP collectors remain separate unrun-live acceptance gates |
| Supported 0.4.0 components | Approval integrity/final authorization (GOV4), portable configuration/MCP (CONFIG4/MCP4) and governed delegation (DELEG4) | Retained by the supported `0.4.0` contract on frozen `vectors-0.4.0`, `wire-0.4.0`, `execution-0.4.0` and `contract-0.4.0`; the 30 Core implementations bound to `0.5.0` retain these declared components, while COBOL and the twelve Bridge/Sample snapshots remain bound to `0.4.0` |

## Current Source Bindings

| Language | Source version | Source tag | `SPEC_VERSION` |
| --- | --- | --- | --- |
| Go | `v2.27.0` | `go/v2.27.0` | `0.5.0` |
| Python | `0.29.0` | `python/v0.29.0` | `0.5.0` |
| TypeScript | `0.29.0` | `typescript/v0.29.0` | `0.5.0` |
| Java | `0.29.0` | `java/v0.29.0` | `0.5.0` |
| Rust | `0.28.0` | `rust/v0.28.0` | `0.5.0` |
| C | `0.31.0` | `c/v0.31.0` | `0.5.0` |
| C# | `0.26.0` | `csharp/v0.26.0` | `0.5.0` |
| PowerShell | `0.22.0` | `powershell/v0.22.0` | `0.5.0` |
| PHP | `0.28.0` | `php/v0.28.0` | `0.5.0` |
| Swift | `0.25.0` | `swift/v0.25.0` | `0.5.0` |
| Julia | `0.25.0` | `julia/v0.25.0` | `0.5.0` |
| R | `0.28.0` | `r/v0.28.0` | `0.5.0` |
| Haskell | `0.24.0` | `haskell/v0.24.0` | `0.5.0` |
| Fortran | `0.25.0` | `fortran/v0.25.0` | `0.5.0` |
| C++ | `0.26.0` | `cpp/v0.26.0` | `0.5.0` |
| Dart | `0.23.0` | `dart/v0.23.0` | `0.5.0` |
| Ruby | `0.27.0` | `ruby/v0.27.0` | `0.5.0` |
| MATLAB | `0.24.0` | `matlab/v0.24.0` | `0.5.0` |
| Octave | `0.24.0` | `octave/v0.24.0` | `0.5.0` |
| Perl | `0.23.0` | `perl/v0.23.0` | `0.5.0` |
| Delphi | `0.24.0` | `delphi/v0.24.0` | `0.5.0` |
| OCaml / Caml | `0.25.0` | `ocaml/v0.25.0` | `0.5.0` |
| Objective-C | `0.23.0` | `objc/v0.23.0` | `0.5.0` |
| Elixir | `0.27.0` | `elixir/v0.27.0` | `0.5.0` |
| Nim | `0.23.0` | `nim/v0.23.0` | `0.5.0` |
| V | `0.23.0` | `v/v0.23.0` | `0.5.0` |
| D | `0.23.0` | `d/v0.23.0` | `0.5.0` |
| Erlang | `0.26.0` | `erlang/v0.26.0` | `0.5.0` |
| Zig | `0.24.0` | `zig/v0.24.0` | `0.5.0` |
| Lua | `0.24.0-1` | `lua/v0.24.0` | `0.5.0` |
| COBOL | `0.21.0` | `cobol/v0.21.0` | `0.4.0` |
