import AppKit
import DiskApp
import DiskScan

// Opens the app's window in set states and saves screenshots with `screencapture -l` (it works while the screen is
// locked; `cacheDisplay` draws glass and Metal blank). Scans only the folders given here, never the home folder.
//   swift run UIShots <output folder> <folder to map> <slow folder for the scanning shot>
CloudPolicy.apply()
setvbuf(stdout, nil, _IONBF, 0)
//   swift run UIShots <output folder> --phase8   the welcome, the guide, Settings and About (docs/phases/8)
let arguments = CommandLine.arguments
let phase8 = arguments.count == 3 && arguments[2] == "--phase8"
//   swift run UIShots <output folder> --dupes    the Duplicates view (docs/phases/6, DupesUIShots.swift)
let dupesOnly = arguments.count == 3 && arguments[2] == "--dupes"
guard arguments.count == 4 || phase8 || dupesOnly else {
    print("usage: UIShots <output folder> <folder to map> <slow folder> | UIShots <output folder> --phase8")
    exit(2)
}
let output = URL(fileURLWithPath: arguments[1])
let mapFolder = arguments[2], slowFolder = arguments.last!

// The welcome is opened on purpose below, never at launch; the access state is set by the shots.
UserDefaults.standard.setVolatileDomain(["onboardingSeen": true], forName: UserDefaults.argumentDomain)
var fakeAccess = false
Onboarding.shared = Onboarding(probe: { fakeAccess })
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate

/// A folder with a readable and an unreadable subfolder, and an empty folder.
func makeFixtures() throws -> (notRead: String, empty: String, collect: String) {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("CleanerDiskShots")
    if FileManager.default.fileExists(atPath: base.path) {
        chmod(base.appendingPathComponent("Folders/Locked").path, 0o755)
        try FileManager.default.removeItem(at: base)
    }
    let folders = base.appendingPathComponent("Folders")
    for (name, sizes) in [("Projects", [40, 25, 10]), ("Music", [30, 12]), ("Locked", [5])] {
        let folder = folders.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (i, mb) in sizes.enumerated() {
            try Data(repeating: 1, count: mb * 100_000).write(to: folder.appendingPathComponent("file \(i + 1).dat"))
        }
    }
    chmod(folders.appendingPathComponent("Locked").path, 0)
    let empty = base.appendingPathComponent("Empty folder")
    try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
    // For the collector: moved to the Trash and put back by Undo during the run.
    let collect = base.appendingPathComponent("Collect")
    for (name, mb) in [("Old renders/render 1.mov", 60), ("Old renders/render 2.mov", 35), ("Holiday.photoslibrary/db", 45),
                       ("installer.dmg", 30), ("notes.txt", 1)] {
        let file = collect.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: mb * 100_000).write(to: file)
    }
    return (folders.path, empty.path, collect.path)
}

func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

func run(_ tool: String, _ arguments: String...) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    process.standardOutput = FileHandle.nullDevice
    try? process.run()
    process.waitUntilExit()
}

func capture(_ name: String, window: NSWindow) async { await capture(name, window: window.windowNumber) }

func capture(_ name: String, window: Int? = nil) async {
    await pause(0.6)
    let path = output.appendingPathComponent(name + ".png").path
    run("/usr/sbin/screencapture", "-l", String(window ?? delegate.window.windowNumber), "-o", "-x", path)
    run("/usr/bin/sips", "-Z", "1200", path)
    print("saved", path)
}

/// Every welcome screen, the guide before and after "Open System Settings" and with access, Settings, About.
func phase8Shots() async {
    try! FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let onboarding = Onboarding.shared
    for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        NSApp.appearance = NSAppearance(named: appearance)
        fakeAccess = false
        onboarding.refresh()
        for page in 0..<4 {
            onboarding.showWelcome(page: page)
            await pause(1.6)  // the drawings finish
            await capture("welcome-\(page + 1)-\(suffix)", window: onboarding.window!.windowNumber)
        }
        onboarding.showGuide()
        await capture("guide-\(suffix)", window: onboarding.window!.windowNumber)
        onboarding.requested = true
        await capture("guide-requested-\(suffix)", window: onboarding.window!.windowNumber)
        fakeAccess = true
        onboarding.refresh()
        await pause(1)
        await capture("guide-granted-\(suffix)", window: onboarding.window!.windowNumber)
        onboarding.finish()
        fakeAccess = false
        onboarding.refresh()
        SettingsWindow.show()
        await capture("settings-\(suffix)", window: SettingsWindow.windowNumber)
        NSApp.keyWindow?.close()
        About.show()
        await pause(0.4)
        let about = NSApp.windows.first { $0.isVisible && $0 !== delegate.window && $0 is NSPanel }
        await capture("about-\(suffix)", window: about?.windowNumber)
        about?.close()
    }
    exit(0)
}

Task { @MainActor in
    await pause(0.5)
    if phase8 { await phase8Shots() }
    if dupesOnly { await dupesShots() }
    let fixtures = try! makeFixtures()
    try! FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    delegate.window.setContentSize(NSSize(width: 1180, height: 760))
    delegate.window.center()
    let model = delegate.model
    for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        NSApp.appearance = NSAppearance(named: appearance)
        model.close()
        await capture("start-\(suffix)")

        model.scan(folder: slowFolder)
        await pause(1.5)
        await capture("scanning-\(suffix)")
        model.map?.stop()
        await model.map?.settled()

        model.scan(folder: mapFolder)
        await model.map?.settled()
        await capture("map-\(suffix)")
        delegate.hoverLargestSlice(ring: 2)
        await capture("hover-\(suffix)")

        model.scan(folder: fixtures.notRead)
        await model.map?.settled()
        model.map?.select(childNamed: "Locked")
        await capture("not-read-list-\(suffix)")
        await model.map?.openChild(named: "Locked")
        await capture("not-read-\(suffix)")

        model.scan(folder: fixtures.empty)
        await model.map?.settled()
        await capture("empty-\(suffix)")

        await knownShots(suffix: suffix, empty: fixtures.empty)
        // Collector (phase 4): empty, with items, the confirm sheet, and the banner after a move (then Undo).
        model.scan(folder: fixtures.collect)
        await model.map?.settled()
        await capture("collector-empty-\(suffix)")
        await model.collect(childrenNamed: ["Old renders", "Holiday.photoslibrary", "installer.dmg"])
        model.setCollector(expanded: true, confirming: false)
        await capture("collector-items-\(suffix)")
        model.setCollector(expanded: false, confirming: true)
        await pause(0.8)
        if let sheet = delegate.window.attachedSheet { await capture("collector-confirm-\(suffix)", window: sheet) }
        model.setCollector(expanded: false, confirming: false)
        await pause(0.5)
        await model.moveCollectedToTrash()
        await capture("collector-banner-\(suffix)")
        await model.undoMoveToTrash()
        await capture("collector-undone-\(suffix)")
    }
    chmod(URL(fileURLWithPath: fixtures.notRead).appendingPathComponent("Locked").path, 0o755)
    exit(0)
}
NSApplication.shared.run()
