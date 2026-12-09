// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-3.0-or-later
import PackageDescription

let package = Package(
    name: "SynthEngine",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SynthEngine", targets: ["SynthEngine"]),
    ],
    dependencies: [
        .package(path: "../Korg01WProtocol"),
        .package(path: "../WavestationProtocol"),
        .package(path: "../MIDITransport"),
    ],
    targets: [
        .target(
            name: "SynthEngine",
            dependencies: [
                .product(name: "Korg01WProtocol", package: "Korg01WProtocol"),
                .product(name: "WavestationProtocol", package: "WavestationProtocol"),
                .product(name: "MIDITransport", package: "MIDITransport"),
            ]
        ),
        .testTarget(
            name: "SynthEngineTests",
            dependencies: [
                "SynthEngine",
                .product(name: "Korg01WProtocol", package: "Korg01WProtocol"),
                .product(name: "WavestationProtocol", package: "WavestationProtocol"),
                .product(name: "MIDITransport", package: "MIDITransport"),
                .product(name: "MIDITransportTestSupport", package: "MIDITransport"),
            ]
        ),
    ]
)
