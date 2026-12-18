# Publishing the Delphi/Free Pascal Core

The current source version is `0.14.0`; its local descriptor is
`praxo_runtime.lpk` version `0.14.0.0` with 21 dependency-ordered units. The archive
includes `examples/opm-sample/opm_sample.lpi`, a console project with
deterministic allow and deny checks.
This is the Lazarus Online Package Manager (OPM), not Delphi OPM
(`delphiopm.com`) and not Embarcadero GetIt.

Build the submission files:

```bash
python language/delphi/build_opm.py
```

This creates `language/delphi/build/opm/PRAXO-CORE.zip` and
`language/delphi/build/opm/PRAXO-CORE.json`. The builder rejects version,
descriptor inventory, file-count and dependency-order drift and includes
`VERSION` for independent verification. The unreleased package-name and search
path corrections must ship in a new version, not replace existing tags or
release assets. See [the patch notes](CHANGELOG.md). Building these files does
not publish them or establish OPM indexing.

Verify a fresh build, or an already downloaded remote ZIP without rebuilding:

```bash
python language/delphi/tests/packaged_consumer.py
python language/delphi/tests/packaged_consumer.py --artifact /path/to/PRAXO-CORE.zip --metadata /path/to/PRAXO-CORE.json
python language/delphi/tests/packaged_consumer.py --artifact /path/to/PRAXO-CORE.zip --mode lazarus
python -m unittest discover -s language/delphi/tests -p test_opm.py -v
```

Set `FPC` to the compiler executable if it is not on `PATH`. The artifact check
extracts into a temporary workspace, runs raw-source allow/deny, compiles each
descriptor unit with only preceding compiled units available, then runs the
same allow/deny consumer with no package sources on its search path. It also
compiles a package-style entry named from the descriptor, using its declared
source search paths, and runs the compiled-only allow/deny consumer again. The
entry check models the package dependency graph but does not run Lazarus.
The verifier also
checks source/`VERSION`/LPK/JSON versions and ZIP size/hash metadata. JSON
and ZIP SHA256 digests are reported by both the builder and full artifact check
to identify the exact files verified for upload. JSON
defaults to the ZIP's sibling `.json` file. `--mode raw` and `--mode declared`
isolate either compilation/behavior diagnostic; they do not run the full
metadata validation and are not publication gates. `--mode package` isolates
the package-entry compilation and compiled-only consumer.
`--mode lazarus` requires `lazbuild` (or `--lazbuild /path/to/lazbuild`),
builds the actual package with an isolated Lazarus configuration, and runs the
allow/deny consumer using only Lazarus's compiled output. It fails rather than
skipping when Lazarus is unavailable. This gate is separate from `--mode all`
and is configured in the Delphi CI workflow.

Evidence is limited to Free Pascal 3.2.2 on Windows i386. Compiling the declared
units with FPC verifies their inventory and order, not Lazarus package loading
or IDE installation. Lazarus versions, widgetsets, FPC 3.2.0, Linux/macOS and
commercial Delphi are unverified. Generated JSON therefore leaves Lazarus and
widgetset compatibility empty and lists only FPC 3.2.2; this is not a claim of
support on every FPC 3.2.2 target.

The OPM listing remains unverified. The historical submission thread is
<https://forum.lazarus.freepascal.org/index.php/topic,34297.0.html>; package
assets on GitHub do not establish OPM publication or successful installation.
The OPM wiki is <https://wiki.lazarus.freepascal.org/Online_Package_Manager>.

## DPM (delphi.dev)

The current package is Free Pascal/Lazarus and cannot be published to DPM until
it is ported to the Delphi RTL and a `.dspec` exists. DPM produces Delphi
`.dpkg` files for Delphi 11, 12, and 13; those builds need a licensed RAD Studio
installation on the runner.

- Create an API key on <https://delphi.dev> and store it as the GitHub Actions
  secret `DPM_APIKEY`; never commit it or pass it on a committed command line.
- The manual workflow is `.github/workflows/release-delphi-dpm.yml`. It expects a
  self-hosted Windows runner with the `delphi` label, `dpm.exe` on `PATH`, and
  the target RAD Studio command-line compiler installed.
- DPM's `setapikey` command is not implemented; pass `-apiKey` from the secret.
- The workflow packs the `.dspec` and pushes each `.dpkg` with
  `dpm push ... -source=dpm -apiKey=... -skipDuplicate`.
- DPM CI and publishing references:
  <https://docs.delphi.dev/getting-started/continuous-integration.html> and
  <https://docs.delphi.dev/getting-started/publishing-packages.html>.
