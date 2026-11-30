# Publishing the Objective-C Core

## Status

Source tag `objc/v0.5.0` maps to CocoaPods pod `PraxoCore` version `0.5.0`.
The pod is not yet published. Publication is deferred until a macOS/Xcode
environment and a configured CocoaPods Trunk token are available.

## CocoaPods

Before the next `pod trunk push`, bump `VERSION` and `s.version` to a new patch
(for example `0.5.1`), create the matching `objc/vX.Y.Z` tag, and run
`pod spec lint`. The current `src/` layout must be present in that tag; the
existing `objc/v0.5.0` tag predates the move.

CocoaPods Trunk uses email registration, not a web account:

```bash
pod trunk register releases@axisvela.com 'AxisVela' \
  --description='PRAXO-CORE release maintainer'
pod trunk push language/objc/PraxoCore.podspec
```

The podspec uses the main repository tag and includes `Praxo*.{h,m}` from
`language/objc/src`. Validate it before pushing:

```bash
pod spec lint language/objc/PraxoCore.podspec
```

## Process Host

`PraxoPluginProcess` wraps the C process host
(`px_plugin_process_start_simple`, `px_plugin_process_invoke_simple`,
`px_plugin_process_stop_simple`) which lives in `language/c/src/plugin_process.c`
and is not part of the Objective-C pod. To keep the pod self-consistent, the
podspec excludes `PraxoPluginProcess.{h,m}` from `source_files`. Consumers that
want the process host must supply the PRAXO-CORE C library
(`libpraxo_core`) separately and add `PraxoPluginProcess.m` to their own build;
it is not shipped by the `PraxoCore` pod.

CI publication uses `.github/workflows/release-cocoapods.yml`. Configure the
GitHub environment `cocoapods` and repository secret
`COCOAPODS_TRUNK_TOKEN`. Do not commit the token.

## Swift Package Manager

SPM requires `Package.swift` at the repository root. See
[`language/swift/PUBLISHING.md`](../swift/PUBLISHING.md) for the split-repository
flow.

## Verify

```bash
pod install
```

or inspect the pod page at <https://cocoapods.org/pods/PraxoCore>.
