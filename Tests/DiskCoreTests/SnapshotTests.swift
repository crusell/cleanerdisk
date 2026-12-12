import Foundation
import Testing
@testable import DiskCore

@Suite struct SnapshotTests {
    let geometry = SunburstGeometry(radius: 400)

    @Test func firstRingCoversTheFullTurn() {
        let snapshot = smallTree().snapshot(focus: 0, geometry: geometry)
        let ring = snapshot.arcs(ring: 1)
        #expect(ring.first?.start == 0)
        #expect(abs(ring.last!.end - 2 * .pi) < 1e-9)
        for (a, b) in zip(ring, ring.dropFirst()) { #expect(abs(a.end - b.start) < 1e-12) }
        // a (180) then c (20); the empty folder d gets no slice.
        #expect(ring.map(\.id) == [1, 2])
        #expect(abs((ring.first!.end - ring.first!.start) - 2 * .pi * 0.9) < 1e-9)
    }

    @Test func childrenStayInsideTheirParentAndKeepItsHue() {
        let tree = SyntheticTree.make(nodes: 50_000)
        let snapshot = tree.snapshot(focus: 0, geometry: geometry)
        let byID = Dictionary(snapshot.arcs.filter { !$0.isSmallerItems }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for arc in snapshot.arcs where arc.ring > 1 {
            let parentID = arc.isSmallerItems ? arc.id : tree.parent(arc.id)
            let parent = try! #require(byID[parentID])
            #expect(parent.ring == arc.ring - 1)
            #expect(arc.start >= parent.start - 1e-9 && arc.end <= parent.end + 1e-9)
            if !arc.isSmallerItems { #expect(arc.colour == parent.colour) }
        }
    }

    @Test func ringsAreInAngleOrderAndCapped() {
        let snapshot = SyntheticTree.make(nodes: 50_000).snapshot(focus: 0, geometry: geometry)
        #expect(snapshot.ringStarts.count == geometry.rings + 1)
        for ring in 1...geometry.rings {
            let arcs = snapshot.arcs(ring: ring)
            #expect(arcs.allSatisfy { Int($0.ring) == ring })
            for (a, b) in zip(arcs, arcs.dropFirst()) { #expect(a.end <= b.start + 1e-9) }
        }
    }

    @Test func narrowSlicesMergeIntoSmallerItems() {
        let tree = Tree(rootName: "r")
        var batch = DirBatch(parent: 0)
        batch.append(name: "big", flags: [], allocated: 1_000_000)
        for i in 0..<1000 { batch.append(name: "small \(i)", flags: [], allocated: 10) }
        tree.append(batch)
        let snapshot = tree.snapshot(focus: 0, geometry: geometry)
        let ring = snapshot.arcs(ring: 1)
        #expect(ring.count == 2)
        #expect(ring[ring.startIndex].id == 1)
        let rest = ring[ring.startIndex + 1]
        #expect(rest.isSmallerItems && rest.id == 0 && rest.colour == Arc.grey)
        #expect(abs(rest.end - 2 * .pi) < 1e-9)
        // Every drawn slice is at least minArc wide at its middle.
        for arc in snapshot.arcs where !arc.isSmallerItems {
            #expect((arc.end - arc.start) * geometry.midRadius(ring: Int(arc.ring)) >= geometry.minArc - 1e-9)
        }
    }

    @Test func largestFirstAndColoursByRank() {
        let tree = Tree(rootName: "r")
        var batch = DirBatch(parent: 0)
        for (i, size) in [5, 50, 20, 10, 40, 30, 15, 25, 35, 45].enumerated() {
            batch.append(name: "f\(i)", flags: [], allocated: UInt64(size) * 1000)
        }
        tree.append(batch)
        let ring = tree.snapshot(focus: 0, geometry: geometry).arcs(ring: 1)
        #expect(ring.map { tree.allocated($0.id) / 1000 } == [50, 45, 40, 35, 30, 25, 20, 15, 10, 5])
        #expect(ring.map(\.colour) == [0, 1, 2, 3, 4, 5, 6, 7, 0, 1])
    }

    @Test func depthStopsAtTheRingCount() {
        // A chain of folders ten deep with one file at the bottom.
        let tree = Tree(rootName: "r")
        var parent: NodeID = 0
        for depth in 0..<10 {
            var batch = DirBatch(parent: parent)
            batch.append(name: "level \(depth)", flags: .folder)
            if depth == 9 { batch.append(name: "file", flags: [], allocated: 4096) }
            parent = tree.append(batch).lowerBound
        }
        var last = DirBatch(parent: parent)
        last.append(name: "deep", flags: [], allocated: 4096)
        tree.append(last)
        let snapshot = tree.snapshot(focus: 0, geometry: SunburstGeometry(radius: 400, rings: 6))
        #expect(snapshot.arcs.count == 6)
        #expect(snapshot.arcs.map(\.ring) == [1, 2, 3, 4, 5, 6])
        // Focusing lower shows what is below.
        #expect(tree.snapshot(focus: 6, geometry: geometry).arcs.count == 6)
    }

    @Test func fileFocusHasNoArcs() {
        #expect(smallTree().snapshot(focus: 2, geometry: geometry).arcs.isEmpty)
    }

    @Test func emptyFocusHasNoArcs() {
        let snapshot = smallTree().snapshot(focus: 3, geometry: geometry)
        #expect(snapshot.arcs.isEmpty)
        #expect(snapshot.rows.isEmpty)
        #expect(snapshot.ringStarts == Array(repeating: 0, count: geometry.rings + 1))
        #expect(snapshot.hit(x: 0, y: -200) == nil)
    }

    @Test func rowsAndBreadcrumb() {
        let snapshot = smallTree().snapshot(focus: 1, geometry: geometry, rowLimit: 2)
        #expect(snapshot.rows.map(\.name) == ["x", "y"])
        #expect(snapshot.childCount == 3)
        #expect(snapshot.breadcrumb.map(\.name) == ["/Volumes/Test", "a"])
        #expect(snapshot.focusSize == 180)
        let b = smallTree().snapshot(focus: 6, geometry: geometry)
        #expect(b.rows.first == ListRow(id: 7, name: "z", allocated: 30, logical: 25, items: 0, flags: .hidden))
    }
}

@Suite struct HitTests {
    let geometry = SunburstGeometry(radius: 400)

    func point(angle: Double, radius: Double) -> (Double, Double) {
        (sin(angle) * radius, -cos(angle) * radius)
    }

    @Test func everyArcIsFoundAtItsMiddle() {
        let snapshot = SyntheticTree.make(nodes: 50_000).snapshot(focus: 0, geometry: geometry)
        for (i, arc) in snapshot.arcs.enumerated() {
            let (x, y) = point(angle: (arc.start + arc.end) / 2, radius: geometry.midRadius(ring: Int(arc.ring)))
            #expect(snapshot.hit(x: x, y: y) == .arc(i))
        }
    }

    @Test func centreGapsAndOutside() {
        let snapshot = smallTree().snapshot(focus: 0, geometry: geometry)
        #expect(snapshot.hit(x: 0, y: 0) == .centre)
        #expect(snapshot.hit(x: geometry.centreRadius - 1, y: 0) == .centre)
        #expect(snapshot.hit(x: 0, y: -geometry.radius - 1) == nil)
        // Ring 3 only holds b's child z; most of that ring is empty.
        let (x, y) = point(angle: 1.9 * .pi, radius: geometry.midRadius(ring: 3))
        #expect(snapshot.hit(x: x, y: y) == nil)
    }

    @Test func clockwiseFromTwelve() {
        let snapshot = smallTree().snapshot(focus: 0, geometry: geometry)
        let r = geometry.midRadius(ring: 1)
        // a holds 90 % from twelve o'clock clockwise; c the last 10 %.
        guard case .arc(let right) = snapshot.hit(x: r, y: 0) else { Issue.record("no hit"); return }
        #expect(snapshot.arcs[right].id == 1)
        let (x, y) = point(angle: 1.95 * .pi, radius: r)
        guard case .arc(let last) = snapshot.hit(x: x, y: y) else { Issue.record("no hit"); return }
        #expect(snapshot.arcs[last].id == 2)
    }
}
