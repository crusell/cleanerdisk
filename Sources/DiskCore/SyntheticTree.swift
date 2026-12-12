/// A deterministic made-up tree held only in memory, for benchmarks and tests: folders of up to 24 entries, about
/// one in six a folder, names from a fixed pool, sizes skewed towards small with a few large files.
public enum SyntheticTree {
    public static func make(nodes: Int, seed: UInt64 = 1) -> Tree {
        var random = SplitMix(seed: seed)
        let tree = Tree(rootName: "Synthetic")
        let pool = (0..<50_000).map { Array("item \($0).dat".utf8) }
        var folders: [NodeID] = [0]
        var next = 0
        while next < folders.count {
            var batch = DirBatch(parent: folders[next])
            next += 1
            let room = max(nodes - tree.count, 0)
            for _ in 0..<min(Int(random.next() % 24) + 1, room) {
                let name = pool[Int(random.next() % UInt64(pool.count))]
                if random.next() % 6 == 0 {
                    batch.append(name: name, flags: .folder)
                } else {
                    // 2^9 to 2^24 bytes, the low end most likely, rounded up to 4 KB blocks.
                    let bits = 9 + min(random.next() % 16, random.next() % 16)
                    let logical = (UInt64(1) << bits) + random.next() % (UInt64(1) << bits)
                    batch.append(name: name, flags: [], allocated: (logical + 4095) / 4096 * 4096, logical: logical)
                }
            }
            for id in tree.append(batch) where tree.flags(id).isFolder { folders.append(id) }
        }
        return tree
    }
}

/// A small, fast, seedable generator.
struct SplitMix {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return z ^ (z >> 31)
    }
}
