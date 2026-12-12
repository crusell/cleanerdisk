import AppKit
import DiskApp
import DiskDupes

/// Duplicates view shots (docs/phases/6). The fixture is made in ~/Library/Caches/CleanerDiskFixtures/dupes-ui-shots
/// and only it is scanned. The Photos library is a fake made of the fixture photos; the real one is never touched.
func makeDupesFixture() throws -> String {
    let base = NSHomeDirectory() + "/Library/Caches/CleanerDiskFixtures/dupes-ui-shots"
    let fm = FileManager.default
    if fm.fileExists(atPath: base) { try fm.removeItem(atPath: base) }
    func write(_ path: String, mb: Double, seed: UInt8) throws {
        let url = URL(fileURLWithPath: base + "/" + path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = Data(repeating: seed, count: Int(mb * 1_000_000))
        data[0] = seed &+ 1
        try data.write(to: url)
    }
    let copies: [(Double, UInt8, [String])] = [
        (48, 1, ["Movies/Holiday 2024.mov", "Desktop/Holiday 2024.mov", "Downloads/Holiday 2024 (1).mov"]),
        (22, 2, ["Documents/Thesis/thesis-final.pdf", "Downloads/thesis-final.pdf"]),
        (9, 3, ["Music/Live/track 01.wav", "Desktop/old/track 01.wav"]),
        (3.5, 4, ["Documents/Taxes/2023 return.pdf", "Downloads/2023 return.pdf", "Desktop/2023 return copy.pdf"]),
        (1.2, 5, ["Documents/Letters/letter.pages.zip", "Downloads/letter.pages.zip"]),
        (6, 6, ["Documents/Notes/unique.txt"]),
    ]
    for (mb, seed, paths) in copies {
        for path in paths { try write(path, mb: mb, seed: seed) }
    }
    try PhotoFixture.make(in: base + "/Pictures/Trip", scenes: 4, secondShots: 2, unrelated: 3, width: 1400)
    return base
}

func dupesShots() async {
    try! FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let base = try! makeDupesFixture()
    delegate.window.setContentSize(NSSize(width: 1180, height: 760))
    delegate.window.center()
    let model = delegate.model
    for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        NSApp.appearance = NSAppearance(named: appearance)

        DupesShots.useFakeLibrary(folder: base + "/Pictures/Trip", denied: false)
        model.pane = .map
        model.scan(folder: base)
        guard let map = model.map else { exit(1) }
        await map.settled()
        model.pane = .duplicates
        await capture("exact-before-\(suffix)")
        await DupesShots.exact(map)
        await capture("exact-\(suffix)")

        await DupesShots.similar(map, source: .folders)
        await pause(1)  // thumbnails
        await capture("similar-folders-\(suffix)")
        DupesShots.compare(map, open: true)
        await pause(1.2)
        await capture("compare-\(suffix)")
        DupesShots.compare(map, open: false)

        await DupesShots.similar(map, source: .library)
        await pause(1)
        await capture("photos-library-\(suffix)")

        // A new scan, so the library is opened fresh with access denied.
        DupesShots.useFakeLibrary(folder: base + "/Pictures/Trip", denied: true)
        model.pane = .map  // the map sets the radius `settled` waits for
        model.scan(folder: base)
        guard let denied = model.map else { exit(1) }
        await denied.settled()
        model.pane = .duplicates
        await DupesShots.similar(denied, source: .library)
        await capture("photos-denied-\(suffix)")
        model.pane = .map
    }
    exit(0)
}
