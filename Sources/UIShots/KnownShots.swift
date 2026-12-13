import AppKit
import DiskApp
import DiskExplain

/// Known space shots (docs/phases/5). They scan a fixture home only, so run UIShots with
/// `CFFIXED_USER_HOME=/private/tmp/CleanerDiskHome TMPDIR=/private/tmp/CleanerDiskHome/tmp`; without it they are
/// skipped. Not inside `/private/tmp/claude-<uid>`, which is a Claude scratch folder itself.
/// Apple Intelligence may be off, so "What is this?" uses a fake model with a fixed answer.
struct FakeFolderModel: FolderModel {
    var isAvailable: Bool { true }
    func respond(instructions: String, prompt: String) async throws -> String {
        "Code projects of your own, with packages they downloaded. Your code does not come back; the packages "
            + "come back when a project installs them again."
    }
}

/// The fixture home, or nil when the environment does not point at a temporary one.
func knownHome() -> String? {
    guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], home.contains("CleanerDiskHome"),
          home.hasPrefix("/private/tmp/") || home.hasPrefix("/tmp/") else {
        return nil
    }
    return home
}

/// Known places with real allocated sizes (zeros would be sparse on APFS, so the bytes are 1).
func makeKnownHome(_ home: String) throws {
    let fm = FileManager.default
    if fm.fileExists(atPath: home) { try fm.removeItem(atPath: home) }
    let tmp = ProcessInfo.processInfo.environment["TMPDIR"] ?? home + "/tmp"
    let oldDate = Date(timeIntervalSinceNow: -400 * 86_400)
    let files: [(String, Int, Date?)] = [
        ("Library/Caches/com.example.browser/Cache.db", 140, nil),
        ("Library/Caches/com.example.music/artwork.db", 30, nil),
        ("Library/Developer/Xcode/DerivedData/Weather-abc/Build.db", 70, nil),
        ("Library/Application Support/MobileSync/Backup/00008110-0001/Manifest.db", 60, nil),
        ("Downloads/installer-2024.dmg", 55, oldDate),
        ("Downloads/report.pdf", 2, nil),
        ("Library/Application Support/Claude/vm_bundles/claude.vm/disk.img", 45, nil),
        ("Library/Logs/Claude/main.log", 2, nil),
        (".claude/projects/-Users-anna-Code-web-app/session-1.jsonl", 9, nil),
        (".claude/projects/-Users-anna-Code-notes/session-2.jsonl", 3, nil),
        (".claude/file-history/abc/1.txt", 4, nil),
        (".claude/settings.json", 1, nil),
        (tmp + "/claude-1a2b/tasks/b7f3.output", 38, nil),
        (tmp + "/claude-1a2b/tasks/c9d1.output", 12, nil),
        (tmp + "/claude-1a2b/tasks/a2e4.output", 3, nil),
        ("Code/web-app/node_modules/react/index.js", 25, nil),
        ("Code/web-app/src/app.swift", 1, nil),
        ("Code/web-app/.claude/worktrees/fix-login/node_modules/react/index.js", 20, nil),
        ("Documents/Letters/letter.pages", 8, nil),
        // The Developer group (docs/phases/dev-space.md).
        ("Code/ftak/Cargo.toml", 1, nil),
        ("Code/ftak/target/debug/ftak", 120, nil),
        ("Code/disk/Package.swift", 1, nil),
        ("Code/disk/.build/debug/disk.o", 65, nil),
        ("Library/Developer/CoreSimulator/Devices/1A2B/data/app.db", 75, nil),
        ("Library/Developer/CoreSimulator/Devices/3C4D/data/app.db", 58, nil),
        ("Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw", 90, nil),
        ("Library/Caches/Homebrew/downloads/node.tar.gz", 55, nil),
        ("Library/Caches/com.apple.SwiftUI.Drag-7F3A/Ubuntu Server/disk.vdi", 80, nil),
    ]
    for (path, mb, date) in files {
        let url = URL(fileURLWithPath: path.hasPrefix("/") ? path : home + "/" + path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: mb * 1_000_000).write(to: url)
        if let date { try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path) }
    }
    let devices = home + "/Library/Developer/CoreSimulator/Devices/"
    (["name": "iPhone 17", "runtime": "com.apple.CoreSimulator.SimRuntime.iOS-26-2"] as NSDictionary)
        .write(toFile: devices + "1A2B/device.plist", atomically: true)
    (["name": "iPhone 12", "runtime": "com.apple.CoreSimulator.SimRuntime.iOS-15-0"] as NSDictionary)
        .write(toFile: devices + "3C4D/device.plist", atomically: true)
    let info: NSDictionary = ["Device Name": "Anna’s iPhone", "Last Backup Date": Date(timeIntervalSince1970: 1_741_000_000)]
    info.write(toFile: home + "/Library/Application Support/MobileSync/Backup/00008110-0001/Info.plist", atomically: true)
}

func knownShots(suffix: String, empty: String) async {
    guard let home = knownHome() else {
        print("skipped Known space shots: set CFFIXED_USER_HOME to a temporary CleanerDiskHome")
        return
    }
    let model = delegate.model
    KnownModel.makeExplainer = { FolderExplainer(model: FakeFolderModel()) }
    KnownModel.installedSimulatorSystems = { ["com.apple.CoreSimulator.SimRuntime.iOS-26-2"] }
    try! makeKnownHome(home)
    model.scan(folder: home)
    await model.map?.settled()
    await pause(0.3)

    model.pane = .known
    await capture("known-\(suffix)")
    delegate.scrollKnown(toRow: "Rust build folder")
    await capture("known-developer-\(suffix)")
    delegate.scrollToEnd()
    await capture("known-claude-\(suffix)")

    model.pane = .map
    await pause(0.3)
    await model.map?.openChild(named: "Library")
    await pause(0.5)
    delegate.hoverSlice(named: "Caches")
    await capture("known-hover-\(suffix)")

    model.scan(folder: home)
    await model.map?.settled()
    await pause(0.5)
    delegate.explain(childNamed: "Code")
    await pause(0.3)
    delegate.hoverSlice(named: "Code")
    await capture("what-is-this-\(suffix)")

    model.scan(folder: empty)
    await model.map?.settled()
    model.pane = .known
    await capture("known-empty-\(suffix)")
    model.pane = .map
}
