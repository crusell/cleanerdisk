import AppKit
import DiskCore
import DiskScan
import Observation

/// What the user gathered to move to the Trash, the moves made, and Undo (PLAN 2.7, 5). Owned by `AppModel`, so the
/// undo history lasts the session; the items belong to one map and go when another scan starts.
@Observable final class Collector {
    struct Item: Identifiable, Equatable {
        var id: NodeID { trash.id }
        let trash: Trasher.Item
        let name: String
        let displayPath: String
        let flags: NodeFlags
        /// Caution notes from `Safety`; empty when it was simply allowed.
        let notes: [String]
    }

    /// Facts about a path on disk that `Safety` and `Trasher` need. Replaced in tests.
    struct Probe {
        var volume: Safety.Volume
        var device: UInt64
        var inode: UInt64
        var isRunningApp: Bool
    }

    struct Banner: Equatable {
        let text: String
        /// Display path and reason.
        let failed: [Trasher.Failure]
        let canUndo: Bool
    }

    private struct Batch {
        let map: UUID
        let moved: [Trasher.Moved]
    }

    private(set) var items: [Item] = []
    private(set) var moving = false
    /// Bytes this map has moved to the Trash, for the ledger caption.
    private(set) var trashedBytes: UInt64 = 0
    /// Why the last thing dropped or added was not collected.
    var notice: String?
    var banner: Banner?
    var confirming = false
    var expanded = false
    private var undoStack: [Batch] = []

    @ObservationIgnored private(set) weak var map: MapModel?
    @ObservationIgnored var context: HomeContext?
    @ObservationIgnored var probe: @MainActor (String) -> Probe? = Collector.probe
    @ObservationIgnored private let displayPaths = DisplayPaths()

    static let gone = "It is no longer there."
    static let unknown = "CleanerDisk does not know enough about this yet."
    static let notInMap = "This is not in the map."

    var total: UInt64 { items.reduce(0) { $0 + $1.trash.bytes } }
    var hasCaution: Bool { items.contains { !$0.notes.isEmpty } }
    var canUndo: Bool { !undoStack.isEmpty && !moving }

    /// A new map: what was collected from the last one goes, the undo history stays.
    func attach(_ map: MapModel?) {
        if self.map !== map {
            items = []
            notice = nil
            banner = nil
            confirming = false
            trashedBytes = 0
            context = nil
        }
        self.map = map
        map?.collector = self
    }

    // MARK: Collecting

    /// From the map or the list. Fails closed: an id the current snapshot does not show is refused. Known space's ids
    /// come from the store, not the snapshot, so they skip that check; `Safety` still applies to every one.
    func add(_ ids: some Sequence<NodeID>, fromKnownSpace: Bool = false) async {
        guard let map, !moving else { return }
        notice = nil
        for id in ids {
            if !fromKnownSpace, map.flags(of: id) == nil { notice = Self.unknown; continue }
            await add(id, map: map)
        }
        map.refresh()
    }

    /// A drop of file URLs: from the map, the list or Finder. Only items in this map can be collected.
    func add(urls: [URL]) async {
        guard let map, !moving else { return }
        notice = nil
        for url in urls {
            var path = url.standardizedFileURL.path
            // The startup disk is scanned through the Data volume, where Finder's paths live too.
            if Self.isWithin(map.root, Volumes.dataVolume), !Self.isWithin(path, Volumes.dataVolume) {
                path = Volumes.dataVolume + path
            }
            if let id = await map.store.id(forPath: path) {
                await add(id, map: map)
            } else {
                notice = "\(url.lastPathComponent): \(Self.notInMap)"
            }
        }
        map.refresh()
    }

    private func add(_ id: NodeID, map: MapModel) async {
        let store = map.store
        let path = await store.path(id)
        let info = await store.info(id)
        // Already here, inside a folder that is, or already in the Trash.
        if info.flags.contains(.removed) || items.contains(where: { Self.isWithin(path, $0.trash.path) }) { return }
        guard let probe = probe(path) else { notice = "\(info.name): \(Self.gone)"; return }
        let context = self.context ?? HomeContext.current()
        self.context = context
        let verdict = await store.safety(id, rootPath: rootPath(map), context: context, volume: probe.volume,
                                         isRunningApp: probe.isRunningApp)
        switch verdict {
        case .refused(KnownPlaces.holdsNeverOfferReason):
            // Claude's settings or memory are inside: collect what may go and leave those (PLAN 4.6).
            for child in info.children { await add(child, map: map) }
        case .refused(let reason):
            notice = "\(info.name): \(reason)"
        case .allowed, .caution:
            guard let trash = Trasher.Item(id: id, path: path, bytes: info.allocated, device: probe.device,
                                           inode: probe.inode, verdict: verdict) else { return }
            let notes: [String] = if case .caution(let notes) = verdict { notes } else { [] }
            // A folder swallows what was collected inside it.
            items.removeAll { Self.isWithin($0.trash.path, path) }
            items.append(Item(trash: trash, name: info.name, displayPath: displayPaths.display(path), flags: info.flags,
                              notes: notes))
            await store.setCollected([id], true)
        }
    }

