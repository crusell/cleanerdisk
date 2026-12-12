import AppKit
import CryptoKit
import DiskCore
import DiskDupes
import DiskScan
import ImageIO
import Observation

/// Where a duplicate search looks: a folder of the scan.
struct DupeScope: Equatable {
    var root: NodeID
    /// "your home folder" or the folder's name.
    var title: String
}

/// The Duplicates view for one scan (PLAN 2.6): Exact copies and Similar photos.
@Observable final class DupesModel {
    enum Tab: String, CaseIterable, Identifiable {
        case exact = "Exact copies", similar = "Similar photos"
        var id: Self { self }
    }

    var tab: Tab = .exact
    private(set) var scope: DupeScope?
    let exact: ExactModel
    let similar: SimilarModel
    @ObservationIgnored unowned let map: MapModel
    @ObservationIgnored let home: String

    init(map: MapModel, home: String = NSHomeDirectory()) {
        self.map = map
        self.home = home
        exact = ExactModel(store: map.store, width: Self.isInternal(map.root) ? 4 : 2)
        similar = SimilarModel(store: map.store)
    }

    private static func isInternal(_ path: String) -> Bool {
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeIsInternalKey]).volumeIsInternal) ?? true
    }

    /// The scan root's display path: "/" for the startup disk.
    var rootPath: String { map.known.rootPath }

    /// The scanned root limited to the home folder if it holds it (PLAN 2.6).
    func loadScope() async {
        guard scope == nil else { return }
        let holdsHome = rootPath == "/" || home == rootPath || home.hasPrefix(rootPath + "/")
        let found = holdsHome ? await scope(for: home) : nil
        scope = found ?? DupeScope(root: 0, title: map.title)
    }

    /// The scope for a folder of the scan, or nil when it is not in it.
    func scope(for path: String) async -> DupeScope? {
        let id: NodeID?
        if path == rootPath {
            id = 0
        } else if rootPath == "/" || path.hasPrefix(rootPath + "/") {
            id = await map.store.node(atRelativePath: String(path.dropFirst(rootPath == "/" ? 1 : rootPath.count + 1)))
        } else {
            id = nil
        }
        guard let id else { return nil }
        let title = path == home ? "your home folder" : id == 0 ? map.title : (path as NSString).lastPathComponent
        return DupeScope(root: id, title: title)
    }

    /// "Change…": a folder inside the scan.
    func chooseScope() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Look Here"
        panel.directoryURL = URL(fileURLWithPath: rootPath)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            if let found = await scope(for: url.path) {
                stop()
                scope = found
            } else {
                NSSound.beep()
            }
        }
    }

    func exactScope() -> ExactScope? {
        scope.map { ExactScope(root: $0.root, minSize: exact.minSize, home: home) }
    }

    /// The map is going away, or ⌘. was pressed.
    func stop() {
        exact.stop()
        similar.stop()
    }

    var isSearching: Bool { exact.state == .running || similar.isRunning }

    /// Adds files to the collector by path; it applies `Safety` (PLAN 5). Nil when there is no collector.
    var canCollect: Bool { map.collector != nil }

    func collect(_ paths: [String]) async {
        guard let collector = map.collector, !paths.isEmpty else { return }
        await collector.add(urls: paths.map { URL(fileURLWithPath: $0) })
    }

    /// The home folder as "~".
    func shortPath(_ path: String) -> String {
        let display = DisplayPaths().display(path)
        return display.hasPrefix(home + "/") ? "~" + display.dropFirst(home.count) : display
    }
}

