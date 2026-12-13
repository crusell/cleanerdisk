import Foundation
import Testing
import UniformTypeIdentifiers
@testable import DiskApp

/// Dragging must never copy a file (docs/phases/dev-space.md): SwiftUI's `draggable(URL)` left a full copy of a
/// 41 GB folder in `~/Library/Caches/com.apple.SwiftUI.Drag-*`. Drags and drops carry the address only.
@MainActor @Suite struct DragCopyTests {
    @Test func noSwiftUIFileTransferInTheApp() throws {
        let banned = [#"\.draggable\("#, #"\.dropDestination\("#, #"NSItemProvider\(object:"#, #"NSItemProvider\(contentsOf:"#,
                      #"FileRepresentation"#, #"registerFileRepresentation"#]
        var found: [String] = []
        let folder = NoEraseTests.sources.appendingPathComponent("DiskApp")
        let files = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
        for case let url as URL in files where url.pathExtension == "swift" {
            let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false)
            for (i, line) in lines.enumerated() where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                for word in banned where line.range(of: word, options: .regularExpression) != nil {
                    found.append("\(url.lastPathComponent):\(i + 1): \(word)")
                }
            }
        }
        #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
    }

    /// A list row puts its path on the drag as text and nothing else; a drop reads the same address back, and
    /// reads a file URL (from Finder or the map) from its data.
    @Test func aDragCarriesTheAddressOnly() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DragCopyTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("disk image.vdi")
        try Data("x".utf8).write(to: file)

        let row = FileDrops.provider(for: file)
        #expect(row.registeredTypeIdentifiers == [UTType.utf8PlainText.identifier])
        let finder = NSItemProvider()
        finder.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { done in
            done(folder.dataRepresentation, nil)
            return nil
        }
        let text = NSItemProvider()
        text.registerDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier, visibility: .all) { done in
            done(Data("not a path".utf8), nil)
            return nil
        }
        let urls = await FileDrops.urls(from: [row, finder, text, NSItemProvider()])
        #expect(urls.map(\.path) == [file.path, folder.path])
        // The file is where it was, once.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["disk image.vdi"])
    }
}
