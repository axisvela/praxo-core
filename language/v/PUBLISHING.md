# Publishing the V Core

## Status

Source tag `v/v0.9.0` maps to package version `0.9.0`. The split VPM mirror
`axisvela/praxo-core-v` publishes package name `axisvela.praxocore` with
`v0.9.0` and plain `0.9.0` tags; imports remain `import praxo`. VPM
authentication uses GitHub; no separate VPM account is required.

## Packaging constraint

VPM expects `v.mod` at the repository root and plain semantic-version tags.
This monorepo keeps the module under `language/v`, so the package is published
from the split mirror `axisvela/praxo-core-v` with:

- `v.mod`
- `praxo/`
- `LICENSE`
- `README.md`

Tag the mirror with plain versions such as `0.9.0`; `v0.9.0` is kept as an
alias.

## Release

1. Update `v.mod`, the API snapshot, and release notes.
2. Run:
   ```bash
   python language/v/api-snapshot.py --check
   v -cc tcc -gc none -o build/praxo-v-conformance language/v/conformance/run.v
   ./build/praxo-v-conformance
   v -cc tcc -gc none -o build/praxo-v-tests language/v/tests/run.v
   ./build/praxo-v-tests
   ```
3. Tag and push the split mirror.
4. Publish/update the package through VPM using GitHub authentication and verify:
   ```bash
   v install axisvela.praxocore
   ```
