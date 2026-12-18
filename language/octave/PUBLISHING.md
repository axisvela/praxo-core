# Publishing the Octave Core

Source tag `octave/v0.15.0` maps to Octave package `praxo-core` version
`0.15.0`. The package archive is generated from this directory and published on
the `octave/v0.15.0` GitHub release.

## Build

From the repository root:

```bash
python language/octave/build_octave_package.py
```

This writes `language/octave/build/octave/praxo-core-0.15.0.tar.gz` with a root
`DESCRIPTION`, `inst/+praxo`, `LICENSE`, and README. The `+praxo` sources come
from the shared `language/matlab-octave-core` tree. The archive is published at:

<https://github.com/axisvela/praxo-core/releases/download/octave/v0.15.0/praxo-core-0.15.0.tar.gz>

SHA256: `ae00309c5c28fb9f6e8f69e33b36be19f1bec58e396d7e43d988088b2b4446aa`.

## Octave Packages

The package entry is indexed in Octave Packages. Open PR #907 adds versions
`0.14.0` and `0.15.0` with their archive SHA256 values:
<https://github.com/gnu-octave/packages/pull/907>. The page currently indexes
`0.12.0` until the upstream PR is merged. The package uses name and permalink
`praxo-core` and dependencies `octave (>= 7.0.0)` and `pkg`.

After merge, verify in a clean Octave environment:

```octave
pkg install -forge praxo-core
pkg load praxo-core
assert(strcmp(praxo.sdk_version(), '0.15.0'))
```

Run `python language/octave/run-tests.py --octave octave-cli` and the API
snapshot before publishing. The archive must contain `inst/+praxo`; do not
publish the monorepo root as an Octave package.
