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
}

/// One node as plain values.
public struct NodeInfo: Sendable, Equatable {
    public var name: String
    public var flags: NodeFlags
    public var allocated: UInt64
    public var logical: UInt64
    public var children: Range<NodeID>
}
