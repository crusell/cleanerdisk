/// A node's index in the tree. The root is 0.
public typealias NodeID = UInt32

public enum NodeKind: UInt16, Sendable {
    case file, folder, symlink, other
}

/// What is known about a node beyond its sizes. The low two bits are its kind.
public struct NodeFlags: OptionSet, Hashable, Sendable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }

    public static let folder = NodeFlags(rawValue: NodeKind.folder.rawValue)
    public static let symlink = NodeFlags(rawValue: NodeKind.symlink.rawValue)
    public static let package = NodeFlags(rawValue: 1 << 2)
    public static let hardLinkExtra = NodeFlags(rawValue: 1 << 3)
    public static let mayShareBlocks = NodeFlags(rawValue: 1 << 4)
    public static let dataless = NodeFlags(rawValue: 1 << 5)
    public static let notRead = NodeFlags(rawValue: 1 << 6)
    public static let mountPoint = NodeFlags(rawValue: 1 << 7)
    public static let restricted = NodeFlags(rawValue: 1 << 8)
    public static let hidden = NodeFlags(rawValue: 1 << 9)
    public static let collected = NodeFlags(rawValue: 1 << 10)
    public static let removed = NodeFlags(rawValue: 1 << 11)
    /// A later member of a set of clones: counts only its private size ("shares storage").
    public static let cloneExtra = NodeFlags(rawValue: 1 << 12)

    public init(kind: NodeKind) { rawValue = kind.rawValue }

    public var kind: NodeKind { NodeKind(rawValue: rawValue & 3)! }
    public var isFolder: Bool { kind == .folder }
}

/// One folder's children as the scanner read them, ready to be appended in one piece.
public struct DirBatch: Sendable {
    public struct Entry: Sendable {
        public var nameStart: UInt32
        public var nameLength: UInt8
        public var flags: NodeFlags
        public var allocated: UInt64
        public var logical: UInt64
        /// Seconds since 2001.
        public var modified: UInt32
    }

    public var parent: NodeID
    public private(set) var entries: [Entry] = []
    /// All names, one after the other.
    public private(set) var names: [UInt8] = []

    public init(parent: NodeID) { self.parent = parent }

    public mutating func append(name: some Collection<UInt8>, flags: NodeFlags, allocated: UInt64 = 0,
                                logical: UInt64 = 0, modified: UInt32 = 0) {
        precondition(name.count <= 255, "names are at most 255 bytes")
        entries.append(Entry(nameStart: UInt32(names.count), nameLength: UInt8(name.count), flags: flags,
                             allocated: allocated, logical: logical, modified: modified))
        names.append(contentsOf: name)
    }

    public mutating func append(name: String, flags: NodeFlags, allocated: UInt64 = 0, logical: UInt64 = 0,
                                modified: UInt32 = 0) {
        append(name: name.utf8, flags: flags, allocated: allocated, logical: logical, modified: modified)
    }
}

/// The scanned tree, stored by column (PLAN 3.2). Folder sizes are the sums of everything below them.
/// Not thread safe: `TreeStore` owns it once a scan starts.
public final class Tree {
    public static let none = NodeID.max

    private let parents = Column<UInt32>()
    private let nameOffsets = Column<UInt32>()
    private let allocatedSizes = Column<UInt64>()
    private let logicalSizes = Column<UInt64>()
    /// Folder: slot in the directory table. File: modification time.
    private let aux = Column<UInt32>()
    private let flagBits = Column<UInt16>()
    // The directory table, one slot per folder.
    private let firstChildren = Column<UInt32>()
    private let childCounts = Column<UInt32>()
    private let descendantCounts = Column<UInt32>()
    let names = Names()
    /// Kept apart from the other names: a path can be longer than 255 bytes.
    private let rootName: String

    /// The root's name is shown as is: a path such as "/Users/anna" or a volume's name.
    public init(rootName: String) {
        self.rootName = rootName
        var batch = DirBatch(parent: Self.none)
        batch.append(name: "", flags: .folder)
        batch.names.withUnsafeBufferPointer { add(batch.entries[0], names: $0, parent: Self.none) }
    }

    public var count: Int { parents.count }

    public func parent(_ id: NodeID) -> NodeID { parents[Int(id)] }
    public func flags(_ id: NodeID) -> NodeFlags { NodeFlags(rawValue: flagBits[Int(id)]) }
    public func allocated(_ id: NodeID) -> UInt64 { allocatedSizes[Int(id)] }
    public func logical(_ id: NodeID) -> UInt64 { logicalSizes[Int(id)] }
    public func name(_ id: NodeID) -> String { id == 0 ? rootName : names.string(at: nameOffsets[Int(id)]) }

