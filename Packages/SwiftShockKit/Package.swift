// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SwiftShockKit",
    // macOS 26: the generated FlatBuffers types are only available from macOS 26 / iOS 26.
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "SwiftShockKit", targets: ["SwiftShockKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-async-algorithms", from: "1.1.7"),
        .package(url: "https://github.com/apple/swift-collections", from: "1.7.3"),
        .package(url: "https://github.com/apple/swift-log", from: "1.16.1"),
        .package(url: "https://github.com/dotnet/signalr-client-swift", .upToNextMinor(from: "1.0.0")),
        // Exact: the generated code in SwiftShockLocalG1/G2 only compiles against the flatc version that
        // produced it (scripts/generate-flatbuffers.sh).
        .package(url: "https://github.com/google/flatbuffers", exact: "25.12.19"),
        .package(url: "https://github.com/pointfreeco/swift-concurrency-extras", from: "1.4.1"),
        .package(url: "https://github.com/pointfreeco/swift-clocks", from: "1.1.1"),
        .package(url: "https://github.com/pointfreeco/swift-tagged", from: "0.10.0"),
        // Tests only
        .package(url: "https://github.com/pointfreeco/swift-custom-dump", from: "1.7.3"),
    ],
    targets: [
        .target(
            name: "SwiftShockKit",
            dependencies: [
                .product(name: "AsyncAlgorithms", package: "swift-async-algorithms"),
                .product(name: "DequeModule", package: "swift-collections"),
                .product(name: "OrderedCollections", package: "swift-collections"),
                .product(name: "Logging", package: "swift-log"),
                .product(name: "SignalRClient", package: "signalr-client-swift"),
                .product(name: "FlatBuffers", package: "flatbuffers"),
                .product(name: "ConcurrencyExtras", package: "swift-concurrency-extras"),
                .product(name: "Clocks", package: "swift-clocks"),
                .product(name: "Tagged", package: "swift-tagged"),
                "SwiftShockLocalG1",
                "SwiftShockLocalG2",
            ]
        ),
        // Generated local protocol code (scripts/generate-flatbuffers.sh). Not products: SwiftShockKit
        // imports them with `internal import`, so the generated types stay out of its public API.
        .target(name: "SwiftShockLocalG1", dependencies: [.product(name: "FlatBuffers", package: "flatbuffers")]),
        .target(name: "SwiftShockLocalG2", dependencies: [.product(name: "FlatBuffers", package: "flatbuffers")]),
        .testTarget(
            name: "SwiftShockKitTests",
            dependencies: [
                "SwiftShockKit",
                "SwiftShockLocalG1",
                "SwiftShockLocalG2",
                .product(name: "FlatBuffers", package: "flatbuffers"),
                .product(name: "CustomDump", package: "swift-custom-dump"),
                .product(name: "Clocks", package: "swift-clocks"),
                .product(name: "ConcurrencyExtras", package: "swift-concurrency-extras"),
            ],
            resources: [.copy("Fixtures")]
        ),
    ]
)
