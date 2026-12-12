// CleanerDisk app icon + logo. Regenerate with: swift design/icon/render.swift [output-dir]
// Copied from CleanerSnap's renderer; only colours and glyph differ. Sibling of CleanerShot's, CleanerEdit's, CleanerSharing's
// and CleanerSnap's icons: same squircle, lighting, white strokes, one glass pane, one glossy accent.
// Writes AppIcon.icns, preview.png, logo.png, logo@2x.png and web-512.png next to this script (or into output-dir).
// Draws in a 1024-unit space (y down), body 824x824 per Apple's macOS icon grid.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: srgb, components: [
        CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, a,
    ])!
}

func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: srgb, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
}

func squircle(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath
}

extension CGContext {
    func scoped(_ body: () -> Void) { saveGState(); body(); restoreGState() }

    func linear(_ g: CGGradient, _ a: CGPoint, _ b: CGPoint) {
        drawLinearGradient(g, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    func radial(_ g: CGGradient, _ c: CGPoint, _ r: CGFloat) {
        drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [.drawsAfterEndLocation])
    }
}

/// A point at `angle` degrees clockwise from twelve o'clock (y down).
func polar(_ c: CGPoint, _ r: CGFloat, _ degrees: CGFloat) -> CGPoint {
    let a = degrees * .pi / 180
    return CGPoint(x: c.x + r * sin(a), y: c.y - r * cos(a))
}

/// An annular sector from `a0` to `a1` degrees, clockwise.
func sector(_ c: CGPoint, _ inner: CGFloat, _ outer: CGFloat, _ a0: CGFloat, _ a1: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let steps = max(8, Int(abs(a1 - a0) / 2))
    path.move(to: polar(c, outer, a0))
    for i in 1...steps { path.addLine(to: polar(c, outer, a0 + (a1 - a0) * CGFloat(i) / CGFloat(steps))) }
    for i in (0...steps).reversed() { path.addLine(to: polar(c, inner, a0 + (a1 - a0) * CGFloat(i) / CGFloat(steps))) }
    path.closeSubpath()
    return path
}

func render(_ px: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(px) / 1024
    ctx.translateBy(x: 0, y: CGFloat(px))
    ctx.scaleBy(x: s, y: -s)
    func shadow(_ dy: CGFloat, _ blur: CGFloat, _ alpha: CGFloat) {
        ctx.setShadow(offset: CGSize(width: 0, height: -dy * s), blur: blur * s, color: rgb(0x000000, alpha))
    }

    let small = px <= 32       // 16 and 32 px: bolder glyph, no fine detail
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = squircle(body, 185.4)

    // Standard macOS icon drop shadow.
    ctx.scoped {
        shadow(10, 22, 0.32)
        ctx.addPath(shape); ctx.setFillColor(rgb(0x064A5A)); ctx.fillPath()
    }

    // Body: teal, top left to bottom right, with a soft top-left glow and bottom shade.
    ctx.scoped {
        ctx.addPath(shape); ctx.clip()
        ctx.linear(gradient([(0, rgb(0x0FA3A3)), (0.5, rgb(0x0A7C86)), (1, rgb(0x075E73))]),
                   CGPoint(x: 140, y: 100), CGPoint(x: 884, y: 924))
        ctx.radial(gradient([(0, rgb(0xFFFFFF, 0.30)), (1, rgb(0xFFFFFF, 0))]), CGPoint(x: 260, y: 130), 620)
        ctx.linear(gradient([(0, rgb(0x03303C, 0)), (1, rgb(0x03303C, 0.28))]),
                   CGPoint(x: 0, y: 560), CGPoint(x: 0, y: 924))
        // Glass rim light.
        ctx.addPath(shape); ctx.setLineWidth(small ? 20 : 9); ctx.replacePathWithStrokedPath(); ctx.clip()
        ctx.linear(gradient([(0, rgb(0xFFFFFF, 0.7)), (0.45, rgb(0xFFFFFF, 0.06)), (1, rgb(0xFFFFFF, 0.3))]),
                   CGPoint(x: 0, y: 100), CGPoint(x: 0, y: 924))
    }

    // A disk map's ring (white) with a slice taken out at the upper right (orange), above the collector (glass).
    // Small sizes: ring and slice only, bolder and larger.
    let centre = CGPoint(x: 500, y: small ? 530 : 540)
    let outer: CGFloat = small ? 320 : 262
    let lw: CGFloat = px <= 16 ? 128 : small ? 104 : 64
    let gapFrom: CGFloat = 12, gapTo: CGFloat = 82   // degrees clockwise from twelve o'clock: 70 degrees

    // Floating glass pane: the collector, a tray low in the tile behind the ring's lower edge.
    if !small {
        let rect = CGRect(x: 252, y: 690, width: 520, height: 150)
        let pane = squircle(rect, 56)
        ctx.scoped {   // shadow only, under a translucent sheet
            ctx.addRect(CGRect(x: 0, y: 0, width: 1024, height: 1024)); ctx.addPath(pane); ctx.clip(using: .evenOdd)
            shadow(16, 36, 0.3)
            ctx.addPath(pane); ctx.setFillColor(rgb(0x000000)); ctx.fillPath()
        }
        ctx.scoped {
            ctx.addPath(pane); ctx.clip()
            ctx.linear(gradient([(0, rgb(0xFFFFFF, 0.42)), (1, rgb(0xFFFFFF, 0.10))]),
                       CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY))
            ctx.addPath(pane); ctx.setLineWidth(8); ctx.replacePathWithStrokedPath(); ctx.clip()
            ctx.linear(gradient([(0, rgb(0xFFFFFF, 0.95)), (0.6, rgb(0xFFFFFF, 0.15)), (1, rgb(0xFFFFFF, 0.45))]),
                       CGPoint(x: 0, y: rect.minY), CGPoint(x: 0, y: rect.maxY))
        }
    }

