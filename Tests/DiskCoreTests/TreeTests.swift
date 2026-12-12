import Testing
@testable import DiskCore

/// root/
///   a/ (x 100, y 50)
///     b/ (z 30)
///   c 20
///   d/ (empty)
func smallTree() -> Tree {
    let tree = Tree(rootName: "/Volumes/Test")
    var top = DirBatch(parent: 0)
    top.append(name: "a", flags: .folder)
    top.append(name: "c", flags: [], allocated: 20, logical: 15, modified: 7)
    top.append(name: "d", flags: .folder)
    tree.append(top)  // a 1, c 2, d 3
    var a = DirBatch(parent: 1)
    a.append(name: "x", flags: [], allocated: 100, logical: 90)
    a.append(name: "y", flags: [], allocated: 50, logical: 40)
    a.append(name: "b", flags: .folder)
    tree.append(a)  // x 4, y 5, b 6
    var b = DirBatch(parent: 6)
    b.append(name: "z", flags: .hidden, allocated: 30, logical: 25)
    tree.append(b)  // z 7
    return tree
}

@Suite struct TreeTests {
    @Test func appendGivesContiguousChildren() {
        let tree = smallTree()
        #expect(tree.count == 8)
        #expect(tree.children(0) == 1..<4)
        #expect(tree.children(1) == 4..<7)
        #expect(tree.children(6) == 7..<8)
        #expect(tree.children(3).isEmpty)
        #expect(tree.children(2).isEmpty)  // a file
        #expect(tree.parent(7) == 6)
        #expect(tree.parent(0) == Tree.none)
    }

    @Test func sizesAddUpTheChain() {
        let tree = smallTree()
        #expect(tree.allocated(6) == 30)
        #expect(tree.allocated(1) == 180)
        #expect(tree.allocated(0) == 200)
        #expect(tree.logical(0) == 170)
        #expect(tree.allocated(3) == 0)
        #expect(tree.descendants(0) == 7)
        #expect(tree.descendants(1) == 4)
        #expect(tree.descendants(6) == 1)
        #expect(tree.descendants(2) == 0)
    }

    @Test func namesFlagsAndPaths() {
        let tree = smallTree()
        #expect(tree.name(0) == "/Volumes/Test")
        #expect(tree.name(5) == "y")
        #expect(tree.flags(7).contains(.hidden))
        #expect(tree.flags(7).kind == .file)
        #expect(tree.flags(6).kind == .folder)
        #expect(tree.path(7) == "/Volumes/Test/a/b/z")
        #expect(tree.path(0) == "/Volumes/Test")
        #expect(Tree(rootName: "/").path(0) == "/")
    }

    @Test func longRootPath() {
        let root = "/" + Array(repeating: "folder", count: 60).joined(separator: "/")  // over 255 bytes
        #expect(Tree(rootName: root).path(0) == root)
    }

    @Test func rootSlashIsNotDoubled() {
        let tree = Tree(rootName: "/")
        var batch = DirBatch(parent: 0)
        batch.append(name: "Users", flags: .folder)
        tree.append(batch)
        #expect(tree.path(1) == "/Users")
    }

    @Test func namesAreInterned() {
        let tree = Tree(rootName: "r")
        var top = DirBatch(parent: 0)
        top.append(name: "Contents", flags: .folder)
        top.append(name: "Info.plist", flags: [])
        tree.append(top)
        var inner = DirBatch(parent: 1)
        inner.append(name: "Info.plist", flags: [])
        inner.append(name: "Info.plisT", flags: [])
        tree.append(inner)
        #expect(tree.nameOffset(2) == tree.nameOffset(3))
        #expect(tree.nameOffset(3) != tree.nameOffset(4))
        #expect(tree.name(4) == "Info.plisT")
    }

    @Test func nonASCIIAndLongNamesRoundTrip() {
        let tree = Tree(rootName: "r")
        let long = String(repeating: "é", count: 127)  // 254 bytes
        let decomposed = "Cafe\u{301}"
        var batch = DirBatch(parent: 0)
        batch.append(name: long, flags: [])
        batch.append(name: decomposed, flags: [])
        tree.append(batch)
        #expect(tree.name(1) == long)
        // Bytes are kept as the file system gave them: the decomposed form stays decomposed.
        #expect(Array(tree.name(2).utf8) == Array(decomposed.utf8))
    }

