import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Draws a deterministic photo set with Core Graphics for the tests, the calibration and `--bench-photos` (PLAN 8).
/// Each scene is written as six copies that must group: original, half size, recompressed, HEIC, cropped 5 % and
/// brighter. Some scenes also get a second shot (half the shapes moved) and there are unrelated photos; neither may
/// join a group.
public enum PhotoFixture {
    public static let variants = ["original.jpg", "small.jpg", "recompressed.jpg", "copy.heic", "crop.jpg", "bright.jpg"]

    /// Writes the set into `folder` (created if needed), with the expected groups as file names in `expected.json`.
    /// Total photos: scenes × 6 + secondShots + unrelated.
    @discardableResult
    public static func make(in folder: String, scenes: Int, secondShots: Int, unrelated: Int, width: Int = 2048,
                            seed: UInt64 = 7) throws -> [[String]] {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let height = width * 3 / 4
        var groups: [[String]] = []
        let start = Date(timeIntervalSince1970: 1_714_557_600) // 1 May 2024

        for n in 0..<(scenes + unrelated) {
            var random = SplitMix(seed: seed &+ UInt64(n) &* 0x9E37)
            let scene = Scene(random: &random)
            let date = start.addingTimeInterval(Double(n) * 300) // 5 minutes apart: neighbours are time candidates
            let image = scene.draw(width: width, height: height, moved: false)
            let name = String(format: "p%04d", n)
            guard n < scenes else {
                try write(image, to: "\(folder)/\(name)-original.jpg", date: date)
                continue
            }
            try write(image, to: "\(folder)/\(name)-original.jpg", date: date)
            try write(resized(image, width / 2), to: "\(folder)/\(name)-small.jpg", date: date, quality: 0.85)
            try write(image, to: "\(folder)/\(name)-recompressed.jpg", date: date, quality: 0.35)
            try write(image, to: "\(folder)/\(name)-copy.heic", date: date, type: .heic, quality: 0.8)
            let crop = CGRect(x: width / 40, y: height / 40, width: width * 19 / 20, height: height * 19 / 20)
            try write(image.cropping(to: crop)!, to: "\(folder)/\(name)-crop.jpg", date: date)
            try write(brighter(image), to: "\(folder)/\(name)-bright.jpg", date: date)
            groups.append(variants.map { "\(name)-\($0)" })
            if n < secondShots {
                try write(scene.draw(width: width, height: height, moved: true), to: "\(folder)/\(name)-second.jpg",
                          date: date.addingTimeInterval(60))
            }
        }
        try JSONSerialization.data(withJSONObject: groups).write(to: URL(fileURLWithPath: folder + "/expected.json"))
        return groups
    }

    public static func expected(in folder: String) throws -> [[String]] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: folder + "/expected.json"))) as? [[String]] ?? []
    }

    private static func write(_ image: CGImage, to path: String, date: Date, type: UTType = .jpeg, quality: Double = 0.9) throws {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyy:MM:dd HH:mm:ss"
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality,
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: format.string(from: date)],
        ]
        guard let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, type.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    private static func context(_ width: Int, _ height: Int) -> CGContext {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    }

    private static func resized(_ image: CGImage, _ width: Int) -> CGImage {
        let height = image.height * width / image.width
        let context = context(width, height)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    /// An exposure shift: about a fifth of a stop of white over the whole picture.
    private static func brighter(_ image: CGImage) -> CGImage {
        let context = context(image.width, image.height)
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.draw(image, in: rect)
        context.setFillColor(CGColor(gray: 1, alpha: 0.12))
        context.fill(rect)
        return context.makeImage()!
    }

    /// A gradient sky, 5 to 18 shapes (discs, blocks, bars, rings) and dots for texture, all varied per scene.
    /// `moved` redraws it as another shot of the same scene: same sky and colours, every shape somewhere else.
    private struct Scene {
        struct Shape { var rect: CGRect; var color: CGColor; var kind: Int; var offset: CGPoint }
        var top: CGColor
        var bottom: CGColor
        var horizon: CGPoint
        var shapes: [Shape]
        var dots: Int
        var dotSize: CGFloat
        var dotSeed: UInt64

        init(random: inout SplitMix) {
            func color() -> CGColor { CGColor(srgbRed: random.unit(), green: random.unit(), blue: random.unit(), alpha: 1) }
            top = color()
            bottom = color()
            horizon = CGPoint(x: random.unit(), y: random.unit())
            shapes = (0..<(5 + Int(random.next() % 14))).map { _ in
                let size = CGSize(width: 0.05 + 0.4 * random.unit(), height: 0.05 + 0.4 * random.unit())
                return Shape(rect: CGRect(origin: CGPoint(x: random.unit() * 0.8, y: random.unit() * 0.8), size: size),
                             color: color(), kind: Int(random.next() % 4),
                             offset: CGPoint(x: random.unit() * 0.4 + 0.2, y: random.unit() * 0.4 + 0.2))
            }
            dots = 800 + Int(random.next() % 2500)
            dotSize = 2 + random.unit() * 14
            dotSeed = random.next()
        }

        func draw(width: Int, height: Int, moved: Bool) -> CGImage {
            let context = PhotoFixture.context(width, height)
            let w = CGFloat(width), h = CGFloat(height)
            let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [bottom, top] as CFArray, locations: nil)!
            context.drawLinearGradient(gradient, start: CGPoint(x: horizon.x * w, y: 0), end: CGPoint(x: (1 - horizon.x) * w, y: h), options: [])
            for shape in shapes {
                var rect = shape.rect
                if moved { rect = rect.offsetBy(dx: shape.offset.x, dy: -shape.offset.y) }
                rect = CGRect(x: rect.minX * w, y: rect.minY * h, width: rect.width * w, height: rect.height * h)
                context.setFillColor(shape.color)
                context.setStrokeColor(shape.color)
                context.setLineWidth(max(4, min(rect.width, rect.height) / 6))
                switch shape.kind {
                case 0: context.fillEllipse(in: rect)
                case 1: context.fill(rect)
                case 2: context.strokeLineSegments(between: [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY)])
                default: context.strokeEllipse(in: rect)
                }
            }
            var random = SplitMix(seed: dotSeed &+ (moved ? 1 : 0))
            for _ in 0..<dots {
                context.setFillColor(CGColor(gray: random.unit(), alpha: 0.4))
                let side = 1 + random.unit() * dotSize
                context.fill(CGRect(x: random.unit() * w, y: random.unit() * h, width: side, height: side))
            }
            return context.makeImage()!
        }
    }
}

/// A small seeded generator so fixtures are the same on every run.
struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func unit() -> CGFloat { CGFloat(next() >> 11) / CGFloat(1 << 53) }
}
