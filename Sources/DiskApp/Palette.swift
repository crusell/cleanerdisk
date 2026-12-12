import AppKit
import DiskCore

/// Slice colours (PLAN 2.4): eight hues by size rank, lighter per ring, files a little greyer, "smaller items" grey.
nonisolated enum Palette {
    /// sRGB, chosen to sit calmly together in light and dark.
    private static let hues: [SIMD3<Float>] = [
        [0.09, 0.55, 0.60],  // teal
        [0.93, 0.56, 0.22],  // orange
        [0.29, 0.50, 0.85],  // blue
        [0.56, 0.42, 0.82],  // violet
        [0.30, 0.64, 0.42],  // green
        [0.84, 0.38, 0.55],  // rose
        [0.80, 0.66, 0.24],  // ochre
        [0.40, 0.48, 0.68],  // slate
    ]

    static func colour(for arc: Arc, dark: Bool) -> SIMD4<Float> {
        let ring = Float(arc.ring - 1)
        if arc.isSmallerItems || arc.flags.contains(.notRead) {
            let grey: Float = dark ? 0.36 + 0.03 * ring : 0.80 - 0.01 * ring
            return SIMD4(grey, grey, grey, 1)
        }
        var rgb = hues[Int(arc.colour) % hues.count]
        if dark { rgb *= 0.88 }
        if !arc.flags.isFolder {
            let luma = (rgb * SIMD3(0.3, 0.59, 0.11)).sum()
            rgb = rgb + (SIMD3(repeating: luma) - rgb) * 0.3
        }
        rgb = rgb + (SIMD3(repeating: 1) - rgb) * min(ring * (dark ? 0.09 : 0.12), 0.6)
        return SIMD4(rgb, 1)
    }
}
