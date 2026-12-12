import AppKit
import DiskCore
import DiskScan
import Observation

/// One scan and the map of it: focus, history, selection, progress (PLAN 2.4, 3.3). Never touches the tree; it asks
/// the store for snapshots.
@Observable public final class MapModel {
    /// Unlike `ObjectIdentifier`, never reused by a later map.
    let id = UUID()
    /// The scan's root path, as the tree's root name.
    let root: String
    /// What the user calls it: the volume's or folder's name.
    public let title: String
    let isVolume: Bool
    let store: TreeStore
    /// Known space and "What is this?" for this scan.
    let known: KnownModel
    @ObservationIgnored private var scanner: DiskScanner?
    @ObservationIgnored private let displayPaths = DisplayPaths()

    private(set) var figures: VolumeFigures?
    private(set) var snapshot: MapSnapshot?
    /// The focus's own flags, such as not read.
    private(set) var focusFlags: NodeFlags = .folder
    private(set) var focus: NodeID = 0
    private(set) var backStack: [NodeID] = []
    private(set) var forwardStack: [NodeID] = []
    var selection: Set<NodeID> = []
    /// Set by the collector when it takes this map.
    @ObservationIgnored weak var collector: Collector?
    /// The Duplicates view (DupesModel.swift), made when first shown.
    @ObservationIgnored private var dupesModel: DupesModel?
    var dupes: DupesModel {
        if let dupesModel { return dupesModel }
        let made = DupesModel(map: self)
        dupesModel = made
        return made
    }

    private(set) var scanning = false
    private(set) var stopped = false
    private(set) var entries = 0
    private(set) var found: UInt64 = 0
    let started = ContinuousClock.now
    /// Whole seconds, so the progress line changes once a second.
    private(set) var seconds = 0
    private(set) var notRead: [(path: String, reason: String)] = []
    private(set) var cloudBytes: UInt64 = 0
    /// Changes after the scan (Changes.swift).
    @ObservationIgnored var changes: Changes?
    @ObservationIgnored var isActive: () -> Bool = { NSApp.isActive }
    /// macOS dropped file system events: the map offers a rescan.
    var droppedChanges = false

    /// The pointer's slice; kept apart so that moving the pointer redraws only the hover card.
    let hover = Hover()
    @Observable final class Hover {
        var arc: Arc?
        var name = ""
        var point = CGPoint.zero
    }

    /// Set by the view; snapshots are laid out for this radius.
    @ObservationIgnored var radius: Double = 0 {
        didSet { if abs(oldValue - radius) >= 1 { refresh() } }
    }
    @ObservationIgnored private var request = 0

    init(store: TreeStore, root: String, title: String, isVolume: Bool, scanner: DiskScanner?) {
        self.store = store
        self.root = root
        self.title = title
        self.isVolume = isVolume
        self.scanner = scanner
        known = KnownModel(store: store, rootPath: KnownModel.rootPath(scanRoot: root))
        figures = Self.figures(root: root, isVolume: isVolume)
    }

    /// Starts reading `root` into a new store.
    convenience init(root: String, title: String, isVolume: Bool) throws(ScanError) {
        let store = TreeStore(rootName: root)
        let scanner = try DiskScanner(root: root, store: store,
                                      options: .init(workers: isVolume || Self.isInternal(root) ? DiskScanner.internalWorkers
                                                                                                : DiskScanner.externalWorkers))
        self.init(store: store, root: scanner.root, title: title, isVolume: isVolume, scanner: scanner)
        start(scanner)
    }

