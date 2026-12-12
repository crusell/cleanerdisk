import DiskCore

/// `--bench-dupes` (PLAN 7): times the exact pipeline on a scanned tree with a fresh session cache and returns one
/// JSON line. `partialOnly` stops after sizes and partial hashes.
public enum DupesBench {
    public static func run(store: TreeStore, minSize: UInt64, partialOnly: Bool) async -> String {
        let scope = ExactScope(minSize: minSize)
        let clock = ContinuousClock()
        let start = clock.now
        let candidates = await store.files(under: scope.root, minSize: scope.minSize, excluding: ExactScope.excluded,
                                           enter: scope.enters).count
        let listed = clock.now - start
        var groups = 0, copies = 0, bytes: UInt64 = 0
        for await group in ExactDupes().find(in: store, scope: scope, stopAfterPartial: partialOnly) {
            groups += 1
            copies += group.copies.count
            bytes += group.size * UInt64(group.copies.count)
        }
        let seconds = max(Self.seconds(clock.now - start - listed), 1e-9)
        return """
            {"bench":"dupes","stage":"\(partialOnly ? "partial" : "full")","candidates":\(candidates),\
            "list_seconds":\(Self.seconds(listed)),"seconds":\(seconds),"groups":\(groups),"copies":\(copies),\
            "bytes_in_groups":\(bytes),"gb_per_second":\(Double(bytes) / seconds / 1e9)}
            """
    }

    private static func seconds(_ d: Duration) -> Double {
        Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
    }
}
