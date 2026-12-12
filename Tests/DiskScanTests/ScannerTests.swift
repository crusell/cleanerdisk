import Darwin
import DiskCore
import Foundation
import Testing
@testable import DiskScan

/// The fixture cases of PLAN 8, built in a temporary folder.
final class Fixture {
    let root: String
    var mounted = false
    let cloneSize = 100 * 4096

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("DiskScanTests-\(UUID().uuidString)").path
        try make()
    }

    deinit {
        chmod(root + "/locked", 0o755)
        if mounted { run("/usr/bin/hdiutil", "detach", "-force", root + "/mnt") }
        try? FileManager.default.removeItem(atPath: root)
    }

    private func dir(_ path: String) { mkdir(root + "/" + path, 0o755) }

    private func file(_ path: String, bytes: Int) {
        FileManager.default.createFile(atPath: root + "/" + path, contents: Data((0..<bytes).map { UInt8(truncatingIfNeeded: $0 &* 31) }))
    }

    @discardableResult
    func run(_ tool: String, _ arguments: String..., requireSuccess: Bool = true) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 || !requireSuccess ? String(decoding: data, as: UTF8.self) : nil
    }

    private func make() throws {
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: false)
        // Nested and empty folders, long and non-ASCII names.
        dir("a"); dir("a/b"); dir("a/b/c"); dir("empty"); dir("a/b/c/empty too")
        file("a/one", bytes: 1000)
        file("a/b/two", bytes: 10_000)
        file("a/b/c/three", bytes: 70_000)
        file("a/zero", bytes: 0)
        file(String(repeating: "n", count: 255), bytes: 10)
        file("Ålö 日本", bytes: 5000)
        file("e\u{301}", bytes: 3000)  // decomposed é
        file(".hidden", bytes: 1)
        // A path past PATH_MAX, made step by step.
        var fd = open(root, O_RDONLY)
        for _ in 0..<6 {
            let name = String(repeating: "d", count: 200)
            mkdirat(fd, name, 0o755)
            let next = openat(fd, name, O_RDONLY)
            close(fd)
            fd = next
        }
        let deep = openat(fd, "deep file", O_CREAT | O_WRONLY, 0o644)
        _ = [UInt8](repeating: 7, count: 9000).withUnsafeBytes { write(deep, $0.baseAddress, $0.count) }
        close(deep)
        close(fd)
        // Hard links: two names and three names.
        dir("links")
        file("links/pair", bytes: 20_000)
        link(root + "/links/pair", root + "/links/pair 2")
        file("links/triple", bytes: 30_000)
        link(root + "/links/triple", root + "/links/triple 2")
        link(root + "/links/triple", root + "/a/triple 3")
        // Clones.
        dir("clones")
        file("clones/original", bytes: cloneSize)
        clonefile(root + "/clones/original", root + "/clones/clone 1", 0)
        clonefile(root + "/clones/original", root + "/clones/clone 2", 0)
        // A sparse file: 100 MB long, one block written (APFS fills short holes, so the hole is long).
        let sparse = open(root + "/sparse", O_CREAT | O_WRONLY, 0o644)
        pwrite(sparse, "x", 1, 99_999_999)
        close(sparse)
        // Symlinks: a loop and one out of the root.
        symlink("loop b", root + "/loop a")
        symlink("loop a", root + "/loop b")
        symlink("/usr", root + "/out")
        // An unreadable folder.
        dir("locked")
        file("locked/secret", bytes: 4096)
        chmod(root + "/locked", 0)
        // A mounted disk image (skipped when hdiutil is not available).
        let dmg = root + "/../" + (root as NSString).lastPathComponent + ".dmg"
        dir("mnt")
        if run("/usr/bin/hdiutil", "create", "-size", "4m", "-fs", "APFS", "-volname", "DiskScanTest", "-ov", dmg) != nil,
           run("/usr/bin/hdiutil", "attach", "-nobrowse", "-noverify", "-mountpoint", root + "/mnt", dmg) != nil {
            mounted = true
            FileManager.default.createFile(atPath: root + "/mnt/inside", contents: Data(count: 50_000))
        }
        try? FileManager.default.removeItem(atPath: dmg)
    }

    // find and du report the locked folder and exit 1; their output still counts.

    /// What `find -x` lists below the root: every entry the scan should hold.
    func findCount() -> Int {
        (run("/usr/bin/find", "-x", root, "-mindepth", "1", requireSuccess: false) ?? "").split(separator: "\n").count
    }

    /// `du -skx` in bytes.
    func duBytes() -> UInt64 {
        UInt64((run("/usr/bin/du", "-skx", root, requireSuccess: false) ?? "0").split(separator: "\t").first.flatMap { UInt64($0) } ?? 0) * 1024
    }
}

