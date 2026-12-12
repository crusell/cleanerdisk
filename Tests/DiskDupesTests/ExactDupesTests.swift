import Darwin
import DiskCore
import DiskScan
import Foundation
import Synchronization
import Testing
@testable import DiskDupes

/// A temporary folder of generated files, removed at the end.
final class Folder {
    let root: String

    init() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("DiskDupesTests-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
        root = String(cString: realpath(path, nil))
    }

    deinit { try? FileManager.default.removeItem(atPath: root) }

    /// Deterministic bytes from a seed; `change` flips the byte at that offset.
    func file(_ path: String, bytes: Int, seed: UInt8, change: Int? = nil) {
        var data = Data((0..<bytes).map { UInt8(truncatingIfNeeded: $0 &* 131 &+ ($0 >> 9)) &+ seed })
        if let change { data[change] ^= 0xff }
        let full = root + "/" + path
        try! FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent,
                                                 withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: full, contents: data)
    }

    func scan() async throws -> TreeStore {
        let store = TreeStore(rootName: root)
        _ = try await DiskScanner(root: root, store: store).run()
        return store
    }
}

/// Paths opened by a finder, as given to its hook.
final class Opened: Sendable {
    let paths = Mutex<[String]>([])
    func record(_ path: String) { paths.withLock { $0.append(path) } }
    var all: [String] { paths.withLock { $0 } }
}

func groups(_ finder: ExactDupes, _ store: TreeStore, minSize: UInt64 = 1, root: String) async -> Set<Set<String>> {
    var result = Set<Set<String>>()
    for await group in finder.find(in: store, scope: ExactScope(minSize: minSize, home: "/no home")) {
        result.insert(Set(group.copies.map { String($0.path.dropFirst(root.count + 1)) }))
    }
    return result
}

