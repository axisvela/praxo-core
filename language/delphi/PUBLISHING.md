# Publishing the Delphi/Free Pascal Core

Source tag `delphi/v0.10.0` maps to OPM package `PRAXO-CORE` version `0.10.0.0`.
The package descriptor is `praxo_core.lpk`; it lists all eleven Core units.
This is the Lazarus Online Package Manager (OPM), not Delphi OPM
(`delphiopm.com`) and not Embarcadero GetIt.

Build the submission files:

```bash
python language/delphi/build_opm.py
```

This creates `language/delphi/build/opm/PRAXO-CORE.zip` and
`language/delphi/build/opm/PRAXO-CORE.json`. The 0.10.0 assets are on the GitHub
release:

- <https://github.com/axisvela/praxo-core/releases/download/delphi/v0.10.0/PRAXO-CORE.zip>
- <https://github.com/axisvela/praxo-core/releases/download/delphi/v0.10.0/PRAXO-CORE.json>

The 0.10.0 zip is 50,381 bytes with MD5
`fecbe9938c997b44f290c426256cc9fe`. `run-tests.py` and the API snapshot pass
locally with Free Pascal 3.2.2.

The OPM Submit endpoint (`lazarusopm.org`) no longer resolves; OPM now uses the
manual path. The 0.10.0 package was submitted to the OPM maintainer through the OPM forum
thread on 2026-12-01:
<https://forum.lazarus.freepascal.org/index.php/topic,34297.0.html>.
The listing is pending. The OPM wiki is
<https://wiki.lazarus.freepascal.org/Online_Package_Manager>.
Both Lazarus sites are currently behind bot/availability protection; a normal
browser session is required.

Submitted forum message:

```text
Package: PRAXO-CORE 0.10.0.0
Descriptor: praxo_core.lpk
Zip: https://github.com/axisvela/praxo-core/releases/download/delphi/v0.10.0/PRAXO-CORE.zip
JSON: https://github.com/axisvela/praxo-core/releases/download/delphi/v0.10.0/PRAXO-CORE.json
MD5: fecbe9938c997b44f290c426256cc9fe
License: MIT
```

After the maintainer adds the package to `packagelist.json`, verify
installation from OPM in a clean Lazarus/Free Pascal environment. Commercial
Delphi and other targets remain unverified.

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
