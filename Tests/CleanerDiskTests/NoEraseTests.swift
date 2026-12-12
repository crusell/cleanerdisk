import Foundation
import Testing

/// PLAN 5 and phase 4: things leave only through `FileManager.trashItem`. No source of the app may call anything
/// that erases a file. UIShots and DiskFixture are tools outside the app bundle and are not checked.
@Suite struct NoEraseTests {
    static let appTargets = ["CleanerDisk", "DiskApp", "DiskCore", "DiskScan", "DiskDupes", "DiskExplain"]
    /// Foundation's and libc's ways to erase, a shell `rm`, and asking for more rights. `remove(` only as a free
    /// function (libc's), so `Array.remove(at:)` is fine.
    static let banned = [#"removeItem"#, #"unlink"#, #"rmdir"#, #"removefile"#, #"(?<![.\w])remove\("#, #"/bin/rm\b"#,
                         #""rm""#, #"\btruncate\("#, #"emptyTrash"#, #"AuthorizationExecute"#, #"\bsudo\b"#]

    static var sources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
    }

    @Test func noCodePathErasesAFile() throws {
        var checked = 0, found: [String] = []
        for target in Self.appTargets {
            let folder = Self.sources.appendingPathComponent(target)
            guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in files where url.pathExtension == "swift" {
                checked += 1
                let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false)
                for (i, line) in lines.enumerated() {
                    for word in Self.banned where line.range(of: word, options: .regularExpression) != nil {
                        found.append("\(target)/\(url.lastPathComponent):\(i + 1): \(word)")
                    }
                }
            }
        }
        #expect(checked > 20)
        #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
    }

    @Test func trasherUsesTheTrash() throws {
        let trasher = try String(contentsOf: Self.sources.appendingPathComponent("DiskApp/Trasher.swift"), encoding: .utf8)
        #expect(trasher.contains("FileManager.default.trashItem("))
    }
}
