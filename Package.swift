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
        .executableTarget(
            name: "CleanerDisk",
            dependencies: ["DiskCore", "DiskScan", "DiskDupes", .product(name: "Sparkle", package: "Sparkle")],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        // Builds fixture trees for tests and the perf gate. Not part of the app bundle.
        .executableTarget(name: "DiskFixture"),
        .testTarget(name: "DiskCoreTests", dependencies: ["DiskCore"]),
        .testTarget(name: "DiskScanTests", dependencies: ["DiskScan", "DiskCore"]),
        .testTarget(name: "DiskExplainTests", dependencies: ["DiskExplain", "DiskCore"]),
    ]
)
