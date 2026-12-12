import Darwin
import DiskCore
import Foundation
import Synchronization

/// Reads a folder tree into a `TreeStore` (PLAN 4.1, 3.3). Worker threads read folders depth first and send one
/// `DirBatch` per folder to an inbox; the ingest drains it into the store in slices, in the order sent. The inbox gives
/// each batch its node ids as it queues it, so workers push subfolders with their real ids.
public final class DiskScanner: Sendable {
    public struct Options: Sendable {
        public var workers: Int
        /// Use `readdir` and `fstatat` even where the bulk call works (tests).
        public var forceReaddir: Bool

        public init(workers: Int = DiskScanner.internalWorkers, forceReaddir: Bool = false) {
            self.workers = max(workers, 1)
            self.forceReaddir = forceReaddir
        }
    }

    /// Chosen from the phase 2 bench table (docs/phases/2.md).
    public static let internalWorkers = 8
    /// External and network volumes.
    public static let externalWorkers = 2

    /// A folder that could not be read, with the errno.
    public struct NotRead: Sendable, Equatable {
        public var id: NodeID
        public var error: Int32
    }

    public struct Result: Sendable {
        /// Nodes below the root.
        public var entries: Int
        public var allocated: UInt64
        public var notRead: [NotRead]
        /// The bulk call was not available and `readdir` was used.
        public var usedReaddir: Bool
        public var stopped: Bool
    }

    public let root: String
    private let rootDevice: Int32
    private let store: TreeStore
    private let options: Options
    private let stack: WorkStack
    private let inbox = Inbox()
    private let stopped = Atomic(false)
    private let useReaddir: Atomic<Bool>
    private let hardLinks = Mutex(Set<UInt64>())
    private let clones = Mutex(Set<UInt64>())

    /// `root` must be a folder; it is resolved first, so a root given through a symlink works. The store must be new.
    public init(root: String, store: TreeStore, options: Options = Options()) throws(ScanError) {
        guard let resolved = realpath(root, nil) else { throw ScanError(errno: errno, path: root) }
        self.root = String(cString: resolved)
        free(resolved)
        var info = stat()
        guard lstat(self.root, &info) == 0 else { throw ScanError(errno: errno, path: root) }
        guard info.st_mode & S_IFMT == S_IFDIR else { throw ScanError(errno: ENOTDIR, path: root) }
        rootDevice = info.st_dev
        self.store = store
        self.options = options
        useReaddir = Atomic(options.forceReaddir)
        stack = WorkStack(workers: options.workers)
    }

    /// Workers finish the folder they are reading; the tree keeps what was read.
    public func stop() { stopped.store(true, ordering: .relaxed) }

    public func run() async -> Result {
        let count = await store.count
        precondition(count == 1, "scan into a new store")
        stack.push([WorkItem(node: 0, path: Array(root.utf8))])
        for _ in 0..<options.workers {
            let thread = Thread { [self] in work() }
            thread.qualityOfService = .userInitiated
            thread.start()
        }
        return await ingest()
    }

    // MARK: Ingest

    private func ingest() async -> Result {
        var next: NodeID = 1
        var notRead: [NotRead] = []
        while case let messages = await inbox.receive(), !messages.isEmpty {
            for start in stride(from: 0, to: messages.count, by: 256) {
                var batches: [DirBatch] = []
                let first = next, failedStart = notRead.count
                for message in messages[start..<min(start + 256, messages.count)] {
                    switch message {
                    case .batch(let batch):
                        batches.append(batch)
                        next += NodeID(batch.entries.count)
                    case .failed(let id, let error):
                        notRead.append(NotRead(id: id, error: error))
                    }
                }
                let appended = await store.append(contentsOf: batches, notRead: notRead[failedStart...].map(\.id))
                precondition(appended == first, "only the scan appends")
            }
        }
        let rootInfo = await store.info(0)
        return Result(entries: Int(next) - 1, allocated: rootInfo.allocated, notRead: notRead,
                      usedReaddir: useReaddir.load(ordering: .relaxed), stopped: stopped.load(ordering: .relaxed))
    }

    /// Folders the scan enters: not mount points, not failed entries, not folders whose contents are in iCloud.
    static func willRead(_ flags: NodeFlags) -> Bool {
        flags.isFolder && flags.isDisjoint(with: [.mountPoint, .notRead, .dataless])
    }