    @Test func manyNamesSurviveTableGrowthAndChunks() {
        let tree = Tree(rootName: "r")
        var batch = DirBatch(parent: 0)
        // Enough distinct names to grow the table several times and fill more than one 4 MB chunk.
        for i in 0..<40_000 { batch.append(name: String(repeating: "n", count: 100) + "\(i)", flags: []) }
        tree.append(batch)
        #expect(tree.name(1) == String(repeating: "n", count: 100) + "0")
        #expect(tree.name(40_000) == String(repeating: "n", count: 100) + "39999")
    }

    @Test func nameEndingExactlyAtAChunkEnd() {
        let names = Names()
        func add(_ text: String) -> UInt32 { Array(text.utf8).withUnsafeBufferPointer { names.intern($0) } }
        func padded(_ i: Int, _ length: Int) -> String {
            let suffix = "\(i)"
            return String(repeating: "x", count: length - suffix.count) + suffix
        }
        // The arena starts at offset 1: 255 + 16,383 * 256 bytes fill the first 4 MB chunk exactly.
        _ = add(padded(0, 254))
        for i in 1...16_383 { _ = add(padded(i, 255)) }
        let next = add("after")
        #expect(next == 1 << 22)
        #expect(names.string(at: next) == "after")
    }

    @Test func columnsGrowAcrossChunks() {
        let column = Column<UInt32>()
        let n = Column<UInt32>.chunkSize * 2 + 5
        for i in 0..<n { column.append(UInt32(i)) }
        #expect(column.count == n)
        #expect(column[Column<UInt32>.chunkSize - 1] == UInt32(Column<UInt32>.chunkSize - 1))
        #expect(column[Column<UInt32>.chunkSize] == UInt32(Column<UInt32>.chunkSize))
        #expect(column[n - 1] == UInt32(n - 1))
    }

    @Test func syntheticTreeIsDeterministicAndConsistent() {
        let tree = SyntheticTree.make(nodes: 20_000)
        #expect(tree.count == 20_000)
        #expect(SyntheticTree.make(nodes: 20_000).allocated(0) == tree.allocated(0))
        // Every folder's size is the sum of its children's.
        for id in 0..<NodeID(tree.count) where tree.flags(id).isFolder {
            #expect(tree.children(id).reduce(0) { $0 + tree.allocated($1) } == tree.allocated(id))
        }
        #expect(tree.descendants(0) == UInt32(tree.count - 1))
    }

    @Test func storeBumpsGeneration() async {
        let store = TreeStore(rootName: "r")
        var batch = DirBatch(parent: 0)
        batch.append(name: "f", flags: [], allocated: 4096)
        await store.append(batch)
        #expect(await store.generation == 1)
        let snapshot = await store.snapshot(focus: 0, geometry: SunburstGeometry(radius: 300))
        #expect(snapshot.generation == 1)
        #expect(snapshot.focusSize == 4096)
        #expect(await store.path(1) == "r/f")
    }

    @Test func filesListsWhatTheFindersMayRead() {
        let tree = smallTree()
        let all = tree.files(minSize: 0, excluding: [], enter: { _ in true })
        #expect(Set(all.map(\.path)) == ["/Volumes/Test/c", "/Volumes/Test/a/x", "/Volumes/Test/a/y", "/Volumes/Test/a/b/z"])
        #expect(all.first { $0.path.hasSuffix("/x") } == FileRecord(id: 4, path: "/Volumes/Test/a/x", flags: [],
                                                                     allocated: 100, logical: 90))
        let some = tree.files(minSize: 20, excluding: .hidden, enter: { $0 != "/Volumes/Test/a/b" })
        #expect(Set(some.map(\.path)) == ["/Volumes/Test/a/x", "/Volumes/Test/a/y"])
        #expect(tree.files(under: 6, minSize: 0, excluding: [], enter: { _ in true }).map(\.id) == [7])
    }
}
