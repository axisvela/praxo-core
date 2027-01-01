# CI Workflows

CI is split by path so a language-only change does not run the full matrix.
`ci.yml` is the small release gate; `portfolio.yml` owns scheduled full runs.

## Workflow Map

| Workflow | Scope | Triggered by |
| --- | --- | --- |
| `ci.yml` | Release gate: change classification and routing/script checks | Every main push; path-filtered PRs; manual dispatch |
| `ci-core.yml` | Go core tests, race, fuzz, quality, containment, spec/privacy, published consumer, bridges | Core and shared contract paths |
| `ci-security.yml` | Module-security matrix | Go module, adapter, and dependency paths |
| `portfolio.yml` | Full cross-platform consumer, SDK, sample, bridge, and example portfolio | Schedule and manual dispatch only |
| `ci-tutorial-<language>.yml` | Tutorial jobs for one language | That language's `Tutorial/**` paths |
| `ci-delphi.yml` | Delphi conformance | `language/delphi/**` |
| `ci-python.yml` | Python conformance and consumer | `language/python/**` |
| `ci-typescript.yml` | TypeScript conformance, consumer, JavaScript sample | `language/typescript/**` |
| `ci-java.yml` | Java conformance, consumer, Kotlin/Scala/Groovy/Clojure samples | `language/java/**` |
| `ci-rust.yml` | Rust conformance | `language/rust/**` |
| `ci-dotnet.yml` | C# conformance and PowerShell Core | `language/csharp/**`, `language/powershell/**` |
| `ci-ruby.yml`, `ci-php.yml`, `ci-elixir.yml`, `ci-erlang.yml`, `ci-lua.yml` | Per-language core, consumer, and package checks | That language's source paths |
| `ci-native.yml` | C, C++, Fortran, COBOL, OpenCL sample | Their paths and `language/opencl/examples/**` |
| `ci-swift.yml` | Swift packaged tests, conformance, API snapshot, artifact consumer | `language/swift/**` |
| `ci-optional.yml` | Haskell, Dart, Julia, R | Their `language/<language>/**` paths |
| `ci-optional2.yml` | MATLAB, Octave, OCaml, Objective-C, Nim, V, D, Zig, Perl | Their `language/<language>/**` paths |
| `ci-adapters.yml` | Adapter modules and adapter module-security | `language/go/adapters/**` |
| `ci-examples-<language>.yml` | Per-language example matrix | That language's `examples/**` paths and shared-runtime inputs |
| `ci-examples.yml` | Go examples, SDK examples, Go consumer and recipes | `language/go/examples/**` and selected language example paths |
| `docs.yml` | Documentation build, registry checks, consumer pins | `docs/**`, metadata, selected scripts and workflows |
| `ci-applications.yml` | Reference applications | Application directories and Go/core dependencies |
| `ci-tutorials.yml` | Tutorial catalog and cross-SDK tutorial service integration | Catalog inputs; full requests |
| `ci-labs.yml` | Behavior and compatibility labs | Lab/core changes, schedule, manual dispatch |
| `ci-bridge.yml` | Go bridge and shared-runtime bindings | Bridge and Go/core dependencies |

Release workflows use `release-<language>.yml`; registry-specific manual publishers may add a suffix, such as `release-delphi-dpm.yml`. That DPM (delphi.dev) workflow requires a licensed self-hosted Windows Delphi runner and a Delphi `.dspec`. `portfolio.yml` is outside the `ci*.yml` generator and runs only on schedule or manual dispatch. `ci.yml` is the small release gate; language and tutorial workflows own their ordinary checks, so a PHP tutorial change does not materialize unrelated tutorial checks. Workflow names encode the layer and subject; job names retain the language/topic prefix.

Shared changes under `spec/` and `.github/actions/`, plus scripts without an
explicit docs-only scope, still trigger full test matrices. Known documentation,
registry/discovery, and mirror helpers are listed in `DOCS_SCRIPTS` in
`scripts/ci/ci_changes.py`; they run docs/mirror validation rather than SDK runtimes.
Routing and coverage scripts are listed in `CI_SCRIPTS` and run the routing/docs
checks without starting runtime portfolios.
Discovery JSON and SDK documentation Markdown, README, REGISTRY, and llms entries
also stay in docs/mirror/catalog checks, including nested tutorial READMEs.
Markdown under normative `spec/` is still a shared contract input, except the
documentation-only implementation status page `spec/languages.md`. The exact
release bindings in `spec/implementation-bindings.json` are also metadata: they
run contract-catalog and binding validators in `docs.yml`, not SDK matrices.
Changing them together with an SDK manifest still runs that SDK and its actual
shared-runtime dependents. Adding a wire/vector or `SPEC_VERSION` change to the
same commit restores full shared-contract verification. Markdown in
source directories, such as embedded prompts, retains runtime checks unless it
matches a conventional documentation filename or documentation directory.
Package/build manifests still select runtime
gates because they can change actual dependencies.
Each test workflow also runs fully when its own workflow file changes or when
manually dispatched. Other workflow changes do not request a global full run.
Scheduled runs remain full runs.

