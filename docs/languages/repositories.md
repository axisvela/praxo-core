# Language Repositories

PRAXO-CORE is a multi-language framework. Go is the reference implementation;
other implementations have independent packages and dedicated repositories so
that language-specific discovery does not depend on finding a subdirectory in a
Go-oriented monorepo.

The canonical source, specification, and release workflows remain in
[`axisvela/praxo-core`](https://github.com/axisvela/praxo-core). A dedicated
repository is either a publication source or a discovery mirror; the registry
version remains the authority for what consumers install.

## Implemented Languages

| Language | Repository | Role |
| --- | --- | --- |
| Go | [axisvela/praxo-core-go](https://github.com/axisvela/praxo-core-go) | Go module publication mirror of `language/go` and `spec/`; module path `github.com/axisvela/praxo-core-go/v2` |
| Python | [axisvela/praxo-core-python](https://github.com/axisvela/praxo-core-python) | Discovery mirror of `language/python`; includes `spec/` for conformance |
| TypeScript | [axisvela/praxo-core-typescript](https://github.com/axisvela/praxo-core-typescript) | Discovery mirror of `language/typescript`; includes `spec/` for conformance |
| Java | [axisvela/praxo-core-java](https://github.com/axisvela/praxo-core-java) | Discovery mirror of `language/java`; includes `spec/` and mirrors sealed JAR release assets when the matching release exists |
| Rust | [axisvela/praxo-core-rust](https://github.com/axisvela/praxo-core-rust) | Discovery mirror of `language/rust`; includes `spec/` |
| C# / .NET | [axisvela/praxo-core-csharp](https://github.com/axisvela/praxo-core-csharp) | Discovery mirror of `language/csharp`; includes `spec/` |
| R | [axisvela/praxo-core-r](https://github.com/axisvela/praxo-core-r) | Discovery mirror of `language/r`; includes `spec/` |
| Elixir | [axisvela/praxo-core-elixir](https://github.com/axisvela/praxo-core-elixir) | Discovery mirror of `language/elixir`; includes `spec/` |
| Ruby | [axisvela/praxo-core-ruby](https://github.com/axisvela/praxo-core-ruby) | RubyGems publication source |
| PHP | [axisvela/praxo-core-php](https://github.com/axisvela/praxo-core-php) | Packagist publication source |
| Lua | [axisvela/praxo-core-lua](https://github.com/axisvela/praxo-core-lua) | Dedicated Lua repository |
| Swift | [axisvela/praxo-core-swift](https://github.com/axisvela/praxo-core-swift) | Swift Package Index source |
| Julia | [axisvela/PraxoCore.jl](https://github.com/axisvela/PraxoCore.jl) | Julia General Registry mirror |
| V | [axisvela/praxo-core-v](https://github.com/axisvela/praxo-core-v) | Split V repository |
| OCaml | [axisvela/praxo-core-ocaml](https://github.com/axisvela/praxo-core-ocaml) | Split OCaml repository |
| Nim | [axisvela/praxo-core-nim](https://github.com/axisvela/praxo-core-nim) | Split Nim repository |
| D | [axisvela/praxo-core-d](https://github.com/axisvela/praxo-core-d) | DUB publication source |
| Erlang | [axisvela/praxo-core-erlang](https://github.com/axisvela/praxo-core-erlang) | Discovery mirror of `language/erlang`; includes `spec/` |
| Perl | [axisvela/praxo-core-perl](https://github.com/axisvela/praxo-core-perl) | Discovery mirror of `language/perl`; includes `spec/` |
| Haskell | [axisvela/praxo-core-haskell](https://github.com/axisvela/praxo-core-haskell) | Discovery mirror of `language/haskell`; includes `spec/` |
| Dart | [axisvela/praxo-core-dart](https://github.com/axisvela/praxo-core-dart) | Discovery mirror of `language/dart`; includes `spec/` |
| Zig | [axisvela/praxo-core-zig](https://github.com/axisvela/praxo-core-zig) | Discovery mirror of `language/zig`; includes `spec/` |
| C | [axisvela/praxo-core-c](https://github.com/axisvela/praxo-core-c) | Discovery mirror of `language/c`; includes `spec/` |
| C++ | [axisvela/praxo-core-cpp](https://github.com/axisvela/praxo-core-cpp) | Discovery mirror of `language/cpp`; includes `spec/` |
| Fortran | [axisvela/praxo-core-fortran](https://github.com/axisvela/praxo-core-fortran) | Discovery mirror of `language/fortran`; includes `spec/` |
| COBOL | [axisvela/praxo-core-cobol](https://github.com/axisvela/praxo-core-cobol) | Discovery mirror of `language/cobol`; includes `spec/` |
| PowerShell | [axisvela/praxo-core-powershell](https://github.com/axisvela/praxo-core-powershell) | Discovery mirror of `language/powershell`; includes `spec/` |
| MATLAB | [axisvela/praxo-core-matlab](https://github.com/axisvela/praxo-core-matlab) | Discovery mirror of `language/matlab` with the shared MATLAB/Octave core |
| GNU Octave | [axisvela/praxo-core-octave](https://github.com/axisvela/praxo-core-octave) | Discovery mirror of `language/octave` with the shared MATLAB/Octave core |
| Delphi / Free Pascal | [axisvela/praxo-core-delphi](https://github.com/axisvela/praxo-core-delphi) | Discovery mirror of `language/delphi`; includes `spec/` |
| Objective-C | [axisvela/praxo-core-objc](https://github.com/axisvela/praxo-core-objc) | Discovery mirror of `language/objc`; includes `spec/` |

## Sample And Tutorial Mirrors

Sample-only languages remain samples over a host Core rather than independent
Core implementations or packages. Their dedicated mirrors collect tutorials,
examples, and reference applications and link to the host Framework
Implementation repository and documentation:

| Language | Repository | Host Core | Scope |
| --- | --- | --- | --- |
| JavaScript | [axisvela/praxo-core-javascript](https://github.com/axisvela/praxo-core-javascript) | [TypeScript](https://github.com/axisvela/praxo-core-typescript) | `language/javascript` tutorials, examples, and reference application; no separate package |
| Kotlin | [axisvela/praxo-core-kotlin](https://github.com/axisvela/praxo-core-kotlin) | [Java](https://github.com/axisvela/praxo-core-java) | `language/kotlin` tutorials, examples, and reference application; no separate package |
| Clojure | [axisvela/praxo-core-clojure](https://github.com/axisvela/praxo-core-clojure) | [Java](https://github.com/axisvela/praxo-core-java) | `language/clojure` tutorials, examples, and reference application; no separate package |
| Groovy | [axisvela/praxo-core-groovy](https://github.com/axisvela/praxo-core-groovy) | [Java](https://github.com/axisvela/praxo-core-java) | `language/groovy` tutorials and examples; no separate package |
| Scala | [axisvela/praxo-core-scala](https://github.com/axisvela/praxo-core-scala) | [Java](https://github.com/axisvela/praxo-core-java) | `language/scala` tutorials, examples, and reference application; no separate package |

Each sample mirror carries a tag-only mirror tag (`v0.9.0` for JavaScript;
`v0.11.0` for Kotlin, Clojure, Groovy, and Scala) bound to its canonical sample
source tag and synchronizing monorepo commit. These tags do not publish packages
or registry releases. The Java-hosted sample mirrors document Java Core Maven Central coordinates
(`0.29.0`, published on Maven Central); built GitHub Release JARs are documented
as optional local-JAR alternatives, not required Central fallbacks.

The Go implementation lives under `language/go/` and is published as module
`github.com/axisvela/praxo-core-go/v2` from `axisvela/praxo-core-go`. The mirror
layout flattens `language/go/` to the repository root and includes `spec/`,
examples, tutorials, and application sources. Bridges under `bindings/` remain
in the monorepo.

## Automated Refresh

`.github/workflows/language-mirrors.yml` rebuilds the 27 mirrors when
copied sources or README inputs change on `main`: 22 Core/publication mirrors
and five sample/tutorial mirrors. These include `language/`,
`spec/`, `LICENSE`, `language/go` (including `pkg/`, `adapters/`, `cmd/`,
`internal/`, `api/`, `benchmarks/`, `tests/`, examples, tutorials, and application
sources), Go module and version files, copied root documents,
`docs/languages/go/index.md`, and the mirror generators and tests. Pull requests touching those inputs run tests and a local dry-run.
It needs a `PRAXO_MIRROR_TOKEN` secret with push access to the mirror repositories. A manual
`workflow_dispatch` run with `mode=check` reports drift without pushing. When the
secret is not configured, the sync job emits a warning and skips the push.

The publication-source repositories (Ruby, PHP, Lua, Swift, Julia, V,
OCaml, Nim, and D) are intentionally excluded because they have their own release
layouts and workflows; Go uses its dedicated flattened publication-mirror layout. They must be updated through their publication process,
not by overwriting them with the mirror layout.

Sample-only implementations (Kotlin, Scala, Groovy, Clojure, VB.NET, F#,
JavaScript, and OpenCL) stay in the monorepo as examples over their host Core.
Their examples are valuable validation paths over the Java, C#, TypeScript, or C
hosts. JavaScript, Kotlin, Clojure, Groovy, and Scala also have sample
discovery mirrors for tutorials, examples, and reference applications; they are
not independent Core implementations or packages and do not need an independent
Core repository unless promoted to a separately versioned Core with a named
consumer and maintainer. VB.NET, F# and OpenCL remain monorepo-only samples.

## Why Mirrors Include `spec/`

A Core or publication mirror keeps the canonical `language/<language>` tree and
the shared `spec/` vectors so its tests and conformance runner work. A
sample/tutorial mirror keeps the sample `language/<language>` tree, examples,
reference applications, and host links, but deliberately omits `spec/` and
vendored host Core source. Neither replaces the monorepo release workflow.
Mirrors are refreshed from the canonical source; if a mirror lags, use the
monorepo and the registry version. Do not infer registry availability,
conformance, or production readiness from the existence of a repository.

The mirror's `main` branch follows current canonical source; it is not a release
snapshot. Source tags in mirror READMEs refer to `axisvela/praxo-core`, not
necessarily tags available in the mirror. Branch refreshes do not publish tags
or registry packages. Application directories contain reference application
sources; consult each README for scope and validation rather than assuming all
applications are complete.

## Adding or Updating a Repository

1. Keep the canonical source under `language/<language>` in the monorepo, including Go under `language/go`.
2. Mirror that source plus `spec/`, `LICENSE`, and a language-specific README for Core/publication mirrors; sample mirrors copy the sample tree, `LICENSE`, README, and host links without `spec/` or host Core source.
3. Reuse the language README's registry, install, and scope text; link back to
   the canonical source and documentation.
4. Run the language's conformance and tests in the mirror before publishing it.
5. Add the repository to this page and to the language's `REGISTRY.md` or
   `llms.txt` entry when it becomes active.
