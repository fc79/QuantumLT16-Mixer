// swift-tools-version: 6.0
//
// Quantum: macOS menu-bar app for the main output of a Quantum LT 16.
// It talks to PreSonus' ucdaemon on this Mac, never to the USB device.
//
// Build the app with ./build.sh, run the tests with `swift test`.

import PackageDescription

let package = Package(
    name: "Quantum",
    platforms: [.macOS(.v15)],
    targets: [
        // The protocol: bytes in, values out. No I/O.
        .target(name: "UCNetCore"),
        .testTarget(name: "UCNetCoreTests", dependencies: ["UCNetCore"]),
    ]
)
