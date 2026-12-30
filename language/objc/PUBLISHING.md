# Publishing the Objective-C Core

## Status

Objective-C releases are distributed as source tags and GitHub Releases in
`axisvela/praxo-core`. The current source release is `objc/v0.22.1`; its immutable
tag passed CocoaPods lint on macOS CI.

CocoaPods Trunk (`PraxoCore` on cocoapods.org) is **not** an active release target.
The project maintainer does not maintain a local macOS/iOS release environment,
so Trunk upload is retired from the normal release plan. Trunk version numbers
must not be inferred from Objective-C source tags.

## CocoaPods

`PraxoCore.podspec` remains in canonical source for reference and CI podspec
linting. It includes the Objective-C sources and the C Core bridge sources,
headers and `.inc` fragments needed by Contract 0.4.0, and excludes
`PraxoPluginProcess.{h,m}`. Version and tag verification is checked by:

```bash
python3 language/objc/tests/test_cocoapods_podspec.py
```

`.github/workflows/release-cocoapods.yml` runs macOS `pod spec lint` on `objc/v*`
tag pushes and never starts Trunk publication from a tag push. Its `publish` job
is retained only for an explicit manual `workflow_dispatch` with
`target=publish`; it is outside normal releases and would separately require a
configured environment token and approval.

## Process Host

`PraxoPluginProcess` wraps the C process host
(`px_plugin_process_start_simple`, `px_plugin_process_invoke_simple`,
`px_plugin_process_stop_simple`). The pod excludes the Objective-C wrapper
`PraxoPluginProcess.{h,m}` from its source set. Consumers building process-host
integrations from source must add that wrapper explicitly and follow the
canonical Objective-C and C build instructions.

## Swift Package Manager

SPM requires `Package.swift` at the repository root. See
[`language/swift/PUBLISHING.md`](../swift/PUBLISHING.md) for the split-repository
flow.

## Verify

Objective-C source verification commands are listed in
[README](README.md) and [SETUP](SETUP.md). Historical CocoaPods pages, if any, are
not evidence of current Trunk distribution.
