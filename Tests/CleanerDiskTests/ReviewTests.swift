import DiskCore
import Foundation
import Testing
@testable import DiskApp

/// Seams found in the v0.1 review (docs/review-v0.1.md).
@MainActor @Suite struct ReviewTests {
    @Test func knownSpaceAddsIdsThatTheMapDoesNotShow() async {
        let map = await sampleMap()
        let c = collector(for: map)
        await c.add([10], fromKnownSpace: true)  // Movies/Old/c.mov, not in the root's snapshot
        #expect(c.items.map(\.name) == ["c.mov"])
    }

    @Test func focusFollowsItsFolderAfterAReread() async {
        let map = await sampleMap()
        map.open(1)  // Movies
        await map.settled()
        // Root read again: Movies gets a new node.
        let tree = Tree(rootName: "/Volumes/Sample")
        var top = DirBatch(parent: 0)
        top.append(name: "Movies", flags: .folder)
        tree.append(top)
        var movies = DirBatch(parent: 1)
        movies.append(name: "a.mov", flags: [], allocated: 600, logical: 600)
        tree.append(movies)
        await map.store.replaceChildren(of: 0, with: tree.batches(), notRead: false)
        await map.treeChanged()
        await map.settled()
        #expect(map.snapshot?.rows.map(\.name) == ["a.mov"])
    }

    @Test func undoAfterTheParentWasReadAgainCountsNothingTwice() async {
        let store = sampleStore()
        await store.setRemoved([5], true)  // a.mov to the Trash
        // Movies read again without a.mov.
        let tree = Tree(rootName: "Movies")
        var top = DirBatch(parent: 0)
        top.append(name: "b.mov", flags: [], allocated: 200, logical: 200)
        tree.append(top)
        await store.replaceChildren(of: 1, with: tree.batches(), notRead: false)
        #expect(await store.info(1).allocated == 200)
        await store.setRemoved([5], false)  // Undo: the re-read after the put back brings it in
        #expect(await store.info(1).allocated == 200)
        #expect(await store.info(0).allocated == 200 + 40 + 50)
    }

    @Test func trashedNodesAreNotFoundByPath() async {
        let store = sampleStore()
        await store.setRemoved([7], true)  // Movies/Old
        #expect(await store.node(atRelativePath: "Movies/Old") == nil)
    }
}
