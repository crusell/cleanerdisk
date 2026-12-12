// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CleanerDisk",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        // The tree, layout, ledger and rules. Foundation only, no I/O.
        .target(name: "DiskCore"),
        // Reading the disk (phase 2).
        .target(name: "DiskScan", dependencies: ["DiskCore"]),
        // Exact copies and similar photos (phases 6 and 7).
        .target(name: "DiskDupes", dependencies: ["DiskCore"]),
        // "What is this?" with the on-device language model (phase 5).
        .target(name: "DiskExplain"),
        // Everything in the app but `main`, so tests and the screenshot tool can run it with a main of their own.
        .target(
            name: "DiskApp",
            dependencies: ["DiskCore", "DiskScan", "DiskDupes", "DiskExplain", .product(name: "Sparkle", package: "Sparkle")],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .executableTarget(name: "CleanerDisk", dependencies: ["DiskApp", "DiskScan"],
                          swiftSettings: [.defaultIsolation(MainActor.self)]),
        // Opens the app's window in set states and saves screenshots (docs/phases/3). Not part of the app bundle.
        .executableTarget(name: "UIShots", dependencies: ["DiskApp", "DiskScan"],
                          swiftSettings: [.defaultIsolation(MainActor.self)]),
        // Builds fixture trees for tests and the perf gate. Not part of the app bundle.
        .executableTarget(name: "DiskFixture"),
        .testTarget(name: "DiskCoreTests", dependencies: ["DiskCore"]),
        .testTarget(name: "DiskScanTests", dependencies: ["DiskScan", "DiskCore"]),
        .testTarget(name: "CleanerDiskTests", dependencies: ["DiskApp", "DiskCore", "DiskExplain", "DiskDupes"],
                    swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "DiskExplainTests", dependencies: ["DiskExplain", "DiskCore"]),
        .testTarget(name: "DiskDupesTests", dependencies: ["DiskDupes", "DiskScan", "DiskCore"]),
    ]
)