/// The scanned tree as a list: path below the root → node.
func scan(_ root: String, readdir: Bool = false) async throws -> (DiskScanner.Result, [String: NodeInfo], TreeStore) {
    let store = TreeStore(rootName: root)
    let scanner = try DiskScanner(root: root, store: store, options: .init(workers: 4, forceReaddir: readdir))
    let result = await scanner.run()
    var nodes: [String: NodeInfo] = [:]
    var queue: [(NodeID, String?)] = [(0, nil)]  // node, parent's path
    while let (id, parent) = queue.popLast() {
        let info = await store.info(id)
        let path = parent.map { ($0.isEmpty ? "" : $0 + "/") + info.name } ?? ""
        if id != 0 { nodes[path] = info }
        queue += info.children.map { ($0, path) }
    }
    return (result, nodes, store)
}

@Suite struct ScannerTests {
    /// One fixture for both readers: building it (and the disk image) is the slow part.
    @Test func fixtureOnBothReadPaths() async throws {
        let fixture = try Fixture()
        let bulk = try await check(fixture, readdir: false)
        let plain = try await check(fixture, readdir: true)
        #expect(Set(bulk.keys) == Set(plain.keys))
        // Which name of a hard link counts depends on the order folders are read in; links are checked in `check`.
        for (path, node) in bulk where !path.hasPrefix("clones") {
            let other = plain[path]
            #expect(other?.flags.kind == node.flags.kind, "\(path)")
            #expect(other?.logical == node.logical, "\(path)")
            if !node.flags.isFolder && !path.contains("triple") && !path.contains("pair") {
                #expect(other?.allocated == node.allocated, "\(path)")
            }
        }
    }

