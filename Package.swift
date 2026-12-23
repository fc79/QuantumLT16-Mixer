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
        // Finds the daemon, stays connected, writes the four controls.
        .target(name: "DaemonLink", dependencies: ["UCNetCore"]),
        // A stand-in for ucdaemon, to test without the card.
        .target(name: "FakeDaemon", dependencies: ["UCNetCore", "DaemonLink"]),
        // The confirmed state of the output and the four commands.
        .target(name: "OutputModel", dependencies: ["UCNetCore", "DaemonLink"]),
        // The app: menu bar icon and panel.
        .executableTarget(name: "Quantum", dependencies: ["OutputModel", "FakeDaemon"]),
        .testTarget(name: "UCNetCoreTests", dependencies: ["UCNetCore"]),
        .testTarget(name: "DaemonLinkTests", dependencies: ["DaemonLink", "FakeDaemon"]),
        .testTarget(name: "OutputModelTests", dependencies: ["OutputModel", "FakeDaemon"]),
    ]
)
