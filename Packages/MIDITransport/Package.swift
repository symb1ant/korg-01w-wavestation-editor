// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-3.0-or-later
import PackageDescription

let package = Package(
    name: "MIDITransport",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "MIDITransport", targets: ["MIDITransport"]),
        .executable(name: "midi-inquiry", targets: ["midi-inquiry"]),
        .executable(name: "ws-capture", targets: ["ws-capture"]),
        // Fake CoreMIDI device for tests in this and other packages; not for the app.
        .library(name: "MIDITransportTestSupport", targets: ["MIDITransportTestSupport"]),
    ],
    dependencies: [
        // Only the midi-inquiry tool uses this, to build and decode the Device Inquiry.
        // The MIDITransport library itself stays free of protocol knowledge.
        .package(path: "../Korg01WProtocol"),
    ],
    targets: [
        .target(name: "MIDITransport"),
        .executableTarget(
            name: "midi-inquiry",
            dependencies: [
                "MIDITransport",
                .product(name: "Korg01WProtocol", package: "Korg01WProtocol"),
            ]
        ),
        // Wavestation SR capture tool. Builds its few requests by hand, so it needs no protocol package.
        .executableTarget(name: "ws-capture", dependencies: ["MIDITransport"]),
        .target(name: "MIDITransportTestSupport", dependencies: ["MIDITransport"]),
        .testTarget(
            name: "MIDITransportTests",
            dependencies: [
                "MIDITransport",
                "MIDITransportTestSupport",
                .product(name: "Korg01WProtocol", package: "Korg01WProtocol"),
            ]
        ),
    ]
)