    /// A file's modification time in seconds since 2001; 0 for folders.
    public func modified(_ id: NodeID) -> UInt32 { flags(id).isFolder ? 0 : aux[Int(id)] }

    /// Adds flags to a node, such as `notRead` for a folder that could not be opened.
    public func insert(_ extra: NodeFlags, into id: NodeID) { flagBits[Int(id)] |= extra.rawValue }

    public func clear(_ extra: NodeFlags, from id: NodeID) { flagBits[Int(id)] &= ~extra.rawValue }

    /// Takes a node out of the sizes and counts of every folder above it, or puts it back (moved to the Trash, or
    /// that undone). The node keeps its own sizes; layout and rows skip it while it is `removed`.
    public func setRemoved(_ id: NodeID, _ removed: Bool) {
        guard id != 0, flags(id).contains(.removed) != removed else { return }
        // Undo after a re-read put a new reading in its place: the old node stays out, the next re-read brings it in.
        if !removed, !children(parent(id)).contains(id) || ancestors(id).dropFirst().contains(where: { flags($0).contains(.removed) }) {
            return
        }
        if removed { insert(.removed, into: id) } else { clear(.removed, from: id) }
        let allocated = allocatedSizes[Int(id)], logical = logicalSizes[Int(id)], below = descendants(id) + 1
        var node = parent(id)
        while node != Self.none {
            let i = Int(node)
            if removed {
                allocatedSizes[i] -= allocated
                logicalSizes[i] -= logical
                descendantCounts[Int(aux[i])] -= below
            } else {
                allocatedSizes[i] += allocated
                logicalSizes[i] += logical
                descendantCounts[Int(aux[i])] += below
            }
            node = parents[i]
        }
    }

    /// Same as `name` when the bytes are the same: interned names share one offset.
    func nameOffset(_ id: NodeID) -> UInt32 { nameOffsets[Int(id)] }

    /// The folder's children, one contiguous run. Empty for files and for folders not read yet.
    public func children(_ id: NodeID) -> Range<NodeID> {
        guard flags(id).isFolder else { return 0..<0 }
        let slot = Int(aux[Int(id)])
        let first = firstChildren[slot]
        return first..<(first + childCounts[slot])
    }

    /// Everything below a folder, at any depth.
    public func descendants(_ id: NodeID) -> UInt32 {
        flags(id).isFolder ? descendantCounts[Int(aux[Int(id)])] : 0
    }

    /// The node, its parent and so on up to the root.
    public func ancestors(_ id: NodeID) -> some Sequence<NodeID> {
        sequence(first: id) { [self] in parent($0) == Self.none ? nil : parent($0) }
    }

    /// Path from the root's name, joined with "/".
    public func path(_ id: NodeID) -> String {
        let parts = ancestors(id).map(name).reversed()
        let root = parts.first!
        let rest = parts.dropFirst().joined(separator: "/")
        return rest.isEmpty ? root : root.hasSuffix("/") ? root + rest : root + "/" + rest
    }

    /// Largest first, ties by id: the order of the list and of the slices.
    func largestFirst(_ a: (size: UInt64, id: NodeID), _ b: (size: UInt64, id: NodeID)) -> Bool {
        a.size != b.size ? a.size > b.size : a.id < b.id
    }

    /// Adds a folder's children and their sizes to it and to every folder above it. A folder gets its children once.
    @discardableResult
    public func append(_ batch: DirBatch) -> Range<NodeID> {
        let parent = batch.parent
        precondition(flags(parent).isFolder, "children go into a folder")
        let slot = Int(aux[Int(parent)])
        precondition(childCounts[slot] == 0, "a folder gets its children once")
        precondition(count + batch.entries.count < Int(Self.none), "tree is full")
        let first = NodeID(count)
        var allocated: UInt64 = 0, logical: UInt64 = 0
        batch.names.withUnsafeBufferPointer { names in
            for entry in batch.entries {
                add(entry, names: names, parent: parent)
                allocated += entry.allocated
                logical += entry.logical
            }
        }
        let below = UInt32(batch.entries.count)
        firstChildren[slot] = first
        childCounts[slot] = below
        var node = parent
        while node != Self.none {
            let i = Int(node)
            allocatedSizes[i] += allocated
            logicalSizes[i] += logical
            descendantCounts[Int(aux[i])] += below
            node = parents[i]
        }
        return first..<NodeID(count)
    }

