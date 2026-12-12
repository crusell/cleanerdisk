import DiskCore
import Foundation
import Testing
@testable import DiskApp

let anna = HomeContext(home: "/Users/anna", uid: 501, tmpDir: "/private/var/folders/xy/T")

/// A collector on a map of a tree that is not on disk: the probe says every path is there.
func collector(for map: MapModel) -> Collector {
    let collector = Collector()
    collector.probe = { _ in Collector.Probe(volume: .init(root: "/Volumes/Sample"), device: 1, inode: 1, isRunningApp: false) }
    collector.attach(map)
    collector.context = anna
    return collector
}

/// Waits until the map shows the store's latest tree.
func caughtUp(_ map: MapModel) async {
    while await map.snapshot?.generation != map.store.generation { try? await Task.sleep(for: .milliseconds(10)) }
}

@MainActor @Suite struct CollectorTests {
    @Test func allowedItemIsCollectedAndMarked() async {
        let map = await sampleMap()
        let c = collector(for: map)
        await c.add([3])  // notes.txt
        #expect(c.items.map(\.name) == ["notes.txt"])
        #expect(c.items.first?.notes == [])
        #expect(c.total == 40)
        #expect(map.collector === c)
        await caughtUp(map)
        #expect(map.snapshot?.arcs.first { $0.id == 3 }?.flags.contains(.collected) == true)
    }

    @Test func refusedItemStaysOutWithItsReason() async {
        let map = await sampleMap()
        let c = collector(for: map)
        await c.add([4])  // Locked, not read
        #expect(c.items.isEmpty)
        #expect(c.notice == "Locked: \(Safety.notRead)")
    }

    @Test func unknownIdIsRefused() async {
        let map = await sampleMap()
        let c = collector(for: map)
        await c.add([9])  // in Music, not in the root's snapshot
        #expect(c.items.isEmpty)
        #expect(c.notice == Collector.unknown)
    }

    @Test func goneFromDiskIsRefused() async {
        let map = await sampleMap()
        let c = collector(for: map)
        c.probe = { _ in nil }
        await c.add([3])
        #expect(c.items.isEmpty)
        #expect(c.notice == "notes.txt: \(Collector.gone)")
    }

    @Test func cloudItemCarriesTheSyncCaution() async {
        let map = await sampleMap()
        let c = collector(for: map)
        await map.openChild(named: "Music")
        await c.add(urls: [URL(fileURLWithPath: "/Volumes/Sample/Music/cloud.m4a")])
        #expect(c.items.map(\.name) == ["cloud.m4a"])
        #expect(c.items.first?.notes == [Safety.syncs])
        #expect(c.hasCaution)
    }

    @Test func folderSwallowsWhatIsInsideIt() async {
        let map = await sampleMap()
        let c = collector(for: map)
        await map.openChild(named: "Movies")
        await c.add([5])  // a.mov
        map.up()
        await map.settled()
        await c.add([1])  // Movies
        #expect(c.items.map(\.name) == ["Movies"])
        await map.openChild(named: "Movies")
        await c.add([6])  // b.mov, inside a collected folder
        #expect(c.items.map(\.name) == ["Movies"])
        #expect(c.total == 900)
    }

    @Test func dropFromOutsideTheMapIsRefused() async {
        let map = await sampleMap()
        let c = collector(for: map)
        await c.add(urls: [URL(fileURLWithPath: "/Volumes/Other/x")])
        #expect(c.items.isEmpty)
        #expect(c.notice == "x: \(Collector.notInMap)")
    }

    /// A folder holding Claude's settings collects what may go and leaves the settings (PLAN 4.6, 5-core).
    @Test func folderHoldingNeverOfferItemsCollectsItsAllowedChildren() async {
        let tree = Tree(rootName: "/Users/anna")
        var top = DirBatch(parent: 0)
        top.append(name: ".claude", flags: .folder)
        tree.append(top)
        var claude = DirBatch(parent: 1)
        claude.append(name: "settings.json", flags: [], allocated: 10, logical: 10)
        claude.append(name: "todos", flags: .folder)
        tree.append(claude)  // settings 2, todos 3
        var todos = DirBatch(parent: 3)
        todos.append(name: "a.json", flags: [], allocated: 20, logical: 20)
        tree.append(todos)
        let map = MapModel(store: TreeStore(tree: tree), root: "/Users/anna", title: "anna", isVolume: false, scanner: nil)
        map.radius = 300
        await map.settled()
        let c = collector(for: map)
        await c.add([1])
        #expect(c.items.map(\.displayPath) == ["/Users/anna/.claude/todos"])
    }

    @Test func newMapClearsItemsButNotUndo() async {
        let map = await sampleMap()
        let c = collector(for: map)
        await c.add([3])
        let other = await sampleMap()
        c.attach(other)
        #expect(c.items.isEmpty)
        #expect(other.collector === c)
    }
}
