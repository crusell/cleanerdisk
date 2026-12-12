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
            if flags.contains(.dataless), !flags.isFolder { sum += tree.logical(id) }
        }
        return sum
    }

    /// Known space rows (PLAN 4.5). `rootPath` is the root's display path, such as "/" for the Data volume.
    public func knownPlaces(rootPath: String, context: HomeContext, now: Date = Date(),
                            minimumSize: UInt64 = KnownPlaces.minimumSize) -> [KnownMatch] {
        tree.knownPlaces(rootPath: rootPath, context: context, now: now, minimumSize: minimumSize)
    }

    /// Whether a node may go to the collector (PLAN 5), with the facts the tree knows filled in.
    public func safety(_ id: NodeID, rootPath: String, context: HomeContext, volume: Safety.Volume = .init(),
                       isRunningApp: Bool = false) -> Safety.Verdict {
        let item = Safety.Item(flags: tree.flags(id), itemCount: tree.descendants(id), isRunningApp: isRunningApp,
                               holdsNeverOffer: tree.holdsNeverOffer(id, rootPath: rootPath, context: context))
        return Safety.check(tree.displayPath(id, rootPath: rootPath), item, volume: volume, context: context)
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
