import DiskCore
import DiskScan
import Foundation
import Testing
import DiskDupes

/// `--bench-dupes` until the app's Bench.swift calls `DupesBench.run`. Runs only with CLEANERDISK_BENCH_DUPES set:
///   CLEANERDISK_BENCH_DUPES=<folder> [CLEANERDISK_BENCH_STAGE=partial] [CLEANERDISK_BENCH_MIN=1] \
///   swift test -c release -Xswiftc -enable-testing --filter benchDupes
@Test(.enabled(if: ProcessInfo.processInfo.environment["CLEANERDISK_BENCH_DUPES"] != nil))
func benchDupes() async throws {
    let env = ProcessInfo.processInfo.environment
    let root = env["CLEANERDISK_BENCH_DUPES"]!
    let store = TreeStore(rootName: root)
    let scan = try await DiskScanner(root: root, store: store).run()
    print("{\"bench\":\"scan\",\"entries\":\(scan.entries)}")
    print(await DupesBench.run(store: store, minSize: env["CLEANERDISK_BENCH_MIN"].flatMap(UInt64.init) ?? 1_000_000,
                               partialOnly: env["CLEANERDISK_BENCH_STAGE"] == "partial"))
}