    private func check(_ fixture: Fixture, readdir: Bool) async throws -> [String: NodeInfo] {
        let (result, nodes, store) = try await scan(fixture.root, readdir: readdir)
        #expect(result.usedReaddir == readdir)
        #expect(result.entries == fixture.findCount())
        #expect(result.entries == nodes.count)

        // Sizes and names.
        #expect(nodes["a/b/c/three"]?.logical == 70_000)
        #expect(nodes["a/b/c/three"]?.allocated == 73_728)
        #expect(nodes["a/zero"]?.allocated == 0)
        #expect(nodes["a/b/c/empty too"]?.children.isEmpty == true)
        #expect(nodes["empty"]?.flags.isFolder == true)
        #expect(nodes[String(repeating: "n", count: 255)]?.logical == 10)
        #expect(nodes["Ålö 日本"]?.logical == 5000)
        #expect(nodes["e\u{301}"]?.logical == 3000)
        #expect(nodes[".hidden"]?.flags.contains(.hidden) == true)
        #expect(nodes["a"]?.allocated == nodes["a/one"]!.allocated + nodes["a/b"]!.allocated + nodes["a/triple 3"]!.allocated)

        // Past PATH_MAX.
        let deep = Array(repeating: String(repeating: "d", count: 200), count: 6).joined(separator: "/") + "/deep file"
        #expect(nodes[deep]?.logical == 9000)

        // Hard links counted once.
        let pair = ["links/pair", "links/pair 2"].compactMap { nodes[$0] }
        let triple = ["links/triple", "links/triple 2", "a/triple 3"].compactMap { nodes[$0] }
        for names in [pair, triple] {
            #expect(names.filter { !$0.flags.contains(.hardLinkExtra) }.count == 1)
            #expect(names.filter { $0.flags.contains(.hardLinkExtra) }.allSatisfy { $0.allocated == 0 })
            #expect(names.map(\.allocated).reduce(0, +) > 0)
        }

        // Clones: with the bulk call the second and later count only their private size.
        let clones = ["clones/original", "clones/clone 1", "clones/clone 2"].compactMap { nodes[$0] }
        #expect(clones.count == 3)
        if readdir {
            #expect(clones.allSatisfy { $0.flags.isDisjoint(with: [.mayShareBlocks, .cloneExtra]) })
        } else {
            #expect(clones.allSatisfy { $0.flags.contains(.mayShareBlocks) })
            #expect(clones.filter { $0.flags.contains(.cloneExtra) }.count == 2)
            #expect(nodes["clones"]?.allocated == UInt64(fixture.cloneSize))
        }

        // Sparse: allocated is what is on disk.
        #expect(nodes["sparse"]?.logical == 100_000_000)
        #expect((nodes["sparse"]?.allocated ?? .max) < 100_000)

        // Symlinks are leaves.
        for name in ["loop a", "loop b", "out"] {
            #expect(nodes[name]?.flags.kind == .symlink)
            #expect(nodes[name]?.children.isEmpty == true)
        }
        #expect(!nodes.keys.contains { $0.hasPrefix("out/") })

        // Not read, and listed.
        #expect(nodes["locked"]?.flags.contains(.notRead) == true)
        #expect(result.notRead.count == 1)
        let notRead = try #require(result.notRead.first)
        #expect(await store.path(notRead.id) == fixture.root + "/locked")
        #expect(result.notRead.first?.error == EACCES)

        // The disk image is a leaf.
        if fixture.mounted {
            #expect(nodes["mnt"]?.flags.contains(.mountPoint) == true)
            #expect(nodes["mnt"]?.children.isEmpty == true)
        }

        // Total against du, within a block per entry; du counts every clone in full.
        let cloneSavings = readdir ? 0 : UInt64(2 * fixture.cloneSize)
        let du = fixture.duBytes()
        let difference = Int64(result.allocated + cloneSavings) - Int64(du)
        #expect(abs(difference) <= Int64(result.entries) * 4096, "scan \(result.allocated) du \(du)")
        return nodes
    }

    @Test func stopEndsTheScan() async throws {
        let root = FileManager.default.temporaryDirectory.path
        let store = TreeStore(rootName: root)
        let scanner = try DiskScanner(root: root, store: store)
        scanner.stop()
        let result = await scanner.run()
        #expect(result.stopped)
        #expect(result.entries == 0)
    }

    @Test func rootMustBeAFolder() {
        #expect(throws: ScanError.self) { try DiskScanner(root: "/etc/hosts", store: TreeStore(rootName: "x")) }
        #expect(throws: ScanError.self) { try DiskScanner(root: "/no such folder 7f3", store: TreeStore(rootName: "x")) }
    }
}

@Suite struct VolumeTests {
    @Test func startupDiskScansTheDataVolume() throws {
        let volumes = Volumes.list()
        let startup = try #require(volumes.first { $0.path == "/" })
        #expect(startup.scanRoot == Volumes.dataVolume)
        #expect(startup.figures.capacity > 0)
        #expect(startup.figures.used > 0)
        #expect(startup.figures.used <= startup.figures.capacity)
    }

    @Test func displayPathsDropTheDataPrefix() {
        let paths = DisplayPaths()
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) }!
        #expect(paths.display(Volumes.dataVolume + home) == home)
        #expect(paths.display(Volumes.dataVolume + "/no such folder 7f3/x") == Volumes.dataVolume + "/no such folder 7f3/x")
        #expect(paths.display("/tmp/x") == "/tmp/x")
        #expect(paths.display(Volumes.dataVolume) == Volumes.dataVolume)
    }

    @Test func fullDiskAccessProbeAnswers() {
        _ = FullDiskAccess.isGranted()  // false from a bare shell; the point is that it returns
    }
}