@Suite struct ExactDupesTests {
    @Test func generatedSetsGroupCorrectly() async throws {
        let f = try Folder()
        let big = 200_000
        f.file("a/pair", bytes: big, seed: 1)
        f.file("b/pair copy", bytes: big, seed: 1)
        f.file("t/one", bytes: 100_000, seed: 2)
        f.file("t/x/two", bytes: 100_000, seed: 2)
        f.file("t/y/three", bytes: 100_000, seed: 2)
        // Same size, same head, different tail; same head and tail, different middle.
        f.file("tail/1", bytes: 120_000, seed: 3)
        f.file("tail/2", bytes: 120_000, seed: 3, change: 119_999)
        f.file("middle/1", bytes: 130_000, seed: 4)
        f.file("middle/2", bytes: 130_000, seed: 4, change: 65_000)
        // Differences outside the partial samples: caught by the byte comparison (pair) and the full hash (three).
        f.file("hidden diff/1", bytes: 140_000, seed: 5)
        f.file("hidden diff/2", bytes: 140_000, seed: 5, change: 30_000)
        f.file("full/1", bytes: 150_000, seed: 6)
        f.file("full/2", bytes: 150_000, seed: 6)
        f.file("full/3", bytes: 150_000, seed: 6, change: 30_000)
        // Small files are hashed whole.
        f.file("small/1", bytes: 10_000, seed: 7)
        f.file("small/2", bytes: 10_000, seed: 7)
        f.file("small/3", bytes: 10_000, seed: 8)
        // Empty files are ignored.
        f.file("zero/1", bytes: 0, seed: 0)
        f.file("zero/2", bytes: 0, seed: 0)
        // Hard links are one file: a linked pair is no group.
        f.file("links/only", bytes: 60_000, seed: 9)
        link(f.root + "/links/only", f.root + "/links/only link")
        // Clones are copies that free little.
        f.file("clones/original", bytes: 409_600, seed: 11)
        #expect(clonefile(f.root + "/clones/original", f.root + "/clones/clone", 0) == 0)
        // Cloud roots and hidden folders are skipped, even with copies of files found elsewhere.
        f.file("Library/CloudStorage/Dropbox/1", bytes: 80_000, seed: 12)
        f.file("Library/CloudStorage/Dropbox/2", bytes: 80_000, seed: 12)
        f.file("Library/CloudStorage/Dropbox/pair", bytes: big, seed: 1)
        f.file("Library/Mobile Documents/com~apple~CloudDocs/pair", bytes: big, seed: 1)
        f.file(".hidden/pair", bytes: big, seed: 1)

        let store = try await f.scan()
        let opened = Opened()
        let finder = ExactDupes(width: 4, onOpen: opened.record)
        let found = await groups(finder, store, root: f.root)
        #expect(found == [
            ["a/pair", "b/pair copy"],
            ["t/one", "t/x/two", "t/y/three"],
            ["full/1", "full/2"],
            ["small/1", "small/2"],
            ["clones/original", "clones/clone"],
        ] as Set)
        #expect(!opened.all.contains { $0.contains("CloudStorage") || $0.contains("Mobile Documents") || $0.contains("/.") })
        #expect(!opened.all.contains { $0.contains("/zero/") })
    }

    @Test func linkedPairPlusCopyIsTwo() async throws {
        let f = try Folder()
        f.file("a", bytes: 70_000, seed: 10)
        link(f.root + "/a", f.root + "/a link")
        f.file("copy", bytes: 70_000, seed: 10)
        var found: [DupeGroup] = []
        for await group in ExactDupes().find(in: try await f.scan(), scope: ExactScope(minSize: 1, home: "/no home")) {
            found.append(group)
        }
        #expect(found.count == 1)
        #expect(found[0].copies.count == 2)
        let linked = try #require(found[0].copies.firstIndex { !$0.path.hasSuffix("/copy") })
        // Removing a name that has another link frees nothing.
        #expect(found[0].copies[linked].frees == 0)
        #expect(found[0].frees(keeping: linked) > 0)
    }

    @Test func clonesShareStorage() async throws {
        let f = try Folder()
        f.file("original", bytes: 409_600, seed: 11)
        #expect(clonefile(f.root + "/original", f.root + "/clone", 0) == 0)
        // A clone with a part rewritten with the same bytes: same contents, but those blocks are its own.
        f.file("partly own", bytes: 409_600, seed: 13)
        #expect(clonefile(f.root + "/partly own", f.root + "/partly own clone", 0) == 0)
        let fd = open(f.root + "/partly own clone", O_WRONLY)
        let same = try Data(contentsOf: URL(fileURLWithPath: f.root + "/partly own"))
        same.withUnsafeBytes { _ = pwrite(fd, $0.baseAddress, 204_800, 0) }
        fsync(fd)
        close(fd)
        f.file("copy 1", bytes: 300_000, seed: 12)
        f.file("copy 2", bytes: 300_000, seed: 12)
        var byName: [String: DupeGroup] = [:]
        for await group in ExactDupes().find(in: try await f.scan(), scope: ExactScope(minSize: 1, home: "/no home")) {
            byName[(group.copies[0].path as NSString).lastPathComponent] = group
        }
        let clones = try #require(byName["original"] ?? byName["clone"])
        #expect(clones.sharesStorage)
        #expect(clones.frees() == 0)
        let partly = try #require(byName["partly own"] ?? byName["partly own clone"])
        #expect(partly.sharesStorage)
        #expect(partly.frees(keeping: 0) + partly.frees(keeping: 1) >= 204_800)
        let copies = try #require(byName["copy 1"] ?? byName["copy 2"])
        #expect(!copies.sharesStorage)
        #expect(copies.frees() >= 300_000)
    }

    /// A dataless (in iCloud) file is never opened: the flag is faked on a real local file with copies.
    @Test func datalessIsNeverOpened() async throws {
        let f = try Folder()
        for name in ["a", "in cloud", "c", "lonely in cloud", "lonely"] {
            f.file(name, bytes: 90_000, seed: name.hasPrefix("lonely") ? 2 : 1)
        }
        let tree = Tree(rootName: f.root)
        var batch = DirBatch(parent: 0)
        for name in ["a", "in cloud", "c", "lonely in cloud", "lonely"] {
            batch.append(name: name, flags: name.hasSuffix("cloud") ? [.dataless] : [], allocated: 90_112, logical: 90_000)
        }
        tree.append(batch)
        let opened = Opened()
        let found = await groups(ExactDupes(width: 4, onOpen: opened.record), TreeStore(tree: tree), root: f.root)
        #expect(found == [["a", "c"]])
        #expect(!opened.all.isEmpty)
        #expect(!opened.all.contains { $0.hasSuffix("cloud") })
    }

    @Test func scopeSkipsLibraryAndCloudRoots() {
        let scope = ExactScope(home: "/Users/anna")
        #expect(!scope.enters("/Users/anna/Library"))
        #expect(!scope.enters("/System/Volumes/Data/Users/anna/Library"))
        #expect(!scope.enters("/Users/bo/Library/CloudStorage"))
        #expect(!scope.enters("/Volumes/X/Users/bo/Library/Mobile Documents"))
        #expect(scope.enters("/Users/anna/Documents"))
        #expect(scope.enters("/Users/anna/CloudStorage"))
        #expect(scope.enters("/Users/anna/Library2"))
        #expect(ExactScope.isInCloud("/Users/bo/Library/CloudStorage"))
        #expect(ExactScope.isInCloud("/Users/bo/Library/Mobile Documents/com~apple~CloudDocs/x"))
        #expect(!ExactScope.isInCloud("/Users/bo/Library/Caches/CloudStorage"))
    }

    @Test func searchFolderInsideACloudRootFindsNothing() async throws {
        let f = try Folder()
        f.file("Library/CloudStorage/Box/1", bytes: 80_000, seed: 1)
        f.file("Library/CloudStorage/Box/2", bytes: 80_000, seed: 1)
        let store = try await f.scan()
        var box: NodeID = 0
        for id in 0..<NodeID(await store.count) where await store.path(id).hasSuffix("/Box") { box = id }
        let opened = Opened()
        var count = 0
        for await _ in ExactDupes(width: 4, onOpen: opened.record).find(in: store, scope: ExactScope(root: box, minSize: 1)) {
            count += 1
        }
        #expect(box != 0)
        #expect(count == 0)
        #expect(opened.all.isEmpty)
    }

    @Test func keeperRule() {
        let old = Date(timeIntervalSince1970: 1), new = Date(timeIntervalSince1970: 2)
        func copy(_ path: String, _ created: Date) -> DupeCopy { DupeCopy(id: 0, path: path, created: created, modified: created, frees: 10) }
        var (order, reason) = DupeGroup.keeperFirst([copy("/a/b/c", new), copy("/a/b/long", old)])
        #expect(order[0].path == "/a/b/long" && reason == .oldest)
        (order, reason) = DupeGroup.keeperFirst([copy("/a/b/long", old), copy("/a/b/c", old)])
        #expect(order[0].path == "/a/b/c" && reason == .shortestPath)
        (order, reason) = DupeGroup.keeperFirst([copy("/a/y", old), copy("/a/x", old), copy("/a/zzz", old)])
        #expect(order.map(\.path) == ["/a/x", "/a/y", "/a/zzz"] && reason == .firstByName)
        let group = DupeGroup(size: 10, copies: order, keptBecause: reason, sharesStorage: false)
        #expect(group.frees() == 20 && group.frees(keeping: 2) == 20)
    }

    @Test func fileChangingDuringSearchIsDropped() async throws {
        let f = try Folder()
        f.file("1", bytes: 100_000, seed: 1)
        f.file("2", bytes: 100_000, seed: 1)
        f.file("3", bytes: 100_000, seed: 1)
        let store = try await f.scan()
        let changed = f.root + "/3"
        let finder = ExactDupes(width: 1) { path in
            // Touched as it is opened: same contents, new modification time.
            if path == changed { utimes(changed, nil) }
        }
        let found = await groups(finder, store, root: f.root)
        #expect(found == [["1", "2"]])
    }

    @Test func sessionCacheAvoidsRereading() async throws {
        let f = try Folder()
        for i in 0..<3 { f.file("small \(i)", bytes: 20_000, seed: 1) }
        for i in 0..<3 { f.file("big \(i)", bytes: 200_000, seed: 2) }
        let store = try await f.scan()
        let opened = Opened()
        let finder = ExactDupes(width: 4, onOpen: opened.record)
        let first = await groups(finder, store, root: f.root)
        let count = opened.all.count
        #expect(count == 9)  // three small whole, three big partial, three big full
        #expect(await groups(finder, store, root: f.root) == first)
        #expect(opened.all.count == count)
    }

    @Test func stoppingLeavesNoTaskRunning() async throws {
        let f = try Folder()
        for i in 0..<200 {
            f.file("\(i)/a", bytes: 50_000 + i, seed: UInt8(i % 250))
            f.file("\(i)/b", bytes: 50_000 + i, seed: UInt8(i % 250))
        }
        let store = try await f.scan()
        let opened = Opened()
        let finder = ExactDupes(width: 4) { path in
            opened.record(path)
            usleep(2_000)
        }
        let consumer = Task {
            var n = 0
            for await _ in finder.find(in: store, scope: ExactScope(minSize: 1, home: "/no home")) { n += 1 }
            return n
        }
        while opened.all.count < 20 { try await Task.sleep(for: .milliseconds(5)) }
        consumer.cancel()
        let n = await consumer.value
        #expect(n < 200)
        let deadline = ContinuousClock.now + .seconds(5)
        while finder.running.load(ordering: .sequentiallyConsistent) > 0 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(finder.running.load(ordering: .sequentiallyConsistent) == 0)
        let after = opened.all.count
        try await Task.sleep(for: .milliseconds(100))
        #expect(opened.all.count == after)
        #expect(after < 800)
    }
}
