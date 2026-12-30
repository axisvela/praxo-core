# Release Requirements

The praxo-core common part, Go reference core, language Core implementations,
optional adapters, and the shared specification have independent version lines.
A release must document its scope and compatibility impact.

## Required Evidence

- Update the applicable version file, changelog, and user-facing release notes.
- Pass build, tests, API checks, and security checks for the affected artifact.
- Core implementations pass their declared conformance vectors and parity checks.
- Review dependency licenses and generate applicable SBOMs and checksums.
- Publish a release manifest with the tag, commit SHA, version, spec version,
  Go toolchain, SBOM scope, and every attachment hash. Checksums cover the
  archive, SBOM, and manifest; the checksum file does not list itself.
- Verify release tags; signed tags are preferred and exceptions are documented.
- Verify installation from the artifact users will actually consume.

## Source and Published Versions

`source_version` in `language/registry-metadata.json` records canonical working
source and may lead `published_version` while source tags and registry packages
are still pending. Generated views (the `support.md` freshness table,
`coding-agents.md`, and the root README registry column) must be refreshed with
`sync_language_registry_docs` and `sync_support_status`, never edited to hide
the gap.

Documentation, CI-gate, or metadata-only changes do not publish registry packages
or create tags just to make `source_version` equal `published_version`.
`published_version` and consumer starter pins stay on verified published
artifacts until a real release. Minor source bumps are reserved for
user-observable source changes (public APIs, contract behavior, or runnable bug
fixes) or an explicitly agreed batch window recorded in `contract.json`
(`minorSourceBump`). A Java `release_jar_version` points at the latest built
GitHub Release JAR and is likewise separate from untagged working source.

## Automated Checks

The `ci` workflow is layered. Push and pull-request runs execute the Go core
gate plus jobs for changed `language/<lang>` paths; shared `spec/`, `scripts/`,
or workflow changes force the full matrix. The complete matrix runs nightly and
on manual dispatch; release workflows run their own gates on language tags.
Skipped language jobs are intentional for unaffected paths.

`pr-gate` is the branch-protection required check. Its `changes` job classifies
changed paths with `scripts.ci.ci_changes` and fans out to direct `docs-build`,
`core-runtime`, `python-runtime`, `typescript-runtime`, and `java-runtime`
jobs. Each runtime job runs build, conformance, API snapshot, and public
self-tests on its own Ubuntu job for its selected scope, including TypeScript
checks without any external KELIVELA SDK checkout. The final `pr-gate` job runs
`scripts.ci.evaluate_pr_gate` with the GitHub `needs` context and fails closed
when a selected job is missing, skipped, failed, or cancelled, or when an
unselected job reports failure; docs-only changes require only `changes` and
`docs-build`.

The root `release.yml` workflow (root `v*` tags) and the Go
`release-go.yml` workflow (`go/v*` tags) each require successful `ci` and `docs`
push workflows for the tagged commit's exact SHA on `main`, before a separate
job receives release-write permissions. Missing, unfinished, skipped,
cancelled, or failed runs block publication; an older successful attempt cannot
mask a newer failed attempt. Checks from another commit, branch, repository, or
pull request do not satisfy this requirement. The release gate also verifies
same-commit `ci-core`, `ci-security`, `ci-adapters`, `ci-python`,
`ci-typescript`, and `ci-java` runs when present: `changes` and the required
runtime or conformance jobs (`test`, `spec-conformance`, `module-security`,
`adapters`, `python-conformance`, `typescript-conformance`,
`java-conformance`) must succeed, and a skipped required job blocks release.

`spec/published-package-bindings.json` records which source tag and contract
version each recorded published package version represents, including lagging
registries such as Java Maven Central and MATLAB; it is validated by
`scripts.checks.check_published_package_bindings` and does not replace
source-version metadata. Publish workflows for crates.io, NuGet, RubyGems,
LuaRocks, Maven Central, and npm verify post-publication registry retrieval and
artifact digest with `scripts.release.post_publish_registry_smoke`; a failed
retrieval fails the workflow. When a hosted runner cancels a job before
acquisition, inspect the run with
`python -m scripts.ci.rerun_unacquired_jobs --repo axisvela/praxo-core --run-id <id>`;
the command defaults to dry-run, selects only cancelled jobs with an empty
`runner_name` and zero steps (or a capacity annotation), blocks mixed runs that
would also rerun unrelated failed jobs unless `--allow-mixed-run` is explicit,
and posts a rerun only with `--execute`.

