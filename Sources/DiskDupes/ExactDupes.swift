import CryptoKit
import Darwin
import DiskCore
import Foundation
import Synchronization

/// Where to look for exact copies (PLAN 4.3, 4.7).
public struct ExactScope: Sendable {
    /// The folder to look in; the scanned root by default.
    public var root: NodeID
    /// The "Smallest size" control: 100 KB, 1 MB (default), 10 MB or 100 MB.
    public var minSize: UInt64
    /// `~/Library` below this folder is skipped.
    public var home: String

    public init(root: NodeID = 0, minSize: UInt64 = 1_000_000, home: String = NSHomeDirectory()) {
        self.root = root
        self.minSize = max(minSize, 1)  // empty files are never copies worth listing
        self.home = home
    }

    /// Files never looked at: in iCloud, a later hard link, hidden, inside a package, gone or not readable.
    static let excluded: NodeFlags = [.dataless, .hardLinkExtra, .hidden, .package, .removed, .collected,
                                      .notRead, .mountPoint]

    /// Folders not entered: `~/Library` (also as seen from the Data volume), and any cloud root, even outside it.
    func enters(_ path: String) -> Bool {
        let library = home + "/Library"
        return path != library && path != "/System/Volumes/Data" + library && !Self.isCloudRoot(path)
    }

    /// `Library/CloudStorage` or `Library/Mobile Documents` in any home (PLAN 4.7).
    static func isCloudRoot(_ path: some StringProtocol) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).suffix(2)
        return parts.first == "Library" && (parts.last == "CloudStorage" || parts.last == "Mobile Documents")
    }

    /// The search folder itself must not be in a cloud root.
    static func isInCloud(_ path: String) -> Bool {
        path.indices.contains { path[$0] == "/" && isCloudRoot(path[..<$0]) } || isCloudRoot(path)
    }
}

/// One copy of a file in a group.
public struct DupeCopy: Sendable, Equatable {
    public var id: NodeID
    public var path: String
    public var created: Date
    public var modified: Date
    /// What removing this copy frees: its private size when it shares storage with a clone.
    public var frees: UInt64
}

/// Why the first copy of a group is the suggested keeper (PLAN 4.3).
public enum KeepReason: Sendable, Equatable {
    case oldest, shortestPath, firstByName
}

/// Files with the same contents. The first copy is the suggested keeper.
public struct DupeGroup: Sendable, Equatable {
    /// Length of each copy.
    public var size: UInt64
    public var copies: [DupeCopy]
    public var keptBecause: KeepReason
    /// Some copies are clones: removing them frees less than their size.
    public var sharesStorage: Bool

    /// Space freed by removing every copy but `keeper`.
    public func frees(keeping keeper: Int = 0) -> UInt64 {
        copies.indices.reduce(0) { $0 + ($1 == keeper ? 0 : copies[$1].frees) }
    }

    /// Oldest creation date first, then the shortest path, then the path that sorts first.
    static func keeperFirst(_ copies: [DupeCopy]) -> ([DupeCopy], KeepReason) {
        let sorted = copies.sorted {
            if $0.created != $1.created { return $0.created < $1.created }
            if $0.path.utf8.count != $1.path.utf8.count { return $0.path.utf8.count < $1.path.utf8.count }
            return $0.path < $1.path
        }
        let (a, b) = (sorted[0], sorted[1])
        let reason: KeepReason = a.created != b.created ? .oldest
            : a.path.utf8.count != b.path.utf8.count ? .shortestPath : .firstByName
        return (sorted, reason)
    }
}

/// The exact-copy pipeline of PLAN 4.3: sizes, then a partial SHA-256, then a byte comparison for pairs and a full
/// SHA-256 for larger groups. Hashes are kept for the life of the object (the session). Never opens a file that is
/// in iCloud (PLAN 4.7).
public final class ExactDupes: Sendable {
    /// Files read at the same time: 4 on internal disks, 2 elsewhere.
    public let width: Int
    private let cache = Mutex<[FileKey: Digests]>([:])
    /// Searches still running; tests check it drops to 0 after a stop.
    let running = Atomic(0)
    /// Called with every path just before it is opened (tests).
    private let onOpen: (@Sendable (String) -> Void)?

    public convenience init(width: Int = 4) {
        self.init(width: width, onOpen: nil)
    }

    init(width: Int, onOpen: (@Sendable (String) -> Void)?) {
        self.width = max(width, 1)
        self.onOpen = onOpen
    }

    /// Groups as they are found, roughly largest possible saving first. Runs at utility QoS; ending the iteration or
    /// cancelling the consuming task stops the search.
    public func find(in store: TreeStore, scope: ExactScope = ExactScope()) -> AsyncStream<DupeGroup> {
        find(in: store, scope: scope, stopAfterPartial: false)
    }

