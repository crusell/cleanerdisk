import AppKit
import DiskDupes

/// Used by UIShots (docs/phases/6): the Duplicates view in set states, with a fake Photos library so the real one is
/// never touched.
public enum DupesShots {
    /// A Photos library made of the photo files in `folder`. Every fourth photo is a favourite; the first two are only
    /// in iCloud.
    public static func useFakeLibrary(folder: String, denied: Bool) {
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
            .filter { $0.hasSuffix(".jpg") || $0.hasSuffix(".heic") }.sorted()
        var assets: [LibraryAsset] = []
        var paths: [String: String] = [:]
        for (i, name) in files.enumerated() {
            let id = "shot-\(i)"
            paths[id] = folder + "/" + name
            let size = CGImageSourceCreateWithURL(URL(fileURLWithPath: folder + "/" + name) as CFURL, nil)
                .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }
            assets.append(LibraryAsset(id: id, pixelWidth: size?[kCGImagePropertyPixelWidth] as? Int ?? 0,
                                       pixelHeight: size?[kCGImagePropertyPixelHeight] as? Int ?? 0,
                                       created: Date(timeIntervalSince1970: 1_714_557_600 + Double(i) * 20),
                                       isFavourite: i % 4 == 3))
        }
        let library = FakePhotoLibrary(status: denied ? .denied : .granted, assets: assets, paths: paths,
                                       iCloudOnly: ["shot-0", "shot-1"])
        SimilarModel.makeLibrary = { library }
    }

    public enum Source { case library, folders }

    /// Opens the Duplicates view's Exact tab, runs the search and opens the first two groups.
    public static func exact(_ map: MapModel) async {
        let dupes = map.dupes
        dupes.tab = .exact
        await dupes.loadScope()
        guard let scope = dupes.exactScope() else { return }
        dupes.exact.start(scope)
        await dupes.exact.finished()
        dupes.exact.expanded = Set(dupes.exact.groups.prefix(2).map(\.id))
    }

    /// Opens the Similar tab on a source; runs the search unless the library is denied.
    public static func similar(_ map: MapModel, source: Source) async {
        let dupes = map.dupes
        dupes.tab = .similar
        await dupes.loadScope()
        let similar = dupes.similar
        similar.opened()
        await similar.select(source == .library ? .library : .folders)
        guard similar.access == .granted || source == .folders, let scope = dupes.exactScope() else { return }
        similar.start(scope: scope)
        await similar.finished()
    }

    /// The side-by-side compare of the first group's keeper and its second photo.
    public static func compare(_ map: MapModel, open: Bool) {
        let similar = map.dupes.similar
        similar.comparing = open ? similar.groups.first.map { .init(group: $0.id, member: 1) } : nil
    }
}

private final class FakePhotoLibrary: PhotoLibrary, @unchecked Sendable {
    let status: PhotoAccess
    let list: [LibraryAsset]
    let paths: [String: String]
    let iCloudOnly: Set<String>

    init(status: PhotoAccess, assets: [LibraryAsset], paths: [String: String], iCloudOnly: Set<String>) {
        self.status = status
        list = assets
        self.paths = paths
        self.iCloudOnly = iCloudOnly
    }

    func access() -> PhotoAccess { status }
    func requestAccess() async -> PhotoAccess { status }
    func assets() async -> [LibraryAsset] { list }
    func preview(_ id: String, side: Int) async -> CGImage? {
        iCloudOnly.contains(id) ? nil : paths[id].flatMap { LocalFile.thumbnail($0, side: side) }
    }
    func moveToRecentlyDeleted(_ ids: [String]) async throws {}
}