    private func add(_ entry: DirBatch.Entry, names: UnsafeBufferPointer<UInt8>, parent: NodeID) {
        let name = UnsafeBufferPointer(rebasing: names[Int(entry.nameStart)..<Int(entry.nameStart) + Int(entry.nameLength)])
        parents.append(parent)
        nameOffsets.append(self.names.intern(name))
        allocatedSizes.append(entry.allocated)
        logicalSizes.append(entry.logical)
        flagBits.append(entry.flags.rawValue)
        if entry.flags.isFolder {
            aux.append(UInt32(firstChildren.count))
            firstChildren.append(0)
            childCounts.append(0)
            descendantCounts.append(0)
        } else {
            aux.append(entry.modified)
        }
    }
}

// MARK: Changes after the scan (PLAN 4.2)

extension Tree {
    /// Everything below a folder as batches, breadth first. A batch's parent is a number in that order: 0 is the
    /// folder, then the entries of the batches as they come. Folder entries carry no size; their children bring it.
    public func batches(below folder: NodeID = 0) -> [DirBatch] {
        var queue = [folder], head = 0, result: [DirBatch] = []
        while head < queue.count {
            let children = self.children(queue[head])
            if !children.isEmpty {
                var batch = DirBatch(parent: NodeID(head))
                for child in children {
                    let f = flags(child), file = !f.isFolder
                    batch.append(name: names.bytes(at: nameOffsets[Int(child)]), flags: f.subtracting(.removed),
                                 allocated: file ? allocated(child) : 0, logical: file ? logical(child) : 0,
                                 modified: modified(child))
                    queue.append(child)
                }
                result.append(batch)
            }
            head += 1
        }
        return result
    }

    /// Puts a new reading of a folder in place of everything below it. The old nodes stay in the columns, flagged
    /// `removed` and out of reach; sizes up the chain are corrected. `batches` come from `batches(below:)` of a tree
    /// whose root is this folder; `notRead` says whether the folder itself could not be read this time.
    public func replaceChildren(of folder: NodeID, with batches: [DirBatch], notRead: Bool = false) {
        precondition(flags(folder).isFolder, "children go into a folder")
        var stack = Array(children(folder))
        while let id = stack.popLast() {
            insert(.removed, into: id)
            stack.append(contentsOf: children(id))
        }
        let slot = Int(aux[Int(folder)])
        let allocated = allocatedSizes[Int(folder)], logical = logicalSizes[Int(folder)], below = descendantCounts[slot]
        for node in ancestors(folder) {
            let i = Int(node)
            allocatedSizes[i] -= allocated
            logicalSizes[i] -= logical
            descendantCounts[Int(aux[i])] -= below
        }
        firstChildren[slot] = 0
        childCounts[slot] = 0
        var f = flags(folder).subtracting(.notRead)
        if notRead { f.insert(.notRead) }
        flagBits[Int(folder)] = f.rawValue
        var ids = [folder]
        for var batch in batches {
            batch.parent = ids[Int(batch.parent)]
            ids.append(contentsOf: append(batch))
        }
    }

    /// The node at a path below the root, given as names; nil when there is none.
    public func node(at components: some Sequence<some StringProtocol>) -> NodeID? {
        var id: NodeID = 0
        for component in components {
            guard let child = children(id).first(where: {
                !flags($0).contains(.removed) && names.bytes(at: nameOffsets[Int($0)]).elementsEqual(component.utf8)
            })
            else { return nil }
            id = child
        }
        return id
    }
}

/// A file as plain values, for the duplicate finders.
public struct FileRecord: Sendable, Equatable {
    public var id: NodeID
    public var path: String
    public var flags: NodeFlags
    public var allocated: UInt64
    public var logical: UInt64
}

extension Tree {
    /// Regular files below `root` of at least `minSize` bytes. Files and folders with any of the `excluding` flags are
    /// left out, and a folder is entered only if `enter` accepts its path.
    public func files(under root: NodeID = 0, minSize: UInt64, excluding: NodeFlags,
                      enter: (String) -> Bool) -> [FileRecord] {
        var result: [FileRecord] = []
        var stack = [(root, path(root))]
        while let (folder, folderPath) = stack.popLast() {
            let prefix = folderPath.hasSuffix("/") ? folderPath : folderPath + "/"
            for id in children(folder) {
                let flags = flags(id)
                guard flags.isDisjoint(with: excluding) else { continue }
                if flags.isFolder {
                    let childPath = prefix + name(id)
                    if enter(childPath) { stack.append((id, childPath)) }
                } else if flags.kind == .file && logical(id) >= minSize {
                    result.append(FileRecord(id: id, path: prefix + name(id), flags: flags, allocated: allocated(id),
                                             logical: logical(id)))
                }
            }
        }
        return result
    }
}
