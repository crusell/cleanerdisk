import CoreGraphics
import CryptoKit
import DiskCore
import DiskDupes
import Foundation
import Synchronization
import Testing
@testable import DiskApp

/// Fixtures live under ~/Library/Caches/CleanerDiskFixtures, never in the real home's own folders.
private func fixtureFolder(_ name: String) throws -> URL {
    let url = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Caches/CleanerDiskFixtures/dupes-ui-tests/" + name)
    try? FileManager.default.removeItem(at: url)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func bytes(_ count: Int, seed: UInt8) -> Data { Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31) &+ seed }) }

private func scanned(_ folder: URL) async throws -> MapModel {
    let map = try MapModel(root: folder.path, title: folder.lastPathComponent, isVolume: false)
    map.radius = 300
    await map.settled()
    return map
}

/// A Photos library in memory: previews come from fixture files; ids in `iCloudOnly` have none.
private final class FakeLibrary: PhotoLibrary, @unchecked Sendable {
    let lock = NSLock()
    var status: PhotoAccess
    var requests = 0
    var list: [LibraryAsset]
    var files: [String: String]
    var iCloudOnly: Set<String>
    var deleted: [[String]] = []

    init(status: PhotoAccess = .granted, assets: [LibraryAsset] = [], files: [String: String] = [:], iCloudOnly: Set<String> = []) {
        self.status = status
        list = assets
        self.files = files
        self.iCloudOnly = iCloudOnly
    }

    func access() -> PhotoAccess { lock.withLock { status } }
    func requestAccess() async -> PhotoAccess {
        lock.withLock {
            requests += 1
            status = .granted
            return status
        }
    }
    func assets() async -> [LibraryAsset] { lock.withLock { list } }
    func preview(_ id: String, side: Int) async -> CGImage? {
        guard let path = lock.withLock({ iCloudOnly.contains(id) ? nil : files[id] }) else { return nil }
        return LocalFile.thumbnail(path, side: side)
    }
    func moveToRecentlyDeleted(_ ids: [String]) async throws { lock.withLock { deleted.append(ids) } }
}

private func photo(_ path: String, pixels: Int = 100, size: UInt64 = 1000, date: TimeInterval = 0) -> Photo {
    Photo(path: path, size: size, pixelWidth: pixels, pixelHeight: pixels, captureDate: Date(timeIntervalSince1970: date),
          hash: 0, print: QuantisedPrint([0, 0]))
}

@MainActor @Suite(.serialized) struct DupesModelTests {
    // MARK: Exact copies