/// Files on this Mac, never in the cloud (PLAN 4.7).
nonisolated enum LocalFile {
    static func isLocal(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG && info.st_flags & UInt32(SF_DATALESS) == 0
    }

    static func thumbnail(_ path: String, side: Int) -> CGImage? {
        guard isLocal(path), let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// Runs work at utility QoS off the main actor (PLAN 4.9); cancelling the caller cancels it.
func utility<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
    let task = Task.detached(priority: .utility, operation: work)
    return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
}

// MARK: Exact copies

/// The Exact copies tab (PLAN 2.6, 4.3): groups stream in, largest saving first.
@Observable final class ExactModel {
    enum State: Equatable { case idle, running, done, stopped }

    struct Group: Identifiable {
        let id: Int
        let group: DupeGroup
        /// Index of the copy to keep; the engine's suggestion is 0.
        var keeper = 0
        var frees: UInt64 { group.frees(keeping: keeper) }
        var others: [DupeCopy] { group.copies.enumerated().filter { $0.offset != keeper }.map(\.element) }

        var reason: String {
            if keeper != 0 { return "Kept because you chose it" }
            switch group.keptBecause {
            case .oldest: return "Kept because it is the oldest copy"
            case .shortestPath: return "Kept because it has the shortest path"
            case .firstByName: return "Kept because its path sorts first"
            }
        }
    }

    static let sizes: [(title: String, bytes: UInt64)] = [("100 KB", 100_000), ("1 MB", 1_000_000), ("10 MB", 10_000_000),
                                                         ("100 MB", 100_000_000)]
    /// One finder per disk kind for the whole session, so hashes are kept (docs/phases/6-engine.md).
    private static var finders: [Int: ExactDupes] = [:]

    let store: TreeStore
    let width: Int
    var minSize: UInt64 = 1_000_000
    private(set) var state = State.idle
    /// Largest saving first.
    private(set) var groups: [Group] = []
    /// Groups opened in the list.
    var expanded: Set<Int> = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var nextID = 0

    init(store: TreeStore, width: Int) {
        self.store = store
        self.width = width
    }

    var frees: UInt64 { groups.reduce(0) { $0 + $1.frees } }
    var otherCount: Int { groups.reduce(0) { $0 + $1.group.copies.count - 1 } }

    func start(_ scope: ExactScope) {
        stop()
        groups = []
        expanded = []
        state = .running
        let finder = Self.finders[width] ?? ExactDupes(width: width)
        Self.finders[width] = finder
        let store = store
        task = Task {
            for await group in finder.find(in: store, scope: scope) {
                guard !Task.isCancelled else { return }
                insert(group)
            }
            if !Task.isCancelled { state = .done }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        if state == .running { state = .stopped }
    }

    /// Waits for the search (tests).
    func finished() async { await task?.value }

    private func insert(_ group: DupeGroup) {
        let item = Group(id: nextID, group: group)
        nextID += 1
        let frees = item.frees
        let at = groups.partitioningIndex { $0.group.frees() < frees }
        groups.insert(item, at: at)
    }

    func keep(_ copy: Int, in id: Int) {
        guard let i = groups.firstIndex(where: { $0.id == id }) else { return }
        groups[i].keeper = copy
    }
}

extension Array {
    /// The first index whose element satisfies `belongsAfter`, for a sorted insert.
    func partitioningIndex(_ belongsAfter: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let mid = (low + high) / 2
            if belongsAfter(self[mid]) { high = mid } else { low = mid + 1 }
        }
        return low
    }
}

// MARK: Similar photos

/// The Similar photos tab (PLAN 2.6, 4.4, 4.10): from folders of the scan or from the Photos library.
@Observable final class SimilarModel {
    enum Source: String, CaseIterable, Identifiable {
        case library = "Photos library", folders = "Folders"
        var id: Self { self }
    }

    enum State: Equatable { case idle, listing, reading(done: Int, total: Int), done, stopped }

    struct Member: Identifiable {
        let photo: Photo
        /// Folders: the file's node.
        var node: NodeID?
        /// Photos library: the asset.
        var asset: LibraryAsset?
        var id: String { photo.path }

        /// Favourites and photos in shared albums are never picked for removal (PLAN 4.10).
        var removable: Bool { asset.map { !$0.isFavourite && !$0.inSharedAlbum } ?? true }
        var alwaysKept: String? {
            guard let asset else { return nil }
            return asset.isFavourite ? "Favourite, always kept" : asset.inSharedAlbum ? "In a shared album, always kept" : nil
        }
    }

    struct Group: Identifiable {
        let id: Int
        var members: [Member]
        var reason: String
        var keeper = 0
        var chosen = false
        var others: [Member] { members.enumerated().filter { $0.offset != keeper && $0.element.removable }.map(\.element) }
        var frees: UInt64 { others.reduce(0) { $0 + $1.photo.size } }
        var keeperReason: String { chosen ? "Kept because you chose it" : reason }
    }

    /// What one source has read, kept for the session so Match regroups without reading again.
    struct Analysed {
        var photos: [Photo]
        var nodes: [String: NodeID] = [:]
        var assets: [String: LibraryAsset] = [:]
        var digests: [String: SHA256Digest] = [:]
        /// Burst frames, as indices into `photos`.
        var bursts: [[Int]] = []
    }

    /// Replaced by tests and UIShots with a fake, so the real library is never touched there.
    static var makeLibrary: () -> PhotoLibrary = { PhotoKitLibrary() }

    let store: TreeStore
    /// Nil until the tab is first opened.
    private(set) var source: Source?
    private(set) var match = Match.balanced
    private(set) var state = State.idle
    private(set) var groups: [Group] = []
    private(set) var access = PhotoAccess.notDetermined
    /// Photos with no local preview, not compared (PLAN 4.10).
    private(set) var iCloudOnly = 0
    private(set) var failure: String?
    /// The side-by-side compare sheet: a group and the member shown beside its keeper.
    var comparing: Compare?
    struct Compare: Identifiable, Equatable {
        let group: Int
        let member: Int
        var id: String { "\(group) \(member)" }
    }
    @ObservationIgnored private var cache: [Source: Analysed] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var regrouping = 0
    @ObservationIgnored private var thumbnails: [String: NSImage] = [:]
    @ObservationIgnored private var libraryInstance: PhotoLibrary?

    init(store: TreeStore) { self.store = store }

    /// Made on first use, so PhotoKit is not touched unless the tab is used.
    var library: PhotoLibrary {
        if let libraryInstance { return libraryInstance }
        let made = Self.makeLibrary()
        libraryInstance = made
        return made
    }

    var isRunning: Bool {
        switch state {
        case .listing, .reading: true
        default: false
        }
    }

    /// First open of the tab: the Photos library when access is already granted, else folders. Never asks.
    func opened() {
        guard source == nil else { return }
        access = library.access()
        source = access == .granted ? .library : .folders
    }

    /// Opening the Photos source is the only time access is asked for (PLAN 4.10).
    func select(_ source: Source) async {
        guard source != self.source else { return }
        stop()
        self.source = source
        failure = nil
        groups = []
        state = cache[source] == nil ? .idle : .done
        if source == .library {
            access = library.access()
            if access == .notDetermined { access = await library.requestAccess() }
        }
        await regroup()
    }

    func change(match: Match) async {
        self.match = match
        await regroup()
    }

    func start(scope: ExactScope) {
        guard let source else { return }
        stop()
        groups = []
        failure = nil
        state = .listing
        let store = store, library = library
        task = Task {
            do {
                let analysed: Analysed
                switch source {
                case .folders:
                    let entries = await SimilarPhotos.files(in: store, scope: scope)
                    state = .reading(done: 0, total: entries.count)
                    let files = entries.map(\.file)
                    let photos = try await utility {
                        try await SimilarPhotos.analyse(files) { done in Task { @MainActor in self.progress(done) } }
                    }
                    let digests = try await utility { PhotoCopies.digests(photos) }
                    try Task.checkCancellation()
                    analysed = Analysed(photos: photos, nodes: Dictionary(entries.map { ($0.file.path, $0.id) },
                                                                          uniquingKeysWith: { a, _ in a }), digests: digests)
                case .library:
                    guard access == .granted else { state = .idle; return }
                    let assets = await library.assets()
                    state = .reading(done: 0, total: assets.count)
                    let read = try await utility {
                        try await Self.analyse(library, assets) { done in Task { @MainActor in self.progress(done) } }
                    }
                    iCloudOnly = read.iCloudOnly
                    analysed = Self.analysed(read.photos, assets: assets)
                }
                try Task.checkCancellation()
                cache[source] = analysed
                await regroup()
                state = .done
            } catch {
                if !(error is CancellationError) { failure = error.localizedDescription }
            }
        }
    }

    private func progress(_ done: Int) {
        if case .reading(let old, let total) = state, done > old { state = .reading(done: done, total: total) }
    }

    func stop() {
        task?.cancel()
        task = nil
        if isRunning { state = .stopped }
    }

    /// Waits for the search (tests).
    func finished() async { await task?.value }

    // MARK: Photos library

    enum Outcome: Sendable { case photo(Photo), iCloudOnly, unreadable }

    /// Feature prints from local previews of about 448 px, `activeProcessorCount - 2` at a time.
    nonisolated static func analyse(_ library: PhotoLibrary, _ assets: [LibraryAsset],
                                    progress: @escaping @Sendable (Int) -> Void) async throws -> (photos: [Photo], iCloudOnly: Int) {
        let width = max(2, ProcessInfo.processInfo.activeProcessorCount - 2)
        return try await withThrowingTaskGroup(of: Outcome.self) { group in
            var next = 0, done = 0, iCloudOnly = 0
            var photos: [Photo] = []
            func add() {
                let asset = assets[next]
                next += 1
                group.addTask(priority: .utility) {
                    try Task.checkCancellation()
                    guard let image = await library.preview(asset.id, side: 448) else { return .iCloudOnly }
                    let photo = try? await SimilarPhotos.photo(from: image, id: asset.id, pixelWidth: asset.pixelWidth,
                                                               pixelHeight: asset.pixelHeight, captureDate: asset.created)
                    return photo.map(Outcome.photo) ?? .unreadable
                }
            }
            while next < min(width, assets.count) { add() }
            while let outcome = try await group.next() {
                try Task.checkCancellation()
                switch outcome {
                case .photo(let photo): photos.append(photo)
                case .iCloudOnly: iCloudOnly += 1
                case .unreadable: break
                }
                done += 1
                progress(done)
                if next < assets.count { add() }
            }
            return (photos, iCloudOnly)
        }
    }

    static func analysed(_ photos: [Photo], assets: [LibraryAsset]) -> Analysed {
        let byID = Dictionary(assets.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var bursts: [String: [Int]] = [:]
        for (i, photo) in photos.enumerated() {
            if let burst = byID[photo.path]?.burst { bursts[burst, default: []].append(i) }
        }
        return Analysed(photos: photos, assets: byID, bursts: bursts.values.filter { $0.count > 1 })
    }

    /// The sentence before the macOS confirmation. Whether iCloud Photos is on cannot be asked; a photo only in iCloud
    /// proves it.
    var iCloudNote: String {
        iCloudOnly > 0 ? "This also removes them from your other devices."
            : "If iCloud Photos is on, this also removes them from your other devices."
    }

    /// "Move the others to Recently Deleted": macOS confirms; afterwards they leave the groups.
    func moveToRecentlyDeleted(_ group: Group) async {
        let ids = group.others.map(\.id)
        guard !ids.isEmpty else { return }
        do {
            try await library.moveToRecentlyDeleted(ids)
        } catch {
            return  // cancelled in the macOS confirmation, or refused: nothing changed
        }
        let gone = Set(ids)
        if let analysed = cache[.library] {
            cache[.library] = Self.analysed(analysed.photos.filter { !gone.contains($0.path) },
                                            assets: analysed.assets.values.filter { !gone.contains($0.id) })
        }
        await regroup()
    }

    // MARK: Groups

    func regroup() async {
        guard let source, let analysed = cache[source] else { return }
        regrouping += 1
        let mine = regrouping, match = match
        guard let raw = try? await utility({ SimilarPhotos.group(analysed.photos, match: match, together: analysed.bursts) }),
              mine == regrouping, source == self.source else { return }
        groups = Self.groups(raw, analysed: analysed)
    }

    /// Exact copies left out (the Exact tab lists them), the keeper rule stated, favourites kept first in the library.
    static func groups(_ raw: [PhotoGroup], analysed: Analysed) -> [Group] {
        let library = !analysed.assets.isEmpty
        var result = PhotoCopies.droppingExactCopies(raw, digests: analysed.digests).enumerated().map { i, group in
            var members = group.photos.map { Member(photo: $0, node: analysed.nodes[$0.path], asset: analysed.assets[$0.path]) }
            var reason = text(group.keeperReason, library: library)
            // PLAN 4.10: a favourite first, then most pixels, then oldest.
            if members[0].asset?.isFavourite == true {
                reason = "Kept because it is a favourite"
            } else if let best = members.indices.filter({ members[$0].asset?.isFavourite == true }).min(by: {
                   let (a, b) = (members[$0].photo, members[$1].photo)
                   return a.pixels != b.pixels ? a.pixels > b.pixels : a.captureDate < b.captureDate
               }) {
                members.insert(members.remove(at: best), at: 0)
                reason = "Kept because it is a favourite"
            }
            return Group(id: i, members: members, reason: reason)
        }
        if library { result.sort { $0.members.count > $1.members.count } }
        return result
    }

    static func text(_ reason: PhotoGroup.KeeperReason, library: Bool) -> String {
        switch reason {
        case .mostPixels: "Kept because it has the most pixels"
        case .largestFile: library ? "Kept because it is listed first" : "Kept because it is the largest file"
        case .earliestCapture: "Kept because it was taken first"
        case .shortestPath: library ? "Kept because it is listed first" : "Kept because it has the shortest path"
        }
    }

    func keep(_ member: Int, in id: Int) {
        guard let i = groups.firstIndex(where: { $0.id == id }) else { return }
        groups[i].keeper = member
        groups[i].chosen = member != 0
    }

    // MARK: Thumbnails

    /// Made off the main thread and kept for the session. Never for a file in the cloud.
    func thumbnail(_ member: Member, side: Int) async -> NSImage? {
        let key = "\(side) \(member.id)"
        if let image = thumbnails[key] { return image }
        let image: CGImage?
        if member.asset != nil {
            let library = library
            image = try? await utility { await library.preview(member.id, side: side) }
        } else {
            let path = member.id
            image = try? await utility { LocalFile.thumbnail(path, side: side) }
        }
        guard let image else { return nil }
        let result = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        thumbnails[key] = result
        return result
    }
}