    func takeOut(_ item: Item) {
        guard let map else { return }
        items.removeAll { $0.id == item.id }
        Task {
            await map.store.setCollected([item.id], false)
            map.refresh()
        }
    }

    // MARK: Moving

    func moveToTrash() async {
        guard let map, !items.isEmpty, !moving else { return }
        confirming = false
        moving = true
        let batch = items
        let result = await Trasher.move(batch.map(\.trash))
        moving = false
        items = []
        expanded = false
        let ids = result.moved.map(\.id)
        await map.store.setCollected(batch.map(\.id), false)
        await map.store.setRemoved(ids, true)
        map.selection.subtract(ids)
        await map.treeChanged()
        let bytes = result.moved.reduce(0) { $0 + $1.bytes }
        trashedBytes += bytes
        if !result.moved.isEmpty { undoStack.append(Batch(map: map.id, moved: result.moved)) }
        // Storage shared with clones stays used until every copy goes (PLAN 5).
        let shared = batch.contains { ids.contains($0.id) && $0.flags.contains(.mayShareBlocks) }
        banner = Banner(text: result.moved.isEmpty ? "Nothing was moved."
                            : "Moved \(shared ? "at least " : "")\(Format.bytes(bytes)) to the Trash. The space is free once the Trash is emptied.",
                        failed: display(result.failed), canUndo: !result.moved.isEmpty)
    }

    /// Moves the last batch back from the Trash (⌘Z).
    func undo() async {
        guard !moving, let batch = undoStack.popLast() else { return }
        moving = true
        let result = await Trasher.putBack(batch.moved)
        moving = false
        if let map, map.id == batch.map {
            await map.store.setRemoved(result.restored.map(\.id), false)
            trashedBytes -= min(trashedBytes, result.restored.reduce(0) { $0 + $1.bytes })
            await map.treeChanged()
        }
        let n = result.restored.count
        banner = Banner(text: n == 1 ? "Put back 1 item." : "Put back \(n) items.", failed: display(result.failed),
                        canUndo: false)
    }

    func showTrash() {
        if let trash = FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first {
            NSWorkspace.shared.open(trash)
        }
    }

    func reveal(_ item: Item) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.trash.path)])
    }

    /// Never for an item in the cloud (PLAN 4.7).
    func quickLook(_ item: Item) {
        guard !item.flags.contains(.dataless) else { NSSound.beep(); return }
        QuickLook.shared.show([URL(fileURLWithPath: item.trash.path)])
    }

    // MARK: Helpers

    private func display(_ failures: [Trasher.Failure]) -> [Trasher.Failure] {
        failures.map { Trasher.Failure(path: displayPaths.display($0.path), reason: $0.reason) }
    }

    /// The root as `Safety` sees it: "/" for the startup disk.
    private func rootPath(_ map: MapModel) -> String {
        map.root == Volumes.dataVolume ? "/" : displayPaths.display(map.root)
    }

    static func isWithin(_ path: String, _ base: String) -> Bool {
        path == base || path.hasPrefix(base.hasSuffix("/") ? base : base + "/")
    }

    /// Identity, volume and whether it is a running app, read from the disk now.
    static func probe(_ path: String) -> Probe? {
        guard let identity = Trasher.identity(path) else { return nil }
        var fs = statfs()
        guard statfs(path, &fs) == 0 else { return nil }
        let mount = withUnsafeBytes(of: fs.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let readOnly = fs.f_flags & UInt32(MNT_RDONLY) != 0
        let local = fs.f_flags & UInt32(MNT_LOCAL) != 0
        let url = URL(fileURLWithPath: path)
        let hasTrash = local || (try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask,
                                                              appropriateFor: url, create: false)) != nil
        let volume = Safety.Volume(root: mount == Volumes.dataVolume ? "/" : mount,
                                   isSealedSystem: mount == "/" && readOnly, hasTrash: hasTrash, isReadOnly: readOnly)
        let running = path.hasSuffix(".app") && NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.path == path }
        return Probe(volume: volume, device: identity.device, inode: identity.inode, isRunningApp: running)
    }
}

extension MapModel {
    /// A row's path without asking the store: the breadcrumb's names and the row's. For dragging rows out.
    func url(ofRow row: ListRow) -> URL {
        let crumbs = snapshot?.breadcrumb.map(\.name) ?? [root]
        let path = (crumbs + [row.name]).joined(separator: "/").replacingOccurrences(of: "//", with: "/")
        return URL(filePath: path, directoryHint: row.flags.isFolder ? .isDirectory : .notDirectory)
    }
}

// MARK: Used by UIShots

extension AppModel {
    /// Collects the focus's children with these names.
    public func collect(childrenNamed names: [String]) async {
        guard let rows = map?.snapshot?.rows else { return }
        await collector.add(names.compactMap { name in rows.first { $0.name == name }?.id })
    }

    public func setCollector(expanded: Bool, confirming: Bool) {
        collector.expanded = expanded
        collector.confirming = confirming
    }

    public func moveCollectedToTrash() async { await collector.moveToTrash() }
    public func undoMoveToTrash() async { await collector.undo() }
}
