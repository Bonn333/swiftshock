// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "SwiftShockApp",
    platforms: [
        .iOS(.v26),
    ],
    products: [
        .library(
            name: "SwiftShockApp",
            targets: ["SwiftShockApp"]
        ),
    ],
    dependencies: [
        // Non-UI core (networking, models, SignalR). Pure Foundation, tested on Linux.
        .package(path: "Packages/SwiftShockKit"),
        // App target only.
        .package(url: "https://github.com/square/Valet", from: "5.1.1"),               // Keychain
        .package(url: "https://github.com/kean/Pulse", from: "5.2.3"),                 // logging + Diagnostics UI
        .package(url: "https://github.com/kean/Nuke", from: "13.2.0"),                 // NukeUI avatars
        .package(url: "https://github.com/SFSafeSymbols/SFSafeSymbols", from: "7.0.0"),
        .package(url: "https://github.com/vtourraine/AcknowList", from: "3.4.3"),     // license UI
        .package(url: "https://github.com/hmlongco/Factory", from: "3.4.1"),           // DI
        .package(url: "https://github.com/nicklockwood/SVGPath", from: "1.3.1"),       // brand logos from SVG path data
    ],
    targets: [
        .target(
            name: "SwiftShockApp",
            dependencies: [
                .product(name: "SwiftShockKit", package: "SwiftShockKit"),
                .product(name: "Valet", package: "Valet"),
                .product(name: "Pulse", package: "Pulse"),
                .product(name: "PulseUI", package: "Pulse"),
                .product(name: "NukeUI", package: "Nuke"),
                .product(name: "SFSafeSymbols", package: "SFSafeSymbols"),
                .product(name: "AcknowList", package: "AcknowList"),
                .product(name: "FactoryKit", package: "Factory"),
                .product(name: "SVGPath", package: "SVGPath"),
            ],
            resources: [
                // Written by scripts/generate.sh (git-ignored).
                .copy("Generated/Licenses.json"),
            ]
        ),
    ]
)
