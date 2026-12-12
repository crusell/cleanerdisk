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

    public func snapshot(focus: NodeID, geometry: SunburstGeometry, rowLimit: Int = 500) -> MapSnapshot {
        tree.snapshot(focus: focus, geometry: geometry, rowLimit: rowLimit, generation: generation)
    }

    public func path(_ id: NodeID) -> String { tree.path(id) }
}
