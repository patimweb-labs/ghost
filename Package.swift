// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Ghost",
    defaultLocalization: "de",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "Ghost", targets: ["Ghost"])],
    targets: [
        // Reine Logik: kein AppKit, kein Mikrofon, kein Bildschirm. Alles testbar.
        .target(name: "GhostKern"),
        // Alles, was den Mac anfasst.
        .target(
            name: "GhostSystem",
            dependencies: ["GhostKern"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "Ghost",
            dependencies: ["GhostKern", "GhostSystem"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "GhostKernTests", dependencies: ["GhostKern"]),
        .testTarget(name: "GhostSystemTests", dependencies: ["GhostSystem", "GhostKern"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
