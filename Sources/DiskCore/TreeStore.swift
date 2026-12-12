import Foundation

/// The only owner of the tree (PLAN 3.3). Everything else gets plain values from it.
public actor TreeStore {
    private let tree: Tree
    /// Changes whenever the tree does; a snapshot carries the generation it was made from.
    public private(set) var generation: UInt64 = 0

    public init(rootName: String) {
        tree = Tree(rootName: rootName)
    }

    /// Takes over a tree built elsewhere, such as a synthetic one for a benchmark.
    public init(tree: sending Tree) {
        self.tree = tree
    }

    public var count: Int { tree.count }

    @discardableResult
    public func append(_ batch: DirBatch) -> Range<NodeID> {
        generation += 1
        return tree.append(batch)
    }

    /// The scanner's ingest: appends batches in order and flags folders that could not be read. Returns the first new id.
    @discardableResult
    public func append(contentsOf batches: [DirBatch], notRead: [NodeID] = []) -> NodeID {
        generation += 1
        let first = NodeID(tree.count)
        for batch in batches { tree.append(batch) }
        for id in notRead { tree.insert(.notRead, into: id) }
        return first
    }

    public func info(_ id: NodeID) -> NodeInfo {
        NodeInfo(name: tree.name(id), flags: tree.flags(id), allocated: tree.allocated(id), logical: tree.logical(id),
                 children: tree.children(id))
    }

    public func snapshot(focus: NodeID, geometry: SunburstGeometry, rowLimit: Int = 500) -> MapSnapshot {
        tree.snapshot(focus: focus, geometry: geometry, rowLimit: rowLimit, generation: generation)
    }

    public func path(_ id: NodeID) -> String { tree.path(id) }

    /// Several paths in one hop.
    public func paths(_ ids: [NodeID]) -> [String] { ids.map(tree.path) }

    public func name(_ id: NodeID) -> String { tree.name(id) }

    /// The node at a path under the root, if the scan has it (a drop from Finder or the list).
    public func id(forPath path: String) -> NodeID? {
        let root = tree.name(0)
        let prefix = root.hasSuffix("/") ? root : root + "/"
        guard path == root || path.hasPrefix(prefix) else { return nil }
        var node: NodeID = 0
        for part in path.dropFirst(root.count).split(separator: "/") {
            guard let child = tree.children(node).first(where: {
                !tree.flags($0).contains(.removed) && tree.name($0) == part
            }) else { return nil }
            node = child
        }
        return node
    }

    /// Marks nodes and everything inside them as collected (PLAN 2.7), or clears the mark.
    public func setCollected(_ ids: [NodeID], _ on: Bool) {
        generation += 1
        var stack = ids
        while let id = stack.popLast() {
            if on { tree.insert(.collected, into: id) } else { tree.clear(.collected, from: id) }
            stack.append(contentsOf: tree.children(id))
        }
    }

    /// Takes nodes out of the tree after a move to the Trash, or puts them back after Undo.
    public func setRemoved(_ ids: [NodeID], _ removed: Bool) {
        generation += 1
        for id in ids { tree.setRemoved(id, removed) }
    }

    /// Length of the files that are only in the cloud (dataless): not on this Mac, so outside the map's total
    /// (PLAN 4.7). Folders in the cloud are never listed, so what is inside them is not known and not counted.
    public func cloudBytes() -> UInt64 {
        var sum: UInt64 = 0
        for id in 0..<NodeID(tree.count) {
            let flags = tree.flags(id)
            if flags.contains(.dataless), !flags.isFolder, !flags.contains(.removed) { sum += tree.logical(id) }
        }
        return sum
    }

    /// Known space rows (PLAN 4.5). `rootPath` is the root's display path, such as "/" for the Data volume.
    public func knownPlaces(rootPath: String, context: HomeContext, now: Date = Date(),
                            minimumSize: UInt64 = KnownPlaces.minimumSize) -> [KnownMatch] {
        tree.knownPlaces(rootPath: rootPath, context: context, now: now, minimumSize: minimumSize)
    }

    /// Names of a folder's largest children, largest first, for "What is this?" (PLAN 4.8).
    public func largestChildNames(_ id: NodeID, limit: Int = 30) -> [String] {
        tree.children(id).sorted { tree.allocated($0) > tree.allocated($1) }.prefix(limit).map(tree.name)
    }

    /// Whether a node may go to the collector (PLAN 5), with the facts the tree knows filled in.
    public func safety(_ id: NodeID, rootPath: String, context: HomeContext, volume: Safety.Volume = .init(),
                       isRunningApp: Bool = false) -> Safety.Verdict {
        let item = Safety.Item(flags: tree.flags(id), itemCount: tree.descendants(id), isRunningApp: isRunningApp,
                               holdsNeverOffer: tree.holdsNeverOffer(id, rootPath: rootPath, context: context))
        return Safety.check(tree.displayPath(id, rootPath: rootPath), item, volume: volume, context: context)
    }
}

// MARK: Changes after the scan (PLAN 4.2)

extension TreeStore {
    /// Everything in the tree as batches, for `replaceChildren` of another store.
    public func batches() -> [DirBatch] { tree.batches() }

    /// Puts a new reading of a folder in place of what was below it.
    public func replaceChildren(of folder: NodeID, with batches: [DirBatch], notRead: Bool) {
        // A folder that went with an earlier re-read of its parent has nothing to update.
        guard !tree.flags(folder).contains(.removed) else { return }
        generation += 1
        tree.replaceChildren(of: folder, with: batches, notRead: notRead)
    }

    /// The node at a path relative to the root, such as "Music/Live"; nil when the tree has none.
    public func node(atRelativePath path: String) -> NodeID? {
        tree.node(at: path.split(separator: "/"))
    }

    /// See `Tree.files(under:minSize:excluding:enter:)`.
    public func files(under root: NodeID = 0, minSize: UInt64, excluding: NodeFlags,
                      enter: @Sendable (String) -> Bool) -> [FileRecord] {
        tree.files(under: root, minSize: minSize, excluding: excluding, enter: enter)
    }
}

/// One node as plain values.
public struct NodeInfo: Sendable, Equatable {
    public var name: String
    public var flags: NodeFlags
    public var allocated: UInt64
    public var logical: UInt64
    public var children: Range<NodeID>
}
