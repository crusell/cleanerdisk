import DiskCore
import simd

/// The instances of one change of focus (PLAN 2.4): a zoom in or out when the old and new focus are related through
/// a drawn slice, else a cross-fade. Static drawing is the same with `old` nil.
nonisolated enum Transition: Equatable {
    case none, zoomIn, zoomOut, fade

    static let tau = Float.pi * 2

    static func geometry(_ arc: Arc) -> SIMD4<Float> {
        SIMD4(Float(arc.start), Float(arc.end), Float(arc.ring) - 1, Float(arc.ring))
    }

    /// Ring and angles of the slice that becomes, or was, the centre.
    private struct Window {
        var ring: Float, start: Float, end: Float
        init(_ arc: Arc) { ring = Float(arc.ring); start = Float(arc.start); end = Float(arc.end) }
        /// Geometry seen from the inner focus to geometry seen from the outer one.
        func outward(_ g: SIMD4<Float>) -> SIMD4<Float> {
            let k = (end - start) / Transition.tau
            return SIMD4(start + g.x * k, start + g.y * k, g.z + ring, g.w + ring)
        }
        func inward(_ g: SIMD4<Float>) -> SIMD4<Float> {
            let k = Transition.tau / max(end - start, 1e-6)
            return SIMD4((g.x - start) * k, (g.y - start) * k, g.z - ring, g.w - ring)
        }
        /// The slice or something drawn inside it.
        func contains(_ g: SIMD4<Float>) -> Bool { g.w >= ring && g.x >= start - 1e-4 && g.y <= end + 1e-4 }
    }

    static func kind(from old: MapSnapshot?, to new: MapSnapshot, reduceMotion: Bool) -> Transition {
        guard let old, old.focus != new.focus else { return .none }
        if reduceMotion { return .fade }
        if old.arcs.contains(where: { $0.id == new.focus && !$0.isSmallerItems }) { return .zoomIn }
        if new.arcs.contains(where: { $0.id == old.focus && !$0.isSmallerItems }) { return .zoomOut }
        return .fade
    }

    /// Old slices (leaving) first, then the new snapshot's slices.
    static func instances(from old: MapSnapshot?, to new: MapSnapshot, kind: Transition,
                          colour: (Arc) -> SIMD4<Float>) -> [ArcInstance] {
        var out: [ArcInstance] = []
        out.reserveCapacity(new.arcs.count + (kind == .none ? 0 : old?.arcs.count ?? 0))
        let rings = Float(new.geometry.rings)
        func instance(_ arc: Arc, from: SIMD4<Float>, to: SIMD4<Float>, alpha: SIMD2<Float>, index: Int?) -> ArcInstance {
            // Collected slices are striped and dimmed (PLAN 2.7).
            let collected = arc.flags.contains(.collected)
            var rgba = colour(arc)
            if collected { rgba = simd_mix(rgba, SIMD4(0.5, 0.5, 0.5, rgba.w), SIMD4(repeating: 0.5)) }
            return ArcInstance(from: from, to: to, colour: rgba, alpha: alpha,
                        style: arc.flags.contains(.notRead) || collected ? ArcInstance.striped : 0,
                        index: index.map(UInt32.init) ?? ArcInstance.none)
        }
        if kind != .none, let old {
            let window: Window? = switch kind {
            case .zoomIn: old.arcs.first { $0.id == new.focus && !$0.isSmallerItems }.map(Window.init)
            case .zoomOut: new.arcs.first { $0.id == old.focus && !$0.isSmallerItems }.map(Window.init)
            default: nil
            }
            for arc in old.arcs {
                let g = geometry(arc)
                var to = g
                if let window {
                    if kind == .zoomIn, window.contains(g) { to = window.inward(g) }
                    if kind == .zoomOut { to = window.outward(g) }
                }
                out.append(instance(arc, from: g, to: to, alpha: [1, 0], index: nil))
            }
            for (i, arc) in new.arcs.enumerated() {
                let g = geometry(arc)
                var from = g, alpha: SIMD2<Float> = [0, 1]
                if let window {
                    if kind == .zoomIn {
                        from = window.outward(g)
                        alpha = [from.z >= rings ? 0 : 1, 1]
                    } else if window.contains(g) {
                        from = window.inward(g)
                        alpha = [1, 1]
                    }
                }
                out.append(instance(arc, from: from, to: g, alpha: alpha, index: i))
            }
        } else {
            for (i, arc) in new.arcs.enumerated() {
                let g = geometry(arc)
                out.append(instance(arc, from: g, to: g, alpha: [1, 1], index: i))
            }
        }
        return out
    }
}
