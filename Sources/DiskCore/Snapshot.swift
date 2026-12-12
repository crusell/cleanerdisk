import Foundation

/// Sizes of the sunburst in points. Ring 0 is the centre disc; rings 1...rings go outward, each one level deeper.
public struct SunburstGeometry: Sendable, Equatable {
    public var radius: Double
    public var rings: Int
    /// Slices narrower than this at their ring's middle are merged into "smaller items".
    public var minArc: Double

    public init(radius: Double, rings: Int = 6, minArc: Double = 1.5) {
        self.radius = radius
        self.rings = rings
        self.minArc = minArc
    }

    /// The centre disc is one and a half rings wide.
    public var ringWidth: Double { radius / (Double(rings) + 1.5) }
    public var centreRadius: Double { 1.5 * ringWidth }
    public func innerRadius(ring: Int) -> Double { centreRadius + Double(ring - 1) * ringWidth }
    public func midRadius(ring: Int) -> Double { innerRadius(ring: ring) + ringWidth / 2 }
}

/// One slice. Angles are radians clockwise from twelve o'clock.
public struct Arc: Sendable, Equatable {
    /// Hue for slices that have none: "smaller items".
    public static let grey: UInt8 = 255

    /// The node; for "smaller items", the folder whose small children it stands for.
    public var id: NodeID
    public var ring: UInt8
    /// One of eight hues, by size rank among the focus's children; descendants keep it.
    public var colour: UInt8
    /// The node's flags; none for "smaller items".
    public var flags: NodeFlags
    public var start: Double
    public var end: Double
    /// Allocated bytes the slice stands for; for "smaller items", the sum of the small children.
    public var size: UInt64

    public var isSmallerItems: Bool { colour == Arc.grey }
}

public struct ListRow: Sendable, Equatable {
    public var id: NodeID
    public var name: String
    public var allocated: UInt64
    /// Length in bytes; what a file in the cloud would take once downloaded.
    public var logical: UInt64
    public var items: UInt32
    public var flags: NodeFlags
}

public struct Crumb: Sendable, Equatable {
    public var id: NodeID
    public var name: String
}

/// Everything the map and the list need for one focus, as plain values.
public struct MapSnapshot: Sendable {
    public enum Hit: Equatable, Sendable {
        case centre
        case arc(Int)
    }

    public var generation: UInt64
    public var focus: NodeID
    public var focusSize: UInt64
    public var geometry: SunburstGeometry
    /// Ring by ring, in angle order within a ring.
    public var arcs: [Arc]
    /// `arcs[ringStarts[k - 1] ..< ringStarts[k]]` is ring k.
    public var ringStarts: [Int]
    /// The focus's children, largest first, up to the row limit.
    public var rows: [ListRow]
    public var childCount: Int
    /// From the root to the focus.
    public var breadcrumb: [Crumb]

    public func arcs(ring: Int) -> ArraySlice<Arc> { arcs[ringStarts[ring - 1]..<ringStarts[ring]] }

    /// What is under a point given relative to the centre, y down.
    public func hit(x: Double, y: Double) -> Hit? {
        let r = (x * x + y * y).squareRoot()
        if r < geometry.centreRadius { return .centre }
        let ring = Int((r - geometry.centreRadius) / geometry.ringWidth) + 1
        guard ring <= geometry.rings else { return nil }
        var angle = atan2(x, -y)
        if angle < 0 { angle += 2 * .pi }
        // The last arc in the ring that starts at or before the angle.
        var lo = ringStarts[ring - 1], hi = ringStarts[ring]
        while lo < hi {
            let mid = (lo + hi) / 2
            if arcs[mid].start <= angle { lo = mid + 1 } else { hi = mid }
        }
        let i = lo - 1
        guard i >= ringStarts[ring - 1], angle < arcs[i].end else { return nil }
        return .arc(i)
    }
}

extension Tree {
    /// Lays out the shown part of the tree. Visits only folders whose slices are drawn, and in each of those only the
    /// children wide enough to draw; the rest is summed into one "smaller items" slice.
    public func snapshot(focus: NodeID, geometry: SunburstGeometry, rowLimit: Int = 500, generation: UInt64 = 0)
        -> MapSnapshot {
        var layout = Layout(tree: self, geometry: geometry)
        layout.place(folder: focus, ring: 1, from: 0, to: 2 * .pi, colour: nil)
        let arcs = Array(layout.rings.joined())
        let starts = layout.rings.reduce(into: [0]) { $0.append($0.last! + $1.count) }

        // A full sort of the focus's children; fine for folders up to tens of thousands of entries.
        let children = self.children(focus).filter { !flags($0).contains(.removed) }
            .map { (size: allocated($0), id: $0) }.sorted(by: largestFirst)
        let rows = children.prefix(rowLimit).map {
            ListRow(id: $0.id, name: name($0.id), allocated: $0.size, logical: logical($0.id), items: descendants($0.id), flags: flags($0.id))
        }
        let crumbs = ancestors(focus).reversed().map { Crumb(id: $0, name: name($0)) }
        return MapSnapshot(generation: generation, focus: focus, focusSize: allocated(focus), geometry: geometry,
                           arcs: arcs, ringStarts: starts, rows: rows, childCount: children.count, breadcrumb: crumbs)
    }
}

private struct Layout {
    let tree: Tree
    let geometry: SunburstGeometry
    var rings: [[Arc]]
    /// Reused per ring for the children that are wide enough.
    var scratch: [[(size: UInt64, id: NodeID)]]

    init(tree: Tree, geometry: SunburstGeometry) {
        self.tree = tree
        self.geometry = geometry
        rings = Array(repeating: [], count: geometry.rings)
        scratch = Array(repeating: [], count: geometry.rings)
    }

    /// Places a folder's children in ring `ring` across the given angles.
    mutating func place(folder: NodeID, ring: Int, from a0: Double, to a1: Double, colour: UInt8?) {
        let total = tree.allocated(folder)
        guard total > 0, ring <= geometry.rings, tree.flags(folder).isFolder else { return }
        let span = a1 - a0
        // Smallest size that still gets geometry.minArc points at this ring's middle.
        let threshold = geometry.minArc * Double(total) / (span * geometry.midRadius(ring: ring))
        // Taken out while in use so that appending does not copy it.
        var wide = scratch[ring - 1]
        scratch[ring - 1] = []
        wide.removeAll(keepingCapacity: true)
        for child in tree.children(folder) {
            let size = tree.allocated(child)
            if size > 0, Double(size) >= threshold, !tree.flags(child).contains(.removed) { wide.append((size, child)) }
        }
        wide.sort(by: tree.largestFirst)

        var sum: UInt64 = 0
        for (rank, (size, child)) in wide.enumerated() {
            let start = a0 + span * Double(sum) / Double(total)
            sum += size
            let end = a0 + span * Double(sum) / Double(total)
            let flags = tree.flags(child)
            let hue = colour ?? UInt8(rank % 8)
            rings[ring - 1].append(Arc(id: child, ring: UInt8(ring), colour: hue, flags: flags, start: start, end: end,
                                           size: size))
            if flags.isFolder { place(folder: child, ring: ring + 1, from: start, to: end, colour: hue) }
        }
        if sum < total {
            rings[ring - 1].append(Arc(id: folder, ring: UInt8(ring), colour: Arc.grey, flags: [],
                                       start: a0 + span * Double(sum) / Double(total), end: a1, size: total - sum))
        }
        scratch[ring - 1] = wide
    }
}
