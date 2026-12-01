// swift-tools-version:6.0
// Copyright 2026 Nicole Roy
// SPDX-License-Identifier: Apache-2.0
import PackageDescription

let package = Package(
    name: "SatmuxBar",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "SatmuxBar",
            path: "Sources/SatmuxBar",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
