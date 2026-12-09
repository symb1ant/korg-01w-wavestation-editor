// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-3.0-or-later
import PackageDescription

let package = Package(
    name: "Korg01WProtocol",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "Korg01WProtocol", targets: ["Korg01WProtocol"]),
    ],
    targets: [
        .target(name: "Korg01WProtocol"),
        .testTarget(name: "Korg01WProtocolTests", dependencies: ["Korg01WProtocol"]),
    ]
)
