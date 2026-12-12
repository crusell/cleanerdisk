import DiskCore
import Foundation
import Testing
@testable import DiskApp

/// A fresh folder in the temporary folder, removed by the test (the app itself never erases anything).
func scratchFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("CleanerDiskTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func write(_ text: String, to url: URL) throws { try Data(text.utf8).write(to: url) }

func item(_ url: URL, id: NodeID = 1, inodeOffset: UInt64 = 0) -> Trasher.Item {
    let identity = Trasher.identity(url.path) ?? (0, 0)
    return Trasher.Item(id: id, path: url.path, bytes: 1, device: identity.device, inode: identity.inode + inodeOffset,
                        verdict: .allowed)!
}

@MainActor @Suite(.serialized) struct TrasherTests {
    @Test func refusedItemCannotBeMade() {
        #expect(Trasher.Item(id: 1, path: "/x", bytes: 1, device: 1, inode: 1, verdict: .refused("no")) == nil)
        #expect(Trasher.Item(id: 1, path: "/x", bytes: 1, device: 1, inode: 1, verdict: .caution(["careful"])) != nil)
    }

    @Test func roundTripToTheTrashAndBack() async throws {
        let folder = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = folder.appendingPathComponent("a.txt"), sub = folder.appendingPathComponent("Sub")
        try write("a", to: a)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try write("b", to: sub.appendingPathComponent("b.txt"))
        let link = folder.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: a)

        let out = await Trasher.move([item(a, id: 1), item(sub, id: 2), item(link, id: 3)])
        #expect(out.failed.isEmpty)
        #expect(out.moved.map(\.id) == [1, 2, 3])
        for moved in out.moved {
            #expect(Trasher.identity(moved.original.path) == nil)
            #expect(Trasher.identity(moved.trashed.path) != nil)
        }
        // Symlinks go as links: the file it points to stays until it goes itself.
        #expect(out.moved[2].trashed.path.contains(".Trash"))

        let back = await Trasher.putBack(out.moved)
        #expect(back.failed.isEmpty)
        #expect(back.restored.count == 3)
        #expect(try String(contentsOf: a, encoding: .utf8) == "a")
        #expect(try String(contentsOf: sub.appendingPathComponent("b.txt"), encoding: .utf8) == "b")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == a.path)
    }

    @Test func changedOrMissingItemIsSkipped() async throws {
        let folder = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = folder.appendingPathComponent("a.txt")
        try write("a", to: a)
        let missing = item(folder.appendingPathComponent("gone.txt"))
        let out = await Trasher.move([item(a, inodeOffset: 1), missing])
        #expect(out.moved.isEmpty)
        #expect(out.failed.map(\.reason) == [Trasher.changed, Trasher.changed])
        #expect(FileManager.default.fileExists(atPath: a.path))
    }

    @Test func undoSkipsAPlaceThatIsTaken() async throws {
        let folder = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = folder.appendingPathComponent("a.txt")
        try write("old", to: a)
        let out = await Trasher.move([item(a)])
        try #require(out.moved.count == 1)
        try write("new", to: a)
        let back = await Trasher.putBack(out.moved)
        #expect(back.restored.isEmpty)
        #expect(back.failed.map(\.reason) == [Trasher.placeTaken])
        #expect(try String(contentsOf: a, encoding: .utf8) == "new")
        // Leave the Trash as it was.
        try FileManager.default.moveItem(at: out.moved[0].trashed, to: folder.appendingPathComponent("old.txt"))
    }

    /// The whole path: scan a folder, collect, move, the tree drops the items, Undo brings them back.
    @Test func collectorMovesAndUndoesOnARealScan() async throws {
        let folder = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try write(String(repeating: "x", count: 50_000), to: folder.appendingPathComponent("big.dat"))
        try write("y", to: folder.appendingPathComponent("small.txt"))
        let map = try MapModel(root: folder.path, title: "Test", isVolume: false)
        map.radius = 300
        await map.settled()
        let c = Collector()
        c.attach(map)
        await c.add(urls: [URL(fileURLWithPath: map.root + "/big.dat")])
        try #require(c.items.count == 1, "\(c.notice ?? "")")
        let bytes = c.total
        await c.moveToTrash()
        #expect(c.items.isEmpty)
        #expect(c.trashedBytes == bytes)
        #expect(c.banner?.text.hasPrefix("Moved ") == true)
        #expect(c.banner?.text.hasSuffix("The space is free once the Trash is emptied.") == true)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("big.dat").path))
        await caughtUp(map)
        #expect(map.snapshot?.rows.map(\.name) == ["small.txt"])

        #expect(c.canUndo)
        await c.undo()
        #expect(c.banner?.text == "Put back 1 item.")
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("big.dat").path))
        await caughtUp(map)
        #expect(map.snapshot?.rows.map(\.name) == ["big.dat", "small.txt"])
        #expect(c.trashedBytes == 0)
    }
}