    // MARK: Workers

    private func work() {
        // Reading something that is in iCloud fails instead of downloading it (PLAN 4.1).
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: FolderReader.bufferSize, alignment: 8)
        defer { buffer.deallocate() }
        while let item = stack.pop() {
            if !stopped.load(ordering: .relaxed) { read(item, buffer: buffer) }
            if stack.finished() { inbox.close() }
        }
    }

    private func read(_ item: WorkItem, buffer: UnsafeMutableRawPointer) {
        let fd = Self.openFolder(item.path)
        guard fd >= 0 else {
            let error = errno
            if error != ENOENT && error != ENOTDIR { inbox.send(.failed(item.node, error: error)) }
            return
        }
        defer { close(fd) }
        var batch = DirBatch(parent: item.node)
        var folders: [Int] = []  // entries to enter
        var failed: [(index: Int, error: Int32)] = []  // entries that could not be read
        let add = { (name: UnsafeBufferPointer<UInt8>, raw: RawEntry) in
            let entry = self.entry(raw, name: name)
            if Self.willRead(entry.flags) { folders.append(batch.entries.count) }
            if entry.error != 0 { failed.append((batch.entries.count, entry.error)) }
            batch.append(name: name.prefix(255), flags: entry.flags, allocated: entry.allocated, logical: raw.logical,
                         modified: entry.modified)
        }
        var error: Int32
        if useReaddir.load(ordering: .relaxed) {
            error = FolderReader.readEach(fd, add)
        } else {
            error = FolderReader.bulk(fd, buffer: buffer, add)
            if (error == ENOTSUP || error == EINVAL) && batch.entries.isEmpty {
                // A volume without the bulk call says so at its root; elsewhere only this folder falls back.
                if item.node == 0 { useReaddir.store(true, ordering: .relaxed) }
                error = FolderReader.readEach(fd, add)
            }
        }
        // What was read before an error is kept; the folder is then flagged as not read.
        // Queued before its folders are pushed, so a parent always reaches the ingest before its children.
        let first = inbox.send(.batch(batch))
        for entry in failed { inbox.send(.failed(first + NodeID(entry.index), error: entry.error)) }
        if error != 0 { inbox.send(.failed(item.node, error: error)) }
        let separator: [UInt8] = item.path.last == 47 ? [] : [47]
        stack.push(folders.map { i in
            let entry = batch.entries[i]
            let name = batch.names[Int(entry.nameStart)..<Int(entry.nameStart) + Int(entry.nameLength)]
            return WorkItem(node: first + NodeID(i), path: item.path + separator + name)
        })
    }

    /// The scanner's rules for one entry: boundaries, hard links, clones, iCloud (PLAN 4.1).
    private func entry(_ raw: RawEntry, name: UnsafeBufferPointer<UInt8>)
        -> (flags: NodeFlags, allocated: UInt64, modified: UInt32, error: Int32) {
        var flags = NodeFlags(kind: raw.kind)
        var allocated = raw.allocated
        // The tree keeps names of up to 255 bytes; a longer one (some network volumes) cannot be opened from it.
        let error = raw.error != 0 ? raw.error : name.count > 255 ? ENAMETOOLONG : 0
        if error != 0 { flags.insert(.notRead) }
        if raw.fileFlags & UInt32(UF_HIDDEN) != 0 || name.first == 46 { flags.insert(.hidden) }
        if raw.fileFlags & UInt32(SF_RESTRICTED) != 0 { flags.insert(.restricted) }
        if raw.kind == .folder && (raw.device != rootDevice || raw.mountPoint) { flags.insert(.mountPoint) }
        if raw.kind == .folder && Packages.isPackage(name) { flags.insert(.package) }
        // In iCloud: a file counts 0 here, a folder is not entered (reading it would download its listing).
        if raw.fileFlags & UInt32(SF_DATALESS) != 0 {
            flags.insert(.dataless)
            allocated = 0
        } else if raw.kind == .file {
            if raw.linkCount > 1 && !hardLinks.withLock({ $0.insert(raw.fileID).inserted }) {
                flags.insert(.hardLinkExtra)
                allocated = 0
            } else if raw.extFlags & UInt64(EF_MAY_SHARE_BLOCKS) != 0 {
                flags.insert(.mayShareBlocks)
                if let privateSize = raw.privateSize, let cloneID = raw.cloneID, cloneID != 0,
                   !clones.withLock({ $0.insert(cloneID).inserted }) {
                    flags.insert(.cloneExtra)
                    allocated = min(privateSize, allocated)
                }
            }
        }
        let modified = UInt32(clamping: raw.modified - 978_307_200)  // seconds since 2001
        return (flags, allocated, modified, error)
    }

    /// `open` for a folder, step by step with `openat` when the path is longer than `PATH_MAX`.
    static func openFolder(_ path: [UInt8]) -> Int32 {
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        func cString<T>(_ bytes: some Collection<UInt8>, _ body: (UnsafePointer<CChar>) -> T) -> T {
            (Array(bytes) + [0]).withUnsafeBytes { body($0.baseAddress!.assumingMemoryBound(to: CChar.self)) }
        }
        if path.count < Int(PATH_MAX) { return cString(path) { open($0, flags) } }
        var fd = open("/", flags)
        for part in path.split(separator: 47) where fd >= 0 {
            let next = cString(part) { openat(fd, $0, flags) }
            let error = errno
            close(fd)
            errno = error
            fd = next
        }
        return fd
    }
}