    @Test func exactGroupsStreamLargestSavingFirstAndCollectTheOthers() async throws {
        let folder = try fixtureFolder("exact")
        for (name, seed, kb) in [("a1", 1, 1200), ("a2", 1, 1200), ("b1", 2, 3000), ("b2", 2, 3000), ("b3", 2, 3000),
                                 ("c", 3, 2000), ("small1", 4, 50), ("small2", 4, 50)] {
            try bytes(kb * 1000, seed: UInt8(seed)).write(to: folder.appendingPathComponent(name + ".dat"))
        }
        let map = try await scanned(folder)
        let dupes = map.dupes
        await dupes.loadScope()
        #expect(dupes.scope == DupeScope(root: 0, title: "exact"))
        dupes.exact.start(try #require(dupes.exactScope()))
        #expect(dupes.exact.state == .running)
        #expect(dupes.isSearching)
        await dupes.exact.finished()
        #expect(dupes.exact.state == .done)
        let groups = dupes.exact.groups
        #expect(groups.count == 2)  // the 50 KB pair is under 1 MB
        #expect(groups.map { $0.group.copies.count } == [3, 2])
        #expect(groups.map(\.frees) == groups.map(\.frees).sorted(by: >))
        #expect(groups[0].reason.hasPrefix("Kept because"))

        dupes.exact.keep(1, in: groups[1].id)
        #expect(dupes.exact.groups[1].reason == "Kept because you chose it")
        #expect(dupes.exact.groups[1].others.map(\.path) == [groups[1].group.copies[0].path])

        // No collector: nothing happens. With one: the others go in, never the keeper.
        await dupes.collect(groups[0].others.map(\.path))
        let collector = Collector()
        collector.attach(map)
        #expect(dupes.canCollect)
        await dupes.collect(dupes.exact.groups.flatMap { $0.others.map(\.path) })
        #expect(collector.items.count == 3)
        #expect(!collector.items.contains { $0.trash.path == groups[0].group.copies[0].path })
    }

    @Test func stopEndsTheExactSearch() async throws {
        let folder = try fixtureFolder("exact-stop")
        for i in 0..<20 {
            let data = Data(repeating: UInt8(i), count: 1_100_000 + i * 4096)
            try data.write(to: folder.appendingPathComponent("a\(i).dat"))
            try data.write(to: folder.appendingPathComponent("b\(i).dat"))
        }
        let map = try await scanned(folder)
        let dupes = map.dupes
        await dupes.loadScope()
        dupes.exact.start(try #require(dupes.exactScope()))
        dupes.stop()
        #expect(dupes.exact.state == .stopped)
        #expect(!dupes.isSearching)
        let count = dupes.exact.groups.count
        try await Task.sleep(for: .milliseconds(300))
        #expect(dupes.exact.groups.count == count)
        #expect(count < 20)
    }

    // MARK: Similar photos from folders

    @Test func similarFoldersDropExactCopiesAndRegroupFromCachedPrints() async throws {
        let folder = try fixtureFolder("similar")
        try PhotoFixture.make(in: folder.path, scenes: 3, secondShots: 0, unrelated: 2, width: 900)
        let fm = FileManager.default
        // An unrelated photo and its exact copy: a group of copies only, which belongs in the Exact tab.
        let unrelated = "p0004-original.jpg"
        try fm.copyItem(atPath: folder.path + "/" + unrelated, toPath: folder.path + "/copy of " + unrelated)
        // An exact copy of a scene's original: the group stays, without the copy.
        let original = "p0000-original.jpg"
        try fm.copyItem(atPath: folder.path + "/" + original, toPath: folder.path + "/copy of " + original)

        let map = try await scanned(folder)
        let dupes = map.dupes
        await dupes.loadScope()
        SimilarModel.makeLibrary = { FakeLibrary(status: .denied) }
        let similar = dupes.similar
        similar.opened()
        #expect(similar.source == .folders)
        similar.start(scope: try #require(dupes.exactScope()))
        await similar.finished()
        #expect(similar.state == .done)
        let balanced = similar.groups
        #expect(!balanced.isEmpty)
        for group in balanced {
            let paths = group.members.map { ($0.id as NSString).lastPathComponent }
            #expect(!(paths.contains(unrelated) && paths.contains("copy of " + unrelated)))
            #expect(!(paths.contains(original) && paths.contains("copy of " + original)))
            #expect(group.members.allSatisfy { $0.node != nil })
        }
        #expect(balanced.contains { $0.members.contains { ($0.id as NSString).lastPathComponent.hasSuffix(original) } })

        // Match regroups from the prints already made: the files are gone, the groups are still there.
        try fm.removeItem(at: folder)
        await similar.change(match: .looser)
        #expect(similar.match == .looser)
        #expect(similar.groups.count >= 1)
        await similar.change(match: .stricter)
        let stricterMembers = similar.groups.reduce(0) { $0 + $1.members.count }
        await similar.change(match: .balanced)
        #expect(similar.groups.reduce(0) { $0 + $1.members.count } >= stricterMembers)
        #expect(similar.groups.count == balanced.count)
    }

    @Test func exactCopiesAreDroppedFromSimilarGroups() {
        let same = SHA256.hash(data: Data("same".utf8)), other = SHA256.hash(data: Data("other".utf8))
        let digests = ["/a": same, "/b": same, "/c": other]
        let photos = [photo("/a", pixels: 200), photo("/b", pixels: 100), photo("/c", pixels: 50)]
        let groups = SimilarModel.groups(SimilarPhotos.group(photos, match: .balanced),
                                         analysed: SimilarModel.Analysed(photos: photos, digests: digests))
        #expect(groups.count == 1)
        #expect(groups[0].members.map(\.id) == ["/a", "/c"])
        #expect(groups[0].frees == 1000)
        let onlyCopies = Array(photos.prefix(2))
        #expect(SimilarModel.groups(SimilarPhotos.group(onlyCopies, match: .balanced),
                                    analysed: SimilarModel.Analysed(photos: onlyCopies, digests: digests)).isEmpty)
    }

    // MARK: Photos library

    @Test func libraryKeepsFavouritesAndNeverPicksFavouritesOrSharedPhotos() {
        let photos = [photo("big", pixels: 400, date: 10), photo("fav", pixels: 200, date: 20),
                      photo("shared", pixels: 100, date: 30), photo("plain", pixels: 100, date: 40),
                      photo("fav2", pixels: 50, date: 50)]
        let assets = [LibraryAsset(id: "big", pixelWidth: 400, pixelHeight: 400, created: .distantPast),
                      LibraryAsset(id: "fav", pixelWidth: 200, pixelHeight: 200, created: .distantPast, isFavourite: true),
                      LibraryAsset(id: "shared", pixelWidth: 100, pixelHeight: 100, created: .distantPast, inSharedAlbum: true),
                      LibraryAsset(id: "plain", pixelWidth: 100, pixelHeight: 100, created: .distantPast),
                      LibraryAsset(id: "fav2", pixelWidth: 50, pixelHeight: 50, created: .distantPast, isFavourite: true)]
        let groups = SimilarModel.groups(SimilarPhotos.group(photos, match: .balanced),
                                         analysed: SimilarModel.analysed(photos, assets: assets))
        #expect(groups.count == 1)
        #expect(groups[0].members[0].id == "fav")
        #expect(groups[0].keeperReason == "Kept because it is a favourite")
        #expect(Set(groups[0].others.map(\.id)) == ["big", "plain"])
        var chosen = groups[0]
        chosen.keeper = 1
        #expect(!chosen.others.contains { $0.id == "fav" || $0.id == "fav2" || $0.id == "shared" })
    }

    @Test func burstFramesAreCandidatesTogether() {
        // Far apart in time and hash, identical prints: only the burst makes them candidates.
        var a = photo("a", date: 0), b = photo("b", date: 100_000)
        a.hash = 0
        b.hash = .max
        #expect(SimilarPhotos.group([a, b], match: .balanced).isEmpty)
        let assets = [LibraryAsset(id: "a", pixelWidth: 100, pixelHeight: 100, created: .distantPast, burst: "B1"),
                      LibraryAsset(id: "b", pixelWidth: 100, pixelHeight: 100, created: .distantPast, burst: "B1")]
        let analysed = SimilarModel.analysed([a, b], assets: assets)
        #expect(analysed.bursts == [[0, 1]])
        #expect(SimilarPhotos.group([a, b], match: .balanced, together: analysed.bursts).count == 1)
    }

    @Test func photosLibraryAccessIsAskedOnlyWhenTheSourceIsOpened() async throws {
        let map = MapModel(store: TreeStore(rootName: "/Users/test"), root: "/Users/test", title: "test", isVolume: false,
                           scanner: nil)
        let fake = FakeLibrary(status: .notDetermined)
        SimilarModel.makeLibrary = { fake }
        let similar = map.dupes.similar
        similar.opened()
        #expect(similar.source == .folders)
        #expect(fake.requests == 0)
        await similar.select(.library)
        #expect(fake.requests == 1)
        #expect(similar.access == .granted)

        let denied = FakeLibrary(status: .denied)
        SimilarModel.makeLibrary = { denied }
        let other = MapModel(store: TreeStore(rootName: "/Users/test"), root: "/Users/test", title: "test", isVolume: false,
                             scanner: nil).dupes.similar
        other.opened()
        await other.select(.library)
        #expect(other.access == .denied)
        #expect(denied.requests == 0)
    }

    @Test func fakeLibraryCountsICloudOnlyAndDeletesTheRightAssets() async throws {
        let folder = try fixtureFolder("library")
        try PhotoFixture.make(in: folder.path, scenes: 2, secondShots: 0, unrelated: 1, width: 900)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasSuffix(".jpg") || $0.hasSuffix(".heic") }.sorted()
        var assets: [LibraryAsset] = []
        var paths: [String: String] = [:]
        for (i, name) in files.enumerated() {
            let id = "asset-\(i)"
            paths[id] = folder.path + "/" + name
            assets.append(LibraryAsset(id: id, pixelWidth: 2000 - i, pixelHeight: 1500, created: Date(timeIntervalSince1970: Double(i)),
                                       isFavourite: name.hasSuffix("small.jpg")))
        }
        let iCloud: Set<String> = ["asset-0", "asset-1"]
        let fake = FakeLibrary(assets: assets, files: paths, iCloudOnly: iCloud)
        SimilarModel.makeLibrary = { fake }
        let map = MapModel(store: TreeStore(rootName: folder.path), root: folder.path, title: "library", isVolume: false,
                           scanner: nil)
        let similar = map.dupes.similar
        similar.opened()
        #expect(similar.source == .library)
        similar.start(scope: ExactScope())
        await similar.finished()
        #expect(similar.state == .done)
        #expect(similar.iCloudOnly == 2)
        #expect(similar.iCloudNote == "This also removes them from your other devices.")
        let groups = similar.groups
        #expect(!groups.isEmpty)
        let favourites = Set(assets.filter(\.isFavourite).map(\.id))
        for group in groups {
            #expect(!group.members.contains { iCloud.contains($0.id) })
            #expect(!group.others.contains { favourites.contains($0.id) })
            if group.members.contains(where: { favourites.contains($0.id) }) {
                #expect(favourites.contains(group.members[0].id))
            }
        }
        let first = groups[0]
        let expected = first.others.map(\.id)
        await similar.moveToRecentlyDeleted(first)
        #expect(fake.deleted == [expected])
        #expect(!similar.groups.flatMap(\.members).contains { expected.contains($0.id) })
    }
}

