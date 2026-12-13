import Darwin
import DiskCore
import Foundation
import UniformTypeIdentifiers
import Vision

/// A file the similar-photo search may read, as the tree knows it.
public struct PhotoFile: Sendable, Hashable {
    public var path: String
    /// Bytes on disk; used for "frees" and the keeper rule.
    public var size: UInt64
    public var flags: NodeFlags

    public init(path: String, size: UInt64, flags: NodeFlags = NodeFlags(kind: .file)) {
        self.path = path
        self.size = size
        self.flags = flags
    }
}

/// The Match control of the Similar photos tab.
public enum Match: Sendable, CaseIterable {
    case stricter, balanced, looser
}

/// Photos that look alike, best copy first.
public struct PhotoGroup: Sendable {
    public enum KeeperReason: Int, Sendable, Comparable {
        case mostPixels, largestFile, earliestCapture, shortestPath
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    /// The keeper is `photos[0]`.
    public var photos: [Photo]
    public var keeperReason: KeeperReason
    /// Bytes freed by collecting every photo but the keeper.
    public var frees: UInt64
}

/// Similar photos (PLAN 4.4). Call `files(in:)` or build `PhotoFile`s from the tree, then `analyse` once (slow: reads
/// every photo) and `group` for each Match step (fast). Never reads dataless files, cloud roots or Photos libraries (4.7).
public enum SimilarPhotos {
    public static let minimumSize: UInt64 = 50 * 1024

    /// The Vision revision the thresholds were calibrated on (docs/similar-photos.md). PLAN risk 4: a test fails when
    /// macOS offers a newer revision, so the thresholds are measured again before it is adopted.
    public static let revision = GenerateImageFeaturePrintRequest.Revision.revision2

    /// Largest feature print distance (quantised, Euclidean) that counts as similar, for `revision`.
    public static func threshold(_ match: Match) -> Float {
        switch match {
        // Lowered after the first real Photos library: at 0.36, different shots of one scene grouped. 0.36 is now
        // Looser (exact on the drawn fixture); docs/similar-photos.md.
        case .stricter: 0.18
        case .balanced: 0.25
        case .looser: 0.36
        }
    }

    // MARK: Scope

    /// Inside any user's iCloud Drive or File Provider folder, whatever the path's prefix (`/System/Volumes/Data`,
    /// `/private`, another user).
    public static func isCloudPath(_ path: String) -> Bool {
        ["/Library/Mobile Documents", "/Library/CloudStorage"].contains { path.hasSuffix($0) || path.contains($0 + "/") }
    }

    public static func isEligible(_ file: PhotoFile) -> Bool {
        file.flags.kind == .file
            && file.flags.isDisjoint(with: [.dataless, .package])
            && file.size >= minimumSize
            && !isCloudPath(file.path)
            && !file.path.contains(".photoslibrary/")
            && UTType(filenameExtension: (file.path as NSString).pathExtension)?.conforms(to: .image) == true
    }

