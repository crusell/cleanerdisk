import DiskCore
import DiskDupes
import DiskScan
import Foundation

/// `--bench-dupes [<folder>] [--min <bytes>] [--partial]`: scans the folder (default the `dupes-4g` fixture), then
/// times the exact pipeline (PLAN 7). `--bench-photos <folder>`: times similar photos on a photo fixture, made there if
/// missing. Each prints one JSON line and exits.
enum DupesBenchFlags {
    static let fixtures = NSHomeDirectory() + "/Library/Caches/CleanerDiskFixtures"

    static func run(_ arguments: [String]) {
        func after(_ flag: String) -> String? {
            guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count, !arguments[i + 1].hasPrefix("--") else {
                return nil
            }
            return arguments[i + 1]
        }
        if arguments.contains("--bench-dupes") {
            let folder = after("--bench-dupes") ?? fixtures + "/dupes-4g"
            let minSize = after("--min").flatMap(UInt64.init) ?? 1_000_000
            let partial = arguments.contains("--partial")
            Task.detached(priority: .utility) {
                let store = TreeStore(rootName: folder)
                guard let scanner = try? DiskScanner(root: folder, store: store) else { finish("{\"bench\":\"dupes\",\"error\":\"no folder\"}") }
                _ = await scanner.run()
                finish(await DupesBench.run(store: store, minSize: minSize, partialOnly: partial))
            }
            dispatchMain()
        }
        if let folder = after("--bench-photos") {
            Task.detached(priority: .utility) {
                do {
                    var result = try await PhotoBench.run(folder: folder)
                    result["bench"] = "photos"
                    let data = try JSONSerialization.data(withJSONObject: result, options: .sortedKeys)
                    finish(String(decoding: data, as: UTF8.self))
                } catch {
                    finish("{\"bench\":\"photos\",\"error\":\"\(error.localizedDescription)\"}")
                }
            }
            dispatchMain()
        }
    }

    nonisolated private static func finish(_ line: String) -> Never {
        print(line)
        exit(0)
    }
}