    func find(in store: TreeStore, scope: ExactScope, stopAfterPartial: Bool) -> AsyncStream<DupeGroup> {
        AsyncStream { continuation in
            let task = Task(priority: .utility) {
                running.add(1, ordering: .sequentiallyConsistent)
                defer { running.subtract(1, ordering: .sequentiallyConsistent) }
                guard !ExactScope.isInCloud(await store.path(scope.root)) else { return continuation.finish() }
                let files = await store.files(under: scope.root, minSize: scope.minSize, excluding: ExactScope.excluded,
                                              enter: scope.enters)
                await search(files, stopAfterPartial: stopAfterPartial) { continuation.yield($0) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func search(_ files: [FileRecord], stopAfterPartial: Bool, found: (DupeGroup) -> Void) async {
        let sizes = Dictionary(grouping: files, by: \.logical).values.filter { $0.count > 1 }
            .sorted { $0[0].logical * UInt64($0.count - 1) > $1[0].logical * UInt64($1.count - 1) }
        await withTaskGroup(of: [DupeGroup].self) { group in
            var next = 0
            func start() {
                let records = sizes[next]
                next += 1
                group.addTask { self.check(records, stopAfterPartial: stopAfterPartial) }
            }
            while next < min(width, sizes.count) { start() }
            for await groups in group where !Task.isCancelled {
                groups.forEach(found)
                if next < sizes.count { start() }
            }
        }
    }

    /// One size group, all the way through. Blocking I/O, `width` of these at a time.
    private func check(_ records: [FileRecord], stopAfterPartial: Bool) -> [DupeGroup] {
        var seen = Set<FileID>()
        var files: [Probe] = []
        for record in records where !Task.isCancelled {
            // Hard links are one file: keep the first name.
            if let probe = Probe(record), seen.insert(probe.key.file).inserted { files.append(probe) }
        }
        var sets = regroup(files, by: partialDigest)
        if records[0].logical > Probe.wholeLimit && !stopAfterPartial {
            sets = sets.flatMap { set in
                set.count == 2 ? (same(set[0], set[1]) ? [set] : []) : regroup(set, by: fullDigest)
            }
        }
        return sets.map { set in
            let copies = set.map { probe in
                DupeCopy(id: probe.record.id, path: probe.record.path, created: probe.created, modified: probe.modified,
                         frees: probe.links > 1 ? 0  // another name keeps the data
                             : probe.record.flags.contains(.mayShareBlocks)
                             ? privateSize(probe.record.path) ?? probe.record.allocated : probe.record.allocated)
            }
            let (ordered, reason) = DupeGroup.keeperFirst(copies)
            return DupeGroup(size: records[0].logical, copies: ordered, keptBecause: reason,
                             sharesStorage: set.contains { $0.record.flags.contains(.mayShareBlocks) })
        }
    }

    /// Splits by digest; files that could not be read, and groups of one, drop out.
    private func regroup(_ files: [Probe], by digest: (Probe) -> SHA256Digest?) -> [[Probe]] {
        var groups: [SHA256Digest: [Probe]] = [:]
        for file in files where !Task.isCancelled {
            if let d = digest(file) { groups[d, default: []].append(file) }
        }
        return groups.values.filter { $0.count > 1 }
    }

    // MARK: Reading

    /// First, middle and last 16 KB; a file of up to 48 KB whole.
    private func partialDigest(_ file: Probe) -> SHA256Digest? {
        if let d = cache.withLock({ $0[file.key]?.partial }) { return d }
        guard let fd = open(file, noCache: false) else { return nil }
        defer { close(fd) }
        let size = Int(file.key.size), chunk = 16_384
        let offsets = size <= Probe.wholeLimit ? [(0, size)] : [(0, chunk), (size / 2 - chunk / 2, chunk), (size - chunk, chunk)]
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: Probe.wholeLimit, alignment: 16)
        defer { buffer.deallocate() }
        var hasher = SHA256()
        for (offset, length) in offsets {
            let part = UnsafeMutableRawBufferPointer(rebasing: buffer[0..<length])
            guard readFully(fd, part, at: offset) else { return nil }
            hasher.update(bufferPointer: UnsafeRawBufferPointer(part))
        }
        guard file.unchanged(fd) else { return nil }
        let d = hasher.finalize()
        cache.withLock { $0[file.key, default: Digests()].partial = d }
        return d
    }

    /// The whole file in 1 MB chunks, past the file cache.
    private func fullDigest(_ file: Probe) -> SHA256Digest? {
        if let d = cache.withLock({ $0[file.key]?.full }) { return d }
        guard let fd = open(file, noCache: true) else { return nil }
        defer { close(fd) }
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: Probe.chunk, alignment: 16)
        defer { buffer.deallocate() }
        var hasher = SHA256()
        var offset = 0
        while offset < Int(file.key.size) {
            let part = UnsafeMutableRawBufferPointer(rebasing: buffer[0..<min(Probe.chunk, Int(file.key.size) - offset)])
            guard !Task.isCancelled, readFully(fd, part, at: offset) else { return nil }
            hasher.update(bufferPointer: UnsafeRawBufferPointer(part))
            offset += part.count
        }
        guard file.unchanged(fd) else { return nil }
        let d = hasher.finalize()
        cache.withLock { $0[file.key, default: Digests()].full = d }
        return d
    }

    /// Compares two files in 1 MB chunks and stops at the first difference.
    private func same(_ a: Probe, _ b: Probe) -> Bool {
        guard let fa = open(a, noCache: true) else { return false }
        defer { close(fa) }
        guard let fb = open(b, noCache: true) else { return false }
        defer { close(fb) }
        let ba = UnsafeMutableRawBufferPointer.allocate(byteCount: Probe.chunk, alignment: 16)
        let bb = UnsafeMutableRawBufferPointer.allocate(byteCount: Probe.chunk, alignment: 16)
        defer { ba.deallocate(); bb.deallocate() }
        var offset = 0
        while offset < Int(a.key.size) {
            let length = min(Probe.chunk, Int(a.key.size) - offset)
            let pa = UnsafeMutableRawBufferPointer(rebasing: ba[0..<length])
            let pb = UnsafeMutableRawBufferPointer(rebasing: bb[0..<length])
            guard !Task.isCancelled, readFully(fa, pa, at: offset), readFully(fb, pb, at: offset),
                  memcmp(pa.baseAddress!, pb.baseAddress!, length) == 0 else { return false }
            offset += length
        }
        return a.unchanged(fa) && b.unchanged(fb)
    }

    private func open(_ file: Probe, noCache: Bool) -> Int32? {
        // Anything still in iCloud fails instead of downloading (PLAN 4.7); the app also sets this process-wide.
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        onOpen?(file.record.path)
        let fd = Darwin.open(file.record.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        if noCache { _ = fcntl(fd, F_NOCACHE, 1) }
        return fd
    }

    private func readFully(_ fd: Int32, _ buffer: UnsafeMutableRawBufferPointer, at offset: Int) -> Bool {
        var done = 0
        while done < buffer.count {
            let n = pread(fd, buffer.baseAddress! + done, buffer.count - done, off_t(offset + done))
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { return false }
            done += n
        }
        return true
    }

    /// Bytes only this file holds; for a clone, what removing it frees.
    private func privateSize(_ path: String) -> UInt64? {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        // Packed: a 4-byte length, then the off_t at offset 4.
        var reply = (UInt64(0), UInt64(0))
        return withUnsafeMutableBytes(of: &reply) { buffer -> UInt64? in
            guard getattrlist(path, &request, buffer.baseAddress, buffer.count,
                              UInt32(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW)) == 0 else { return nil }
            return UInt64(max(buffer.loadUnaligned(fromByteOffset: 4, as: off_t.self), 0))
        }
    }
}

struct FileID: Hashable {
    var device: Int32
    var inode: UInt64
}

/// A file's identity and version: hashes are reused only while all of it is the same.
struct FileKey: Hashable {
    var file: FileID
    var size: Int64
    var modified: Int
    var modifiedNanoseconds: Int
}

struct Digests {
    var partial: SHA256Digest?
    var full: SHA256Digest?
}

/// A candidate checked with `lstat`, without opening it.
struct Probe {
    static let wholeLimit = 48 * 1024
    static let chunk = 1 << 20

    let record: FileRecord
    let key: FileKey
    let created: Date
    let modified: Date
    let links: UInt16

    /// Nil for anything that is no longer a plain local file of the size the scan saw.
    init?(_ record: FileRecord) {
        var info = stat()
        guard lstat(record.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_flags & UInt32(SF_DATALESS) == 0, UInt64(info.st_size) == record.logical else { return nil }
        self.record = record
        key = Self.key(info)
        created = Self.date(info.st_birthtimespec)
        modified = Self.date(info.st_mtimespec)
        links = info.st_nlink
    }

    private static func date(_ t: timespec) -> Date {
        Date(timeIntervalSince1970: TimeInterval(t.tv_sec) + TimeInterval(t.tv_nsec) / 1e9)
    }

    /// The file has not changed since it was probed.
    func unchanged(_ fd: Int32) -> Bool {
        var info = stat()
        return fstat(fd, &info) == 0 && Self.key(info) == key
    }

    private static func key(_ info: stat) -> FileKey {
        FileKey(file: FileID(device: info.st_dev, inode: info.st_ino), size: info.st_size,
                modified: info.st_mtimespec.tv_sec, modifiedNanoseconds: info.st_mtimespec.tv_nsec)
    }
}
