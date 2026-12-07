# Publishing the Delphi/Free Pascal Core

The prepared source version is `0.12.1`; its corrected local descriptor is
`praxo_core.lpk` version `0.12.1.0` with 21 dependency-ordered units. The archive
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
`VERSION` for independent verification. This separate `0.12.1` patch must
not replace the published `delphi/v0.12.0` tag or assets. The published ZIP has
source version `0.12.0`, descriptor version `0.11.0` and only 13 declared units.
See [the packaging-only patch notes](CHANGELOG.md). The source version has been
bumped for preparation; no tag or release has been created. The intended tag is
`delphi/v0.12.1`. Published registry metadata remains at the verified `0.11.0`
GitHub asset baseline; it does not imply OPM indexing.

Verify a fresh build, or an already downloaded remote ZIP without rebuilding:

```bash
python language/delphi/tests/packaged_consumer.py
python language/delphi/tests/packaged_consumer.py --artifact /path/to/PRAXO-CORE.zip --metadata /path/to/PRAXO-CORE.json
python -m unittest discover -s language/delphi/tests -p test_opm.py -v
```

Set `FPC` to the compiler executable if it is not on `PATH`. The artifact check
extracts into a temporary workspace, runs raw-source allow/deny, compiles each
descriptor unit with only preceding compiled units available, then runs the
same allow/deny consumer with no package sources on its search path. It also
checks source/`VERSION`/LPK/JSON versions and ZIP size/hash metadata. JSON
and ZIP SHA256 digests are reported by both the builder and full artifact check
to identify the exact files verified for upload. JSON
defaults to the ZIP's sibling `.json` file. `--mode raw` and `--mode declared`
isolate either compilation/behavior diagnostic; they do not run the full
metadata validation and are not publication gates.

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