    // The ring, short by the gap, and a dot at the centre for the next level.
    ctx.scoped {
        shadow(small ? 0 : 10, small ? 0 : 22, 0.28)
        ctx.addPath(sector(centre, outer - lw, outer, gapTo, 360 + gapFrom))
        if !small { ctx.addEllipse(in: CGRect(x: centre.x - 40, y: centre.y - 40, width: 80, height: 80)) }
        ctx.setFillColor(rgb(0xFFFFFF)); ctx.fillPath()
    }

    // The slice: fits the gap exactly, lifted out along its radius and turned a little.
    let lift: CGFloat = small ? 44 : 56
    let mid = (gapFrom + gapTo) / 2
    let moved = polar(centre, lift, mid)
    var t = CGAffineTransform(translationX: moved.x, y: moved.y).rotated(by: 6 * .pi / 180)
        .translatedBy(x: -centre.x, y: -centre.y)
    let slice = sector(centre, outer - lw, outer, gapFrom, gapTo).copy(using: &t)!
    let box = slice.boundingBoxOfPath
    ctx.scoped {
        shadow(small ? 0 : 12, small ? 0 : 24, 0.35)
        ctx.addPath(slice); ctx.setFillColor(rgb(0xFF8A1F)); ctx.fillPath()
    }
    ctx.scoped {
        ctx.addPath(slice); ctx.clip()
        ctx.linear(gradient([(0, rgb(0xFFB04A)), (1, rgb(0xFF7A1A))]),
                   CGPoint(x: 0, y: box.minY), CGPoint(x: 0, y: box.maxY))
        if !small {
            // Specular highlight along the outer edge + rim.
            ctx.scoped {
                var th = t
                let hl = sector(centre, outer - 26, outer - 8, gapFrom + 4, gapTo - 4).copy(using: &th)!
                ctx.addPath(hl); ctx.clip()
                ctx.linear(gradient([(0, rgb(0xFFFFFF, 0.6)), (1, rgb(0xFFFFFF, 0))]),
                           CGPoint(x: 0, y: box.minY), CGPoint(x: 0, y: box.maxY))
            }
            ctx.addPath(slice); ctx.setLineWidth(8); ctx.replacePathWithStrokedPath(); ctx.clip()
            ctx.linear(gradient([(0, rgb(0xFFFFFF, 0.55)), (0.5, rgb(0xFFFFFF, 0)), (1, rgb(0xFFFFFF, 0.25))]),
                       CGPoint(x: 0, y: box.minY), CGPoint(x: 0, y: box.maxY))
        }
    }
    return ctx.makeImage()!
}

func write(_ image: CGImage, _ url: URL) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    precondition(CGImageDestinationFinalize(dest), "failed to write \(url.path)")
}

let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let out = CommandLine.arguments.count > 1 ? URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true) : here
let fm = FileManager.default
try fm.createDirectory(at: out, withIntermediateDirectories: true)

// The app has no asset catalog: build AppIcon.icns from a temporary iconset; scripts/bundle.sh copies it.
let iconset = fm.temporaryDirectory.appendingPathComponent("CleanerDisk-\(getpid())/AppIcon.iconset")
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: iconset.deletingLastPathComponent()) }
for pt in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        write(render(pt * scale), iconset.appendingPathComponent("icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"))
    }
}
let icns = out.appendingPathComponent("AppIcon.icns")
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", "-o", icns.path, iconset.path]
try iconutil.run()
iconutil.waitUntilExit()
precondition(iconutil.terminationStatus == 0, "iconutil failed")

write(render(1024), out.appendingPathComponent("preview.png"))
// In-app logo (README, About window): 256 pt at 1x and 2x.
write(render(256), out.appendingPathComponent("logo.png"))
let large = render(512)
write(large, out.appendingPathComponent("logo@2x.png"))
// For the website.
write(large, out.appendingPathComponent("web-512.png"))
print("Wrote AppIcon.icns, preview.png, logo.png, logo@2x.png and web-512.png to \(out.path)")