Documentation builds run for every push to `main`, including source-only changes,
so the same-commit requirement is attainable. Pull-request documentation builds
remain path-filtered. These checks observe GitHub Actions state at verification
time; they do not lock later reruns or replace compatibility, artifact-installation,
signature, and release-scope review. A green workflow is not by itself a reason
to create a new version tag.

Before creating a tag, run the local metadata check:

```bash
python -m scripts.release.check_release_metadata
```

It checks that root `VERSION` and `language/go/VERSION` are independent valid
versions, that `language/go/api/<go-version>.txt`, both common release-note
pages and indexes, the changelog, the Go module major, and the coding-agent
package map agree, and that public Go install pins track the Go source version.
It also rejects a Behavior Lab matrix without a full revision and any CI job
label that presents a recorded run as current. This check is structural; it
does not replace the same-commit CI requirement.

Root `VERSION` may describe a prepared common-part source version ahead of
publication. In that case both release-note pages must contain
`**Status:** prepared`, and both indexes must mark its row `**prepared**` while
keeping the current-release marker on the published common release. Go source
version changes are tracked separately through `language/go/VERSION`, its API
snapshot, registry metadata, and the coding-agent package map. Registry-facing
README, installation entry points, and coding-agent package maps use the
current source version or an unpinned install command instead of the recorded
published version; historical publication remains in metadata and the release
index. Prepared notes must not carry release-date, publication, or source-tag
evidence. Registry metadata retains recorded availability and source tags
until evidence changes; a prepared version is not a new source tag. Passing
this structural check authorizes neither tagging nor publication.

Manual dispatch runs only the read-only prerequisite for the selected commit.
The publication job in `release.yml` additionally requires a root `v*` tag push;
`release-go.yml` requires a `go/v*` tag push. Both are skipped on manual runs,
allowing live gate validation without creating a tag or release.

## Tag-Push Verification and Fallback

After pushing a language tag, verify that a push-triggered release run exists:

```bash
gh run list --workflow=release-ruby.yml --limit 3
```

On 2026-11-21, four language tags (`ruby/v0.9.2`, `powershell/v0.8.1`,
`perl/v0.7.1`, and `lua/v0.8.1`) were pushed successfully, but GitHub created no
tag-push release runs. The workflow files, tag patterns, and tag targets were
valid; dispatching the same workflows on the tag refs built and published
successfully. Treat tag-push delivery as best-effort and verify it every time.

If the run is missing, dispatch on the tag ref so the build still uses the
tagged commit:

```bash
gh workflow run release-ruby.yml --ref ruby/vX.Y.Z -f target=publish
```

Use `-f target=build-only` when validating a tag without publishing. Do not move
an existing tag after a failed build; fix the source and create a new patch tag.

## Artifact Evidence

`release-manifest.json` records the release version, tag, full commit SHA, spec
version, reported Go toolchain, SBOM scope, and the size and SHA-256 of each
attachment. `SHA256SUMS` covers the source archive, `sbom.json`, and the
manifest. The common release SBOM scope is the included Go module's dependencies
only; the Go source release uses the `language/go` root module scope. Neither is
a combined SBOM for every independent adapter, language Core, or native
dependency. Record that distinction instead of presenting the Go SBOM as a
complete archive inventory.

## Go Module Publication

The Go reference source lives at `language/go/` and its module path is
`github.com/axisvela/praxo-core-go/v2`. The canonical monorepo remains the
source of truth; the `axisvela/praxo-core-go` repository is the publication
mirror that carries the Go module tags (`vX.Y.Z`) consumed by the Go module
proxy and pkg.go.dev. Synchronize and verify that mirror before treating a Go
module version as published. Canonical Go source releases are tagged
`go/vX.Y.Z` in the monorepo and handled by `.github/workflows/release-go.yml`;
their source release assets use the `praxo-core-go-` archive prefix. Root
`vX.Y.Z` tags are reserved for the praxo-core common part and must not be used
as Go source or module tags after `2.20.0`.

## Tag Names

