# Framework Implementation Source

Framework Implementations of PRAXO-CORE live in this directory, following the
shared contract with native language APIs. They are not clients for a required
Go service. Brand, package names, and import paths remain unchanged.
Go remains the reference implementation in `language/go/` (module
`github.com/axisvela/praxo-core-go/v2`).

Start with the [Framework Implementation directory](../docs/languages/index.md) for language-specific
installation, build instructions, and limitations, or the
[language matrix](../spec/languages.md) for declared scope and source tags.
Each published implementation directory also has a [registry introduction and
coding-agent entry](REGISTRY-INDEX.md): `REGISTRY.md`, `llms.txt`, and `llms.md`.

Bridge wrappers live in [`bindings/`](../bindings/README.md). Clojure, F#,
Groovy, JavaScript, Kotlin, OpenCL, and Scala are
[samples](REGISTRY-INDEX.md#sample-only-language-directories), not independent
implementations. Visual Basic continues to consume the C# Core implementation
under `csharp/samples/`.

See [repository layout and source migration](../docs/project/status/repository-layout.md)
if your scripts previously used root-level language directories. Package names,
Go imports, contract versions, and existing source tags are unchanged.
