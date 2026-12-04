// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PraxoCore",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "PraxoCore", targets: ["PraxoCore"]),
        .executable(name: "praxo-conformance", targets: ["PraxoConformance"]),
    ],
    targets: [
        .target(name: "PraxoCore"),
        .executableTarget(name: "PraxoConformance", dependencies: ["PraxoCore"]),
        .executableTarget(name: "praxo-retry-example", dependencies: ["PraxoCore"], path: "examples/retry"),
        .executableTarget(name: "praxo-checkpoint-example", dependencies: ["PraxoCore"], path: "examples/checkpoint"),
        .executableTarget(name: "praxo-session-checkpoint-example", dependencies: ["PraxoCore"], path: "examples/session-checkpoint"),
        .executableTarget(name: "praxo-event-sink-example", dependencies: ["PraxoCore"], path: "examples/event-sink"),
        .executableTarget(name: "praxo-kelivela-example", dependencies: ["PraxoCore"], path: "examples/kelivela"),
        .executableTarget(name: "praxo-provider-fallback-example", dependencies: ["PraxoCore"], path: "examples/provider-fallback"),
        .executableTarget(name: "praxo-structured-output-example", dependencies: ["PraxoCore"], path: "examples/structured-output"),
        .executableTarget(name: "praxo-streaming-example", dependencies: ["PraxoCore"], path: "examples/streaming"),
        .executableTarget(name: "praxo-identity-policy-example", dependencies: ["PraxoCore"], path: "examples/identity-policy"),
        .executableTarget(name: "praxo-service-example", dependencies: ["PraxoCore"], path: "examples/service"),
        .executableTarget(name: "praxo-mcp-example", dependencies: ["PraxoCore"], path: "examples/mcp"),
        .executableTarget(name: "praxo-consumer-example", dependencies: ["PraxoCore"], path: "examples/consumer"),
        .executableTarget(name: "praxo-hitl-example", dependencies: ["PraxoCore"], path: "examples/hitl"),
        .executableTarget(name: "praxo-live-model-example", dependencies: ["PraxoCore"], path: "examples/live-model"),
        .executableTarget(name: "praxo-representative-chain-example", dependencies: ["PraxoCore"], path: "examples/representative-chain"),
        .executableTarget(name: "praxo-governance-example", dependencies: ["PraxoCore"], path: "examples/advanced-delegation"),
        .executableTarget(name: "praxo-chronic-care-tutorial", dependencies: ["PraxoCore"], path: "Tutorial/chronic-care"),
        .executableTarget(name: "praxo-meeting-coordination-tutorial", dependencies: ["PraxoCore"], path: "Tutorial/meeting-coordination"),
        .executableTarget(name: "praxo-onboarding-plan-tutorial", dependencies: ["PraxoCore"], path: "Tutorial/onboarding-plan"),
        .executableTarget(name: "praxo-sales-crm-tutorial", dependencies: ["PraxoCore"], path: "Tutorial/sales-crm"),
        .executableTarget(name: "praxo-cbt-exercise-tutorial", dependencies: ["PraxoCore"], path: "Tutorial/cbt-exercise"),
        .executableTarget(name: "praxo-travel-booking-tutorial", dependencies: ["PraxoCore"], path: "Tutorial/travel-booking"),
        .executableTarget(name: "praxo-dubbing-plan-tutorial", dependencies: ["PraxoCore"], path: "Tutorial/dubbing-plan"),
        .executableTarget(name: "praxo-audiobook-production-tutorial", dependencies: ["PraxoCore"], path: "Tutorial/audiobook-production"),
        .executableTarget(name: "praxo-digital-twin-memory-tutorial", dependencies: ["PraxoCore"], path: "Tutorial/digital-twin-memory"),
        .testTarget(name: "PraxoCoreTests", dependencies: ["PraxoCore"]),
    ]
)