GitHub Latest Release is reserved for stable root common-part `vX.Y.Z`
releases. The root `release.yml` workflow explicitly uses `gh release create
--latest`. Go source, language, specification, and adapter GitHub releases must
explicitly use `--latest=false` (REST `make_latest: "false"`); do not rely on
`legacy` ordering. The Go module publication repository manages its own Latest
release separately. Registry-only workflows do not create GitHub releases and
need no Latest flag. The manual `release-language-source.yml` workflow publishes
notes for an existing language or `go/vX.Y.Z` source tag with `--verify-tag
--latest=false`; it does not run package gates or publish to registries. Only
dispatch it after the release evidence is complete. Discover independent
versions through the [Language Release Index](../../languages/registry-status.md).

| Artifact | Tag |
| --- | --- |
| praxo-core common part | root `vX.Y.Z` |
| Go reference core source | `go/vX.Y.Z` |
| Go reference core module | `vX.Y.Z` on `axisvela/praxo-core-go` |
| Shared specification | `spec/vX.Y.Z` |
| Language Core | `<language>/vX.Y.Z` |
| Optional Go adapter | `adapters/<name>/vX.Y.Z` |

Tags and `VERSION` files use plain `X.Y.Z` versions. Do not add pre-release
suffixes such as `-rc.1`, `-beta`, or `-alpha`. Existing tags are immutable.

Repository tag rulesets protect root `refs/tags/v*` and language-shaped
`refs/tags/*/v*` tags (including `go/v*`) against deletion, updates, and
non-fast-forward moves; the Go publication repository protects its own
unprefixed module tags. `python -m scripts.checks.check_version_tags` verifies
that the root, Go source, and contract tags exist under those namespaces and
match their version files.

## Language Release Notes

Each language Core keeps its release notes in `language/<language>/CHANGELOG.md`
next to the implementation. The language `README.md` links that file, and the
public language page includes the README, so one file serves source consumers
and the documentation site.

- Keep the package version, `SDK_VERSION`, source tag, and notes in agreement.
- Use patch versions for fixes, minor versions for additive functionality under
  `1.0.0`, and a major version for breaking changes.
- Separate source-tag releases from package-registry publication and state which
  one the notes describe.
- Record Added, Changed, Fixed, and Compatibility sections when applicable.
- Do not move language notes into the root changelog or a shared release page;
  the root changelog remains the cross-language summary.
Core releases declare their supported contract version. The root release workflow handles only root `v*` common-part tags; `release-go.yml` handles `go/v*` Go source tags; a source tag for a Core implementation or adapter does not by itself publish a package-registry artifact.

Python publication uses PyPI Trusted Publishing through
`.github/workflows/release-python.yml`. A `python/vX.Y.Z` tag must match
`pyproject.toml`, `praxo.__version__`, and `praxo.SPEC_VERSION`. Manual dispatch
defaults to `build-only`; TestPyPI or PyPI publication requires an explicit
selection. TestPyPI needs its own trusted publisher. Configure the
PyPI trusted publisher for owner, repository, workflow filename, and environment
before creating the first tag. The PyPI workflow field must be exactly
`release-python.yml`; a generic `workflow.yml` value will not match this
repository.

TypeScript has a separate npm workflow,
`.github/workflows/release-typescript.yml`. It verifies the package name,
repository URL, version, and `typescript/v*` tag; a tag stages the package for
maintainer approval by default. Direct `npm publish` is an explicit manual
target and requires that action in the npm trusted-publisher configuration.
The first npm package was published as `0.1.2` with a short-lived bypass token
because staged approval was unavailable; that release has no provenance claim.
npm trusted publishers require an existing package, so configure the trusted
publisher before the next release. Do not use a long-lived automation token for
routine publication.
Java publication uses `.github/workflows/release-java.yml`. A `java/vX.Y.Z` tag
must match `language/java/pom.xml`; the tag workflow compiles, runs conformance
and self-tests, seals the Maven payload, uploads the package artifact, and
creates or updates the canonical `java/vX.Y.Z` GitHub Release with the three
JARs, `pom.xml`, and `SHA256.json`. It also uploads the same sealed assets to
the matching `vX.Y.Z` release in `axisvela/praxo-core-java` when that release
exists. Maven Central publication is a manual dispatch with target `publish`,
because the account has a limited monthly deployment quota; use it only after
the Java source tag has stabilized. Configure environment `maven-central` and
secrets `MAVEN_CENTRAL_USERNAME`, `MAVEN_CENTRAL_PASSWORD`, and
`MAVEN_GPG_PRIVATE_KEY`. Manual dispatch defaults to `build-only`; setting
`release_tag` to `java/vX.Y.Z` rebuilds that tag and refreshes its release
assets without building from `main`.