    private static func isInternal(_ path: String) -> Bool {
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeIsInternalKey]).volumeIsInternal) ?? true
    }

    /// For a folder, only capacity and free matter: the rest of the disk is "elsewhere".
    private static func figures(root: String, isVolume: Bool) -> VolumeFigures? {
        if isVolume { return Volumes.figures(at: root) }
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]
        guard let v = try? URL(fileURLWithPath: root).resourceValues(forKeys: keys),
              let capacity = v.volumeTotalCapacity, let available = v.volumeAvailableCapacity else { return nil }
        let c = UInt64(clamping: capacity), a = UInt64(clamping: available)
        return VolumeFigures(capacity: c, available: a, availableForImportantUsage: a, used: c - min(a, c))
    }

    // MARK: Scan

    private func start(_ scanner: DiskScanner) {
        scanning = true
        Task {
            let result = await scanner.run()
            await finish(result)
        }
        // Progressive display: at most ten snapshots a second, and only when the tree changed (PLAN 3.3).
        Task {
            while scanning {
                entries = await store.count - 1
                found = await store.info(0).allocated
                if await store.generation != snapshot?.generation { await load() }
                seconds = Int((ContinuousClock.now - started) / .seconds(1))
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func finish(_ result: DiskScanner.Result) async {
        let paths = await store.paths(result.notRead.map(\.id))
        notRead = zip(paths, result.notRead).map { (displayPaths.display($0), String(cString: strerror($1.error))) }
        cloudBytes = await store.cloudBytes()
        entries = result.entries
        found = result.allocated
        stopped = result.stopped
        seconds = Int((ContinuousClock.now - started) / .seconds(1))
        figures = Self.figures(root: root, isVolume: isVolume)
        scanning = false
        scanner = nil
        await load()
        watchChanges()
        await known.load()
    }

    public func stop() { scanner?.stop() }

    /// Stops the scan and the watching for changes; the map is going away.
    func close() {
        stop()
        dupesModel?.stop()
        changes?.stop()
        changes = nil
    }

    /// After the tree changed below the scan: new totals and figures, then a new snapshot.
    func treeChanged() async {
        await followReread()
        found = await store.info(0).allocated
        cloudBytes = await store.cloudBytes()
        figures = Self.figures(root: root, isVolume: isVolume)
        await load()
    }

    /// A re-read gives the folders below it new nodes: the focus moves to its folder's new node, or the nearest one
    /// still there, and history and selection drop nodes that are gone.
    private func followReread() async {
        if await store.info(focus).flags.contains(.removed) {
            var path = await store.path(focus)
            var id = await store.id(forPath: path)
            while id == nil, path.count > root.count {
                path = (path as NSString).deletingLastPathComponent
                id = await store.id(forPath: path)
            }
            focus = id ?? 0
            hover.arc = nil
        }
        var live: [NodeID] = []
        for id in backStack where await !store.info(id).flags.contains(.removed) { live.append(id) }
        backStack = live
        live = []
        for id in forwardStack where await !store.info(id).flags.contains(.removed) { live.append(id) }
        forwardStack = live
        var kept: Set<NodeID> = []
        for id in selection where await !store.info(id).flags.contains(.removed) { kept.insert(id) }
        selection = kept
        if known.loaded { await known.load() }
    }

    // MARK: Snapshots

    func refresh() { Task { await load() } }

    private func load() async {
        guard radius > 0 else { return }
        request += 1
        let mine = request, focus = focus
        let next = await store.snapshot(focus: focus, geometry: SunburstGeometry(radius: radius))
        let flags = await store.info(focus).flags
        // A later request or a change of focus wins.
        guard mine == request, focus == self.focus else { return }
        focusFlags = flags
        snapshot = next
    }

    // MARK: Navigation

    var canGoUp: Bool { focus != 0 }

    /// Makes a folder the centre.
    func open(_ id: NodeID) {
        guard id != focus else { return }
        backStack.append(focus)
        forwardStack.removeAll()
        go(to: id, select: [])
    }

    func up() {
        // The breadcrumb must be the current focus's, not one still on its way.
        guard let snapshot, snapshot.focus == focus, let parent = snapshot.breadcrumb.dropLast().last?.id else { return }
        let child = focus
        backStack.append(focus)
        forwardStack.removeAll()
        go(to: parent, select: [child])
    }

    func back() {
        guard let id = backStack.popLast() else { return }
        forwardStack.append(focus)
        go(to: id, select: [])
    }

    func forward() {
        guard let id = forwardStack.popLast() else { return }
        backStack.append(focus)
        go(to: id, select: [])
    }

    private func go(to id: NodeID, select: Set<NodeID>) {
        focus = id
        selection = select
        hover.arc = nil
        refresh()
    }

    /// Opens a folder, selects a file. Used by the list's double-click and Return.
    func activate(_ id: NodeID) {
        if canOpen(id) { open(id) } else { quickLook([id]) }
    }

    // MARK: Items

    /// What is known about a node from the current snapshot; nil when it is not in it.
    func flags(of id: NodeID) -> NodeFlags? {
        snapshot?.rows.first { $0.id == id }?.flags ?? snapshot?.arcs.first { $0.id == id && !$0.isSmallerItems }?.flags
    }

    /// Folders that were read. One in the cloud was never listed, so it has nothing to show.
    func canOpen(_ id: NodeID) -> Bool { flags(of: id).map { $0.isFolder && !$0.contains(.dataless) } ?? false }

    private func urls(_ ids: Set<NodeID>) async -> [URL] {
        await store.paths(ids.sorted()).map { URL(fileURLWithPath: $0) }
    }

    func displayName(_ crumb: Crumb) -> String { crumb.id == 0 ? title : crumb.name }

    /// Items for Quick Look: never anything in the cloud (PLAN 4.7).
    /// Fails closed: an item whose flags are not known is left out too.
    func canQuickLook(_ ids: Set<NodeID>) -> Bool { !quickLookable(ids).isEmpty }

    private func quickLookable(_ ids: Set<NodeID>) -> Set<NodeID> {
        ids.filter { flags(of: $0).map { !$0.contains(.dataless) } ?? false }
    }

    func quickLook(_ ids: Set<NodeID>) {
        let ids = quickLookable(ids)
        guard !ids.isEmpty else { NSSound.beep(); return }
        Task { QuickLook.shared.show(await urls(ids)) }
    }

    func reveal(_ ids: Set<NodeID>) {
        Task { NSWorkspace.shared.activateFileViewerSelecting(await urls(ids)) }
    }

    func copyPath(_ ids: Set<NodeID>) {
        Task {
            let paths = await store.paths(ids.sorted()).map(displayPaths.display)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(paths.joined(separator: "\n"), forType: .string)
        }
    }

    // MARK: Used by UIShots and the benches

    /// Waits for the scan, then for a snapshot of the current focus.
    public func settled() async {
        while scanning || snapshot?.focus != focus || radius == 0 { try? await Task.sleep(for: .milliseconds(20)) }
    }

    /// Goes into the focus's child with this name.
    public func openChild(named name: String) async {
        guard let row = snapshot?.rows.first(where: { $0.name == name }) else { return }
        open(row.id)
        await settled()
    }

    public func select(childNamed name: String) {
        selection = Set(snapshot?.rows.filter { $0.name == name }.map(\.id) ?? [])
    }
}
