import DiskCore
import Foundation
import Testing
@testable import DiskScan

/// A fixture home folder and tmp root on disk, scanned like a real disk (PLAN 4.5, 4.6).
@Suite struct KnownPlacesTests {
    let base: String
    let context: HomeContext

    init() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("KnownPlacesTests-\(UUID().uuidString)").path
        context = HomeContext(home: base + "/home", uid: 501, tmpDir: base + "/T", tmpRoot: base + "/tmp")
        let files: [String: Int] = [
            "home/.claude/settings.json": 100,
            "home/.claude/CLAUDE.md": 100,
            "home/.claude/skills/x/SKILL.md": 100,
            "home/.claude/projects/-Users-anna-app/one.jsonl": 40_000,
            "home/.claude/projects/-Users-anna-app/memory/MEMORY.md": 100,
            "home/.claude/projects/-Users-anna-web/two.jsonl": 90_000,
            "home/.claude/file-history/s1/a": 8000,
            "home/.claude/debug/log.txt": 8000,
            "home/.local/share/claude/versions/2.0.9": 50_000,
            "home/.local/share/claude/versions/2.0.10": 50_000,
            "home/.local/share/claude/versions/1.9.99": 50_000,
            "home/Library/Application Support/Claude/vm_bundles/claudevm.bundle/rootfs.img": 300_000,
            "home/Library/Application Support/Claude/claude-code/2.1.0/claude": 20_000,
            "home/Library/Application Support/Claude/Cache/data_0": 4000,
            "home/Library/Application Support/Claude/Local Storage/x": 4000,
            "home/Library/Caches/com.example/blob": 60_000,
            "home/Library/Logs/Claude/main.log": 4000,
            "home/Library/Developer/Xcode/DerivedData/App-abc/Build/x.o": 70_000,
            "home/Library/Developer/Xcode/iOS DeviceSupport/18.0/sym": 10_000,
            "home/Downloads/old.dmg": 30_000,
            "home/Downloads/new.zip": 20_000,
            "home/Code/repo/.claude/worktrees/x/node_modules/a.js": 25_000,
            "home/Code/repo/src/main.swift": 1000,
            "tmp/claude-501/tasks/big.output": 500_000,
            "tmp/claude-501/tasks/small.output": 1000,
            "tmp/claude-502/other": 1000,
            "T/claude-abc/scratch.txt": 2000,
        ]
        for (path, size) in files {
            let url = URL(fileURLWithPath: base + "/" + path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: url.path, contents: Data(repeating: 7, count: size))
        }
        // Two years old.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -2 * 365 * 86_400)],
                                              ofItemAtPath: base + "/home/Downloads/old.dmg")
    }

    func known() async throws -> [KnownMatch] {
        let store = TreeStore(rootName: base)
        _ = await (try DiskScanner(root: base, store: store, options: .init(workers: 2))).run()
        let found = await store.knownPlaces(rootPath: base, context: context, minimumSize: 0)
        try? FileManager.default.removeItem(atPath: base)
        return found
    }

    @Test func findsEveryRowInTheFixture() async throws {
        let rows = try await known()
        let byID = Dictionary(grouping: rows, by: \.place.id)
        let home = base + "/home"
        #expect(byID["claudeScratch"]?.map(\.path).sorted() == [base + "/T/claude-abc", base + "/tmp/claude-501"])
        let scratch = byID["claudeScratch"]!.first { $0.path.hasSuffix("claude-501") }!
        #expect(scratch.children.map(\.path) == [base + "/tmp/claude-501/tasks/big.output",
                                                 base + "/tmp/claude-501/tasks/small.output"])
        #expect(byID["claudeProjects"]?.first?.children.map(\.path)
                == [home + "/.claude/projects/-Users-anna-web", home + "/.claude/projects/-Users-anna-app"])
        #expect(byID["claudeFileHistory"]?.count == 1)
        #expect(byID["claudeDebug"]?.count == 1)
        #expect(byID["claudeTelemetry"] == nil)
        #expect(byID["claudeVersions"]?.map(\.path).sorted()
                == [home + "/.local/share/claude/versions/1.9.99", home + "/.local/share/claude/versions/2.0.9"])
        #expect(byID["claudeVMBundles"]?.first?.path == home + "/Library/Application Support/Claude/vm_bundles")
        #expect(byID["claudeBundledCLI"]?.first?.path == home + "/Library/Application Support/Claude/claude-code")
        #expect(byID["claudeAppCache"]?.map(\.path) == [home + "/Library/Application Support/Claude/Cache"])
        #expect(byID["claudeLogs"]?.count == 1)
        #expect(byID["claudeWorktree"]?.map(\.path) == [home + "/Code/repo/.claude/worktrees/x"])
        #expect(byID["caches"]?.count == 1)
        #expect(byID["logs"]?.count == 1)
        #expect(byID["derivedData"]?.count == 1)
        #expect(byID["deviceSupport"]?.first?.path == home + "/Library/Developer/Xcode/iOS DeviceSupport")
        let downloads = byID["oldDownloads"]!.first!
        #expect(downloads.children.map(\.path) == [home + "/Downloads/old.dmg"])
        #expect(downloads.size == downloads.children[0].size)
        // Sizes only, largest first.
        #expect(rows.map(\.size) == rows.map(\.size).sorted(by: >))
        #expect(scratch.size >= 500_000)
    }

    @Test func generalRowsNeedFiftyMegabytes() async throws {
        let store = TreeStore(rootName: base)
        _ = await (try DiskScanner(root: base, store: store, options: .init(workers: 2))).run()
        let rows = await store.knownPlaces(rootPath: base, context: context)
        #expect(rows.allSatisfy { $0.place.group == .claude })
        #expect(!rows.isEmpty)
        // The tree knows a project folder holds memory, so it is refused; its transcript is not.
        let project = rows.first { $0.place.id == "claudeProjects" }!.children
        let app = project.first { $0.path.hasSuffix("-app") }!, web = project.first { $0.path.hasSuffix("-web") }!
        #expect(await store.safety(app.id, rootPath: base, context: context) == .refused(KnownPlaces.holdsNeverOfferReason))
        #expect(await store.safety(web.id, rootPath: base, context: context) == .allowed)
        try? FileManager.default.removeItem(atPath: base)
    }

    @Test func claudeProcessMatch() {
        #expect(ClaudeProcesses.isClaude("/Applications/Claude.app/Contents/MacOS/Claude"))
        #expect(ClaudeProcesses.isClaude("/Users/anna/.local/share/claude/versions/2.1.0"))
        #expect(ClaudeProcesses.isClaude("/opt/homebrew/bin/claude"))
        #expect(!ClaudeProcesses.isClaude("/Applications/Claude.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper"))
        _ = ClaudeProcesses.anyRunning()
    }

    @Test func currentContext() {
        let c = HomeContext.current()
        #expect(c.uid == getuid())
        #expect(!c.tmpDir.hasSuffix("/") && c.tmpDir.hasPrefix("/private/"))
    }
}