Rust publication uses crates.io Trusted Publishing through
`.github/workflows/release-rust.yml`. A `rust/vX.Y.Z` tag must match the
`Cargo.toml` package version. The build job runs tests, conformance, and the API
snapshot, then a `cargo publish --dry-run`; the publish job obtains a temporary
token with `rust-lang/crates-io-auth-action` and skips a version that is already
published. Configure the crates.io trusted publisher with workflow filename
`release-rust.yml` and environment `crates-io` before the first tag. Manual
dispatch defaults to `build-only`.

Ruby publication uses RubyGems Trusted Publishing through
`.github/workflows/release-ruby.yml`. A `ruby/vX.Y.Z` tag must match
`language/ruby/VERSION`. Configure the pending trusted publisher with workflow
filename `release-ruby.yml` and environment `rubygems`; the workflow runs
conformance, the API snapshot, the native tests, builds the gem, and pushes it
with a short-lived RubyGems token. Manual dispatch defaults to `build-only`.

Lua publication uses `.github/workflows/release-lua.yml`. A `lua/vX.Y.Z` tag
must match `language/lua/VERSION` and the `praxo-core-X.Y.Z-1.rockspec`. The
build job runs conformance, the API snapshot, and native tests, then packs the
source rock, installs it into a clean tree, and runs the installed smoke before
uploading the artifact. Configure environment `luarocks` and repository secret
`LUAROCKS_API_KEY`; the publish job skips an already published revision.
Manual dispatch defaults to `build-only`.

Perl publication uses `.github/workflows/release-perl.yml`. A `perl/vX.Y.Z` tag
must match `language/perl/VERSION` and `Makefile.PL`. The build job runs the
gates, builds and tests the distribution, and uploads the CPAN tarball.
Configure environment `cpan` and secrets `PAUSE_USER` and `PAUSE_PASSWORD`.

Haskell publication uses `.github/workflows/release-haskell.yml`. A
`haskell/vX.Y.Z` tag must match `language/haskell/praxo-core.cabal`; the build
job runs the native tests and `cabal sdist`. Configure environment `hackage` and
secret `HACKAGE_TOKEN`.

Elixir publication uses `.github/workflows/release-elixir.yml` for both the Hex
package and HexDocs. A `elixir/vX.Y.Z` tag must match `language/elixir/VERSION`;
configure environment `hex` and secret `HEX_API_KEY`.

Julia registration uses `.github/workflows/release-julia.yml` for tag
validation and tests, then JuliaRegistrator for the General Registry pull
request. No repository secret is required.

R uses `.github/workflows/release-r.yml` for `R CMD build` and `R CMD check`.
r-universe builds from the GitHub repository and `language/r` subdirectory; CRAN
submission is a separate manual review after the same checks pass.

Nim publication uses the `nim-lang/packages` pull-request list with
`"subdir": "language/nim"`; Nimble derives versions from Git tags. PowerShell
Core publication builds the C# Core, bundles `Praxo.Core.dll`, runs wrapper and
API snapshot checks, and publishes `praxo-core-ps` through
`.github/workflows/release-powershell.yml` with environment
`powershell-gallery` and secret `PSGALLERY_API_KEY`. The bridge package
`praxo-core-ps-br` is built by `.github/workflows/release-powershell-bridge.yml`
with bundled `cmd/praxo-bridge` binaries for Linux, Windows, and macOS. Objective-C publication
uses `.github/workflows/release-cocoapods.yml` with environment `cocoapods` and
secret `COCOAPODS_TRUNK_TOKEN`. Swift, V, and bridge packages require the
split-repository or package-format steps recorded in each implementation's
`PUBLISHING.md`.

A source tag or successful build does not establish that PyPI publication
occurred.

## Consumer Guidance

Use [release notes](../../releases/index.md) to review changes, then follow the
artifact's documented installation method. Check [compatibility](../status/version-compatibility.md)
and [Core support](../../languages/support.md) before upgrading. Product release versions
are independent from framework versions.
