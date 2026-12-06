# Packaged Consumer

An isolated Swift Package Manager consumer for the released `PraxoCore`
`0.13.0` execution contract. It runs the governed `CandidateRunner` path twice:
an allowed `public` target that records one effect, and a `private` target that
the Policy denies with `AGENT_POLICY_DENIED` and zero effects.

## Run

```text
cd language/swift/examples/packaged-consumer
swift run PraxoPackagedConsumer
```

Expected output:

```text
allow: recorded; effects=1
deny: policy rejected; effects=0
```

## Local Windows Status

The local Windows Swift 6.4.2 toolchain cannot build SwiftPM package or test
targets: the generated frontend cannot assemble the Windows SDK C module
(`stdlib.h` / `SwiftShims`) even with MSVC and UCRT include paths. The package is
kept for hosts with a working SwiftPM Windows or macOS toolchain.

As local evidence, the same `Sources/PraxoPackagedConsumer/main.swift` compiled
with direct `swiftc` against the built `PraxoCore` module (no checkout include
path) prints both allow and deny results.
