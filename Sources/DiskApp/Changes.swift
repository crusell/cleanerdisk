import AppKit
import SwiftUI
import CoreServices
import DiskCore
import DiskScan

/// Changes after the scan (PLAN 4.2): one folder-level FSEvents stream on the scan's root. Changed folders collect
/// here; the map re-reads them while the app is active and no scan runs. Stopped when the map closes.
final class Changes {
    private var stream: FSEventStreamRef?
    /// Changed folders, as absolute paths.
    private(set) var pending: Set<String> = []
    /// macOS dropped events, so the tree may be wrong in ways nobody knows: offer a rescan.
    private(set) var dropped = false
    /// A re-read is running; the next one waits for it, so two never edit the tree at once.
    var busy = false
    private let onChange: () -> Void

    init(root: String, latency: Double = 2, onChange: @escaping () -> Void) {
        self.onChange = onChange
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            let changes = Unmanaged<Changes>.fromOpaque(info!).takeUnretainedValue()
            let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as! [String]
            let flags = Array(UnsafeBufferPointer(start: flags, count: count))
            MainActor.assumeIsolated { changes.received(paths, flags) }
        }
        guard let stream = FSEventStreamCreate(nil, callback, &context, [root] as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
                                               FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes)) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    isolated deinit { stop() }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func received(_ paths: [String], _ flags: [FSEventStreamEventFlags]) {
        guard stream != nil else { return }
        for (path, flag) in zip(paths, flags) {
            if flag & FSEventStreamEventFlags(kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped) != 0 {
                dropped = true
            }
            pending.insert(path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path)
        }
        onChange()
    }

    /// The changed folders so far, emptying the set.
    func take() -> Set<String> {
        defer { pending = [] }
        return pending
    }
}

extension MapModel {
    /// Starts watching once a scan has finished. Not for a stopped scan: its tree was never whole.
    func watchChanges() {
        guard !stopped, changes == nil else { return }
        changes = Changes(root: root) { [weak self] in Task { await self?.applyChanges() } }
    }

    /// Re-reads the folders that changed, when the app is active and no scan runs. Also called on activation.
    func applyChanges() async {
        guard let changes, !changes.busy, !scanning, isActive() else { return }
        changes.busy = true
        defer { changes.busy = false }
        if changes.dropped { droppedChanges = true }
        while case let paths = changes.take(), !paths.isEmpty { await reread(folders: paths) }
    }

    /// Reads folders again, with everything below them, and puts the new reading in the tree. A folder that is gone
    /// is handled by reading its parent. Used for changes, and right after a move to the Trash (PLAN 4.2).
    public func reread(folders: some Collection<String>) async {
        // Outermost first, so a folder inside one already read again is skipped.
        var done: [String] = []
        for path in folders.sorted() where !done.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
            guard let (id, folder) = await nearestNode(path) else { continue }
            if done.contains(where: { folder == $0 || folder.hasPrefix($0 + "/") }) { continue }
            done.append(folder)
            let store = TreeStore(rootName: folder)
            guard let scanner = try? DiskScanner(root: folder, store: store, options: .init(workers: DiskScanner.externalWorkers))
            else { continue }
            let result = await scanner.run()
            await self.store.replaceChildren(of: id, with: await store.batches(),
                                             notRead: result.notRead.contains { $0.id == 0 })
        }
        await treeChanged()
    }

    /// The deepest folder in the tree that holds `path`, with its absolute path.
    private func nearestNode(_ path: String) async -> (NodeID, String)? {
        var relative: Substring
        if path == root { relative = "" }
        else if path.hasPrefix(root.hasSuffix("/") ? root : root + "/") { relative = path.dropFirst(root.count) }
        // Events for the Data volume can come by the short path (PLAN 4.1); verify by hand.
        else if root == "/System/Volumes/Data", path.hasPrefix("/") { relative = Substring(path) }
        else { return nil }
        while true {
            let trimmed = relative.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let absolute = trimmed.isEmpty ? root : (root as NSString).appendingPathComponent(trimmed)
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: absolute, isDirectory: &isFolder), isFolder.boolValue,
               let id = await store.node(atRelativePath: trimmed), await store.info(id).flags.isFolder {
                return (id, absolute)
            }
            if trimmed.isEmpty { return nil }
            relative = Substring((trimmed as NSString).deletingLastPathComponent)
        }
    }
}

/// macOS dropped file system events, so the map may be out of date (PLAN 4.2).
struct ChangesBanner: View {
    let app: AppModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
            Text("Some changes on the disk were missed, so the map may be out of date.").font(.callout)
            Spacer()
            Button("Rescan") { app.rescan() }
        }
    }
}