Generated trigger, concurrency, and change-filter-only edits run routing checks
without rerunning unchanged runtime jobs. The classifier compares the workflow
at the event's base and head commits; changed execution steps, runners, or
permissions still select runtime checks. Missing revisions fail closed.

Root README and ordinary documentation-only changes are handled by `docs.yml`.
Tutorial catalog documentation also runs the catalog check, not every tutorial.
PR triggers remain path-filtered. Every main push starts both `ci.yml` and
`docs.yml` because the release gate requires successful main-push results from
both workflows for that exact commit; manual runs cannot substitute. Docs-only
and independently owned SDK/application pushes run the real `ci.yml` changes
and routing checks without selecting its runtime portfolio. Dedicated SDK gates
remain scoped. Mirror pull-request checks are isolated from serialized mirror
writes.

C# Core releases pack, validate, and upload only the exact `Praxo.Core` version;
they do not rebuild or republish an unchanged optional adapter. C# publication
runs are serialized and never cancelled midway through registry writes.

Jobs are filtered before expanding their matrices. SDK source changes select that SDK's
tests, consumers, packaging, and dependent shared-runtime
samples. Example changes select the example bundle only for the changed SDK;
tutorial changes select tutorial jobs; application-only changes select application jobs, not SDK or consumer
jobs. Go/core changes retain Go, bridge, adapter, security, and quality coverage.
Their paths are excluded from unrelated SDK workflow triggers, so even their
`changes` filter runners are not allocated. OCaml packaging likewise excludes
release-binding metadata, historical release records, and generated coding-agent introductions.
Ordinary push/PR jobs belong to their dedicated workflows. Duplicate portfolio
jobs in `ci.yml` run only for full requests; unique portfolio gates remain scoped.
Labs run for lab/core changes, schedule, or manual dispatch. Lab language arguments are intersections with the selected languages, and their
toolchain setup and build steps are filtered too. The bundled SDK examples keep
all their checks but execute only the selected SDK's steps. Cross-SDK service
integration runs require a full request.

`LANGUAGE_SCRIPTS` scopes the PHP package builder and tests to PHP. The Ubuntu
`php-package` gate runs `scripts/languages/php/test_php_package.py` with PHP and Composer;
documentation uses an explicit metadata test list instead of discovering runtime
script tests on README-only changes. The full-only portfolio `script-tests` job
retains the complete script test suite, including tests without a dedicated owner.
Superseded push and pull-request test runs are cancelled within the same workflow
and event/ref; manual and scheduled runs are not cancelled by those runs.

## Adding or Changing a Language Workflow

1. Add the workflow under `.github/workflows/`.
2. Include the language's conformance, consumer, and sample jobs with explicit
   `language/<language>` paths in commands or working directories.
3. Run `python -m scripts.ci.sync_ci_routing` to regenerate triggers and job filters.
4. Run `python -m scripts.ci.sync_ci_routing --check` and
   `python -m unittest discover -s scripts -t . -p test_ci_changes.py -v`, plus
   `python -m unittest discover -s scripts -t . -p test_ci_execution.py -v` (PyYAML),
   and `python -m unittest scripts.ci.test_ci_release_routing -v`.
5. Review indirect dependencies in `scripts/ci/ci_changes.py`. The generator reads
   explicit language paths, consumer job names, scoped scripts, and lab selections;
   dependencies hidden inside other scripts need explicit routing and tests.
6. Update the branch protection required checks to the new
   `<workflow> / <job>` names.

## Required Checks

Required checks are named `<workflow> / <job>`, for example:

- `ci-python / python-conformance`
- `ci-java / java-conformance`
- `ci-dotnet / csharp-conformance`
- `ci-adapters / adapters`

When a workflow is split, update branch protection in the same change window.
Otherwise pull requests wait for a check name that no longer exists.

## Local Equivalents

Use the commands in the repository `AGENTS.md` for the same language gates. A
path-scoped workflow does not lower the acceptance bar; it only avoids running
unrelated jobs.
