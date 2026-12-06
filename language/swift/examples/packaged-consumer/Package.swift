// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PraxoPackagedConsumer",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(path: "../.."),
    ],
    targets: [
        .executableTarget(
            name: "PraxoPackagedConsumer",
            dependencies: [.product(name: "PraxoCore", package: "swift")]
        ),
    ]
)