public struct ScanError: Error, Sendable {
    public var errno: Int32
    public var path: String
}

struct WorkItem: Sendable {
    var node: NodeID
    var path: [UInt8]
}

/// The folders waiting to be read, shared by the workers. Depth first.
final class WorkStack: Sendable {
    private struct State {
        var items: [WorkItem] = []
        /// Pushed and not yet finished.
        var pending = 0
    }

    private let state = Mutex(State())
    private let ready = DispatchSemaphore(value: 0)
    private let workers: Int

    init(workers: Int) { self.workers = workers }

    func push(_ items: [WorkItem]) {
        guard !items.isEmpty else { return }
        state.withLock {
            $0.items += items
            $0.pending += items.count
        }
        for _ in items { ready.signal() }
    }

    /// Waits for a folder; nil once every folder is finished.
    func pop() -> WorkItem? {
        ready.wait()
        return state.withLock { $0.items.popLast() }
    }

    /// Called once per popped folder, after its subfolders were pushed. True for the call that ends the scan.
    func finished() -> Bool {
        let done = state.withLock {
            $0.pending -= 1
            return $0.pending == 0
        }
        if done { for _ in 0..<workers { ready.signal() } }
        return done
    }
}

/// Workers send, the ingest receives everything sent so far in one go. Queuing a batch gives it its node ids: the ingest
/// appends in the same order, and it is the only writer.
final class Inbox: Sendable {
    enum Message: Sendable {
        case batch(DirBatch)
        case failed(NodeID, error: Int32)
    }

    private struct State {
        var messages: [Message] = []
        var waiter: CheckedContinuation<[Message], Never>?
        var closed = false
        /// The id the next batch's first entry gets; the root is 0.
        var next: NodeID = 1
    }

    private let state = Mutex(State())

    /// Returns the node id of a batch's first entry.
    @discardableResult
    func send(_ message: Message) -> NodeID {
        let (first, waiter) = state.withLock { s -> (NodeID, CheckedContinuation<[Message], Never>?) in
            let first = s.next
            if case .batch(let batch) = message { s.next += NodeID(batch.entries.count) }
            guard let waiter = s.waiter else {
                s.messages.append(message)
                return (first, nil)
            }
            s.waiter = nil
            return (first, waiter)
        }
        waiter?.resume(returning: [message])
        return first
    }

    func close() {
        let waiter = state.withLock { s -> CheckedContinuation<[Message], Never>? in
            s.closed = true
            defer { s.waiter = nil }
            return s.waiter
        }
        waiter?.resume(returning: [])
    }

    /// Waits while nothing is waiting; empty once closed and drained.
    func receive() async -> [Message] {
        await withCheckedContinuation { continuation in
            let ready = state.withLock { s -> [Message]? in
                if !s.messages.isEmpty {
                    defer { s.messages = [] }
                    return s.messages
                }
                if s.closed { return [] }
                s.waiter = continuation
                return nil
            }
            if let ready { continuation.resume(returning: ready) }
        }
    }
}
