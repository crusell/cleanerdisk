import DiskCore
import DiskScan
import Foundation
import Testing
@testable import DiskApp

/// Every node below `id`: path, flags, sizes, children sorted by name. Equal dumps mean equal trees.
private func dump(_ store: TreeStore, _ id: NodeID = 0, path: String = "") async -> [String] {
    let info = await store.info(id)
    var lines = ["\(path) \(info.flags.subtracting(.removed).rawValue) \(info.allocated) \(info.logical)"]
    var children: [(String, NodeID)] = []
    for child in info.children { children.append((await store.info(child).name, child)) }
    for (name, child) in children.sorted(by: { $0.0 < $1.0 }) { lines += await dump(store, child, path: path + "/" + name) }
    return lines
}

private func freshScan(_ root: String) async throws -> TreeStore {
    let store = TreeStore(rootName: root)
    _ = try await DiskScanner(root: root, store: store).run()
    return store
}

private func write(_ path: String, _ bytes: Int) throws {
    try Data(repeating: 7, count: bytes).write(to: URL(fileURLWithPath: path))
}

@Suite struct ChangesTests {
    @Test func replaceChildrenMatchesAFreshTree() async {
        // Movies (id 1) read again with one file less and a new folder.
        let store = sampleStore()
        let tree = Tree(rootName: "Movies")
        var top = DirBatch(parent: 0)
        top.append(name: "a.mov", flags: [], allocated: 600, logical: 600)
        top.append(name: "New", flags: .folder)
        tree.append(top)
        var new = DirBatch(parent: 2)
        new.append(name: "e.mov", flags: [], allocated: 70, logical: 70)
        tree.append(new)
        await store.replaceChildren(of: 1, with: tree.batches(), notRead: false)
        #expect(await store.info(0).allocated == 40 + 600 + 70 + 50)
        #expect(await store.info(1).allocated == 670)
        let lines = await dump(store)
        #expect(lines.contains("/Movies/New/e.mov 0 70 70"))
        #expect(!lines.contains { $0.hasPrefix("/Movies/b.mov") || $0.hasPrefix("/Movies/Old") })
        #expect(await store.node(atRelativePath: "Movies/New/e.mov") != nil)
        #expect(await store.node(atRelativePath: "Movies/Old") == nil)
    }

    @Test func changesThenTreeEqualsFreshScan() async throws {
        // realpath keeps "/private", as the scanner and FSEvents do.
        let tmp = realpath(NSTemporaryDirectory(), nil).map { String(cString: $0) }!
        let root = tmp + "/CleanerDiskChanges-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: root) }
        let fm = FileManager.default
        for folder in ["A", "A/Deep", "B", "C"] { try fm.createDirectory(atPath: root + "/" + folder, withIntermediateDirectories: true) }
        try write(root + "/A/one.dat", 40_000)
        try write(root + "/A/Deep/two.dat", 80_000)
        try write(root + "/B/three.dat", 20_000)
        try write(root + "/C/four.dat", 10_000)

        let map = try MapModel(root: root, title: "Changes", isVolume: false)
        map.isActive = { true }
        map.radius = 300
        await map.settled()
        #expect(map.changes != nil)
        try await Task.sleep(for: .milliseconds(500))  // the stream starts "since now"

        try write(root + "/A/Deep/five.dat", 300_000)             // create, two levels down
        try fm.removeItem(atPath: root + "/B/three.dat")          // delete
        try fm.moveItem(atPath: root + "/C", toPath: root + "/D") // rename a folder
        try fm.createDirectory(atPath: root + "/E/F", withIntermediateDirectories: true)
        try write(root + "/E/F/six.dat", 50_000)                  // a new branch

        let expected = await dump(try await freshScan(root))
        var same = false
        for _ in 0..<100 where !same {                             // latency 2 s, then the re-read
            try await Task.sleep(for: .milliseconds(100))
            same = await dump(map.store) == expected
        }
        #expect(same)
        #expect(map.found == (await map.store.info(0).allocated))
        map.close()
        #expect(map.changes == nil)
    }
}
