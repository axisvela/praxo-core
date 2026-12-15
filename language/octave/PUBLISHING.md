# Publishing the Octave Core

Source tag `octave/v0.14.0` maps to Octave package `praxo-core` version
`0.14.0`. The package archive is generated from this directory and published on
the `octave/v0.14.0` GitHub release.

## Build

From the repository root:

```bash
python language/octave/build_octave_package.py
```

This writes `language/octave/build/octave/praxo-core-0.14.0.tar.gz` with a root
`DESCRIPTION`, `inst/+praxo`, `LICENSE`, and README. The `+praxo` sources come
from the shared `language/matlab-octave-core` tree. The archive is published at:

<https://github.com/axisvela/praxo-core/releases/download/octave/v0.14.0/praxo-core-0.14.0.tar.gz>

SHA256: `a21c744e59774bc8bdfc63320a88ed62bd311555dbb42775855e9696c49a8c95`.

## Octave Packages

The package entry is indexed in Octave Packages. Open PR #907 adds version
`0.14.0` with the archive SHA256 above:
<https://github.com/gnu-octave/packages/pull/907>. The page currently indexes
`0.12.0`. The package uses name and permalink `praxo-core` and dependencies
`octave (>= 7.0.0)` and `pkg`.

After merge, verify in a clean Octave environment:

```octave
pkg install -forge praxo-core
pkg load praxo-core
assert(strcmp(praxo.sdk_version(), '0.14.0'))
```

Run `python language/octave/run-tests.py --octave octave-cli` and the API
snapshot before publishing. The archive must contain `inst/+praxo`; do not
publish the monorepo root as an Octave package.
