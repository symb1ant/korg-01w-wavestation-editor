// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-3.0-or-later
import PackageDescription

let package = Package(
    name: "WavestationProtocol",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "WavestationProtocol", targets: ["WavestationProtocol"]),
    ],
    targets: [
        .target(name: "WavestationProtocol"),
        .testTarget(name: "WavestationProtocolTests", dependencies: ["WavestationProtocol"]),
    ]
)
