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