    /// Eligible photos under `root`. Skips hidden items, packages (so Photos libraries), links, cloud roots and dataless
    /// folders without listing them.
    public static func files(in root: String) -> [PhotoFile] {
        preventDownloads()
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isRegularFileKey, .totalFileAllocatedSizeKey]
        var found: [PhotoFile] = []
        func walk(_ folder: URL) {
            guard !isCloudPath(folder.path), !isDataless(folder.path),
                  let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                           options: .skipsHiddenFiles) else { return }
            for item in items {
                guard let values = try? item.resourceValues(forKeys: Set(keys)), values.isPackage != true else { continue }
                if values.isDirectory == true {
                    walk(item)
                } else if values.isRegularFile == true {
                    var flags = NodeFlags(kind: .file)
                    if isDataless(item.path) { flags.insert(.dataless) }
                    let file = PhotoFile(path: item.path, size: UInt64(values.totalFileAllocatedSize ?? 0), flags: flags)
                    if isEligible(file) { found.append(file) }
                }
            }
        }
        walk(URL(fileURLWithPath: root))
        return found
    }

    private static func isDataless(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) != 0
    }

    /// PLAN 4.7: an accidental open of a dataless file fails instead of downloading it. The app also sets this in main.
    static func preventDownloads() {
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    }

    // MARK: Analyse

    /// Reads every eligible file at QoS utility, `activeProcessorCount - 2` at a time (at least 2). Unreadable files are
    /// left out. `progress` gets the number of files done. Throws `CancellationError` when the task is cancelled.
    public static func analyse(_ files: [PhotoFile], progress: (@Sendable (Int) -> Void)? = nil) async throws -> [Photo] {
        try await readAll(files, progress: progress) { try await PhotoReader.read($0)?.photo }
    }

    static func readAll<T: Sendable>(_ files: [PhotoFile], progress: (@Sendable (Int) -> Void)?,
                                     reader: @escaping @Sendable (PhotoFile) async throws -> T?) async throws -> [T] {
        preventDownloads()
        let eligible = files.filter(isEligible)
        let width = max(2, ProcessInfo.processInfo.activeProcessorCount - 2)
        return try await withThrowingTaskGroup(of: T?.self) { group in
            var results: [T] = []
            var next = 0
            func add() {
                let file = eligible[next]
                next += 1
                group.addTask(priority: .utility) {
                    try Task.checkCancellation()
                    guard PhotoReader.isLocalRegularFile(file.path) else { return nil }
                    return try? await reader(file)
                }
            }
            while next < min(width, eligible.count) { add() }
            var done = 0
            while let result = try await group.next() {
                try Task.checkCancellation()
                if let result { results.append(result) }
                done += 1
                progress?(done)
                if next < eligible.count { add() }
            }
            return results
        }
    }

    // MARK: Group

    /// Groups of similar photos, largest saving first (PLAN 4.4 steps 4 to 6). `together` lists sets of indices whose
    /// every pair is a candidate as well, such as the frames of a burst in the Photos library (PLAN 4.10).
    public static func group(_ photos: [Photo], match: Match, together: [[Int]] = []) -> [PhotoGroup] {
        let limit = threshold(match)
        var sets = UnionFind(photos.count)
        for (a, b) in candidatePairs(photos, together: together) where photos[a].print.distance(to: photos[b].print) < limit {
            sets.union(a, b)
        }
        var components: [Int: [Int]] = [:]
        for i in photos.indices { components[sets.find(i), default: []].append(i) }

        var groups: [PhotoGroup] = []
        for var rest in components.values where rest.count > 1 {
            // Every member must be within the threshold of the keeper; the others are grouped again among themselves.
            while rest.count > 1 {
                let keeper = rest.min { keeps(photos[$0], over: photos[$1]) }!
                let members = rest.filter { $0 == keeper || photos[keeper].print.distance(to: photos[$0].print) < limit }
                rest.removeAll { members.contains($0) }
                guard members.count > 1 else { continue }
                let others = members.filter { $0 != keeper }.map { photos[$0] }
                groups.append(PhotoGroup(photos: [photos[keeper]] + others,
                                         keeperReason: others.map { reason(photos[keeper], over: $0) }.max()!,
                                         frees: others.reduce(0) { $0 + $1.size }))
            }
        }
        return groups.sorted { $0.frees > $1.frees }
    }

    /// Pairs worth comparing: near neighbours in capture time, and photos whose hashes share a 16-bit band and differ
    /// in at most 10 bits.
    static func candidatePairs(_ photos: [Photo], together: [[Int]] = []) -> [(Int, Int)] {
        var pairs = Set<UInt64>()
        func add(_ a: Int, _ b: Int) { pairs.insert(UInt64(min(a, b)) << 32 | UInt64(max(a, b))) }

        for set in together {
            for x in set.indices { for y in set.index(after: x)..<set.endIndex where set[x] != set[y] { add(set[x], set[y]) } }
        }

        let byDate = photos.indices.sorted { photos[$0].captureDate < photos[$1].captureDate }
        for (rank, a) in byDate.enumerated() {
            for b in byDate[(rank + 1)..<min(rank + 31, byDate.count)] {
                guard photos[b].captureDate.timeIntervalSince(photos[a].captureDate) <= 600 else { break }
                add(a, b)
            }
        }

        for band in 0..<4 {
            var buckets: [UInt16: [Int]] = [:]
            for i in photos.indices { buckets[UInt16(truncatingIfNeeded: photos[i].hash >> (band * 16)), default: []].append(i) }
            for bucket in buckets.values where bucket.count > 1 {
                for x in bucket.indices {
                    for y in bucket.index(after: x)..<bucket.endIndex
                    where (photos[bucket[x]].hash ^ photos[bucket[y]].hash).nonzeroBitCount <= 10 {
                        add(bucket[x], bucket[y])
                    }
                }
            }
        }
        return pairs.map { (Int($0 >> 32), Int($0 & 0xFFFF_FFFF)) }
    }

    /// Keeper rule: most pixels, then largest file, then earliest capture, then shortest path, then path order.
    static func keeps(_ a: Photo, over b: Photo) -> Bool {
        if a.pixels != b.pixels { return a.pixels > b.pixels }
        if a.size != b.size { return a.size > b.size }
        if a.captureDate != b.captureDate { return a.captureDate < b.captureDate }
        if a.path.utf8.count != b.path.utf8.count { return a.path.utf8.count < b.path.utf8.count }
        return a.path < b.path
    }

    static func reason(_ keeper: Photo, over other: Photo) -> PhotoGroup.KeeperReason {
        if keeper.pixels != other.pixels { return .mostPixels }
        if keeper.size != other.size { return .largestFile }
        if keeper.captureDate != other.captureDate { return .earliestCapture }
        return .shortestPath
    }
}

struct UnionFind {
    private var parent: [Int]

    init(_ count: Int) { parent = Array(0..<count) }

    mutating func find(_ x: Int) -> Int {
        var root = x
        while parent[root] != root { root = parent[root] }
        var node = x
        while parent[node] != root { (node, parent[node]) = (parent[node], root) }
        return root
    }

    mutating func union(_ a: Int, _ b: Int) { parent[find(a)] = find(b) }
}
