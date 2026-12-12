import Testing
@testable import DiskCore

/// After a move to the Trash the node leaves its folders' sizes and the map; Undo puts it back (PLAN 2.7).
@Suite struct TreeRemovalTests {
    func tree() -> TreeStore {
        let tree = Tree(rootName: "/r")
        var top = DirBatch(parent: 0)
        top.append(name: "A", flags: .folder)
        top.append(name: "f", flags: [], allocated: 10, logical: 10)
        tree.append(top)  // A 1, f 2
        var a = DirBatch(parent: 1)
        a.append(name: "x", flags: [], allocated: 100, logical: 90)
        a.append(name: "y", flags: [], allocated: 5, logical: 5)
        tree.append(a)  // x 3, y 4
        return TreeStore(tree: tree)
    }

    @Test func removedNodeLeavesSizesAndRowsAndComesBack() async {
        let store = tree()
        await store.setRemoved([3], true)
        #expect(await store.info(0).allocated == 15)
        #expect(await store.info(1).allocated == 5)
        #expect(await store.info(1).logical == 5)
        let geometry = SunburstGeometry(radius: 300)
        #expect(await store.snapshot(focus: 1, geometry: geometry).rows.map(\.name) == ["y"])
        #expect(await !store.snapshot(focus: 0, geometry: geometry).arcs.contains { $0.id == 3 })
        #expect(await store.id(forPath: "/r/A/x") == nil)

        await store.setRemoved([3], false)
        #expect(await store.info(0).allocated == 115)
        #expect(await store.snapshot(focus: 1, geometry: geometry).rows.map(\.name) == ["x", "y"])
        #expect(await store.id(forPath: "/r/A/x") == 3)
    }

    @Test func collectedMarksEverythingInside() async {
        let store = tree()
        await store.setCollected([1], true)
        #expect(await store.info(3).flags.contains(.collected))
        #expect(await !store.info(2).flags.contains(.collected))
        await store.setCollected([1], false)
        #expect(await !store.info(4).flags.contains(.collected))
    }

    @Test func pathLookup() async {
        let store = tree()
        #expect(await store.id(forPath: "/r") == 0)
        #expect(await store.id(forPath: "/r/A/y") == 4)
        #expect(await store.id(forPath: "/rx/A") == nil)
        #expect(await store.id(forPath: "/r/B") == nil)
    }
}
