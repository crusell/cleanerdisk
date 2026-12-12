import CoreGraphics
import Darwin
import DiskCore
import Foundation
import ImageIO
import Vision

/// A feature print stored at 8 bits per element: value ≈ Float(q) * scale.
public struct QuantisedPrint: Sendable {
    public var values: [Int8]
    public var scale: Float

    public init(_ floats: [Float]) {
        let peak = floats.map(abs).max() ?? 0
        let scale: Float = peak > 0 ? peak / 127 : 1
        self.scale = scale
        values = floats.map { Int8(($0 / scale).rounded()) }
    }

    public init(values: [Int8], scale: Float) {
        self.values = values
        self.scale = scale
    }

    /// Euclidean distance, the measure Vision uses for these prints.
    public func distance(to other: QuantisedPrint) -> Float {
        precondition(values.count == other.values.count)
        var sum: Float = 0
        values.withUnsafeBufferPointer { a in
            other.values.withUnsafeBufferPointer { b in
                for i in 0..<a.count {
                    let d = Float(a[i]) * scale - Float(b[i]) * other.scale
                    sum += d * d
                }
            }
        }
        return sum.squareRoot()
    }
}

/// What the pipeline knows about one photo after reading it.
public struct Photo: Sendable {
    public var path: String
    public var size: UInt64
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var captureDate: Date
    /// 64-bit difference hash of a 9 × 8 greyscale copy.
    public var hash: UInt64
    public var print: QuantisedPrint

    public var pixels: Int { pixelWidth * pixelHeight }

    public init(path: String, size: UInt64, pixelWidth: Int, pixelHeight: Int, captureDate: Date, hash: UInt64, print: QuantisedPrint) {
        self.path = path
        self.size = size
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.captureDate = captureDate
        self.hash = hash
        self.print = print
    }
}

/// Reads one photo: thumbnail, pixel size, capture date, hash and feature print (PLAN 4.4 steps 1 to 3).
enum PhotoReader {
    static let thumbnailSide = 448

    /// True when the file is a regular file on this Mac right now. Dataless files and links are never opened (PLAN 4.7).
    static func isLocalRegularFile(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFREG && info.st_flags & UInt32(SF_DATALESS) == 0
    }

    struct Read {
        var photo: Photo
        var floats: [Float]
    }

    static func read(_ file: PhotoFile) async throws -> Read? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: file.path) as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailSide,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let observation = try await GenerateImageFeaturePrintRequest(SimilarPhotos.revision).perform(on: thumbnail)
        guard let floats = floats(of: observation) else { return nil }
        let photo = Photo(path: file.path, size: file.size, pixelWidth: width, pixelHeight: height,
                          captureDate: captureDate(properties) ?? creationDate(file.path), hash: differenceHash(thumbnail),
                          print: QuantisedPrint(floats))
        return Read(photo: photo, floats: floats)
    }

    static func floats(of observation: FeaturePrintObservation) -> [Float]? {
        guard observation.elementType == .float, observation.data.count == observation.elementCount * 4 else { return nil }
        return observation.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    static func captureDate(_ properties: [CFString: Any]) -> Date? {
        guard let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        return exifFormat.date(from: text)
    }

    private static let exifFormat: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return format
    }()

    static func creationDate(_ path: String) -> Date {
        var info = stat()
        guard lstat(path, &info) == 0 else { return .distantPast }
        let birth = info.st_birthtimespec
        return Date(timeIntervalSince1970: Double(birth.tv_sec) + Double(birth.tv_nsec) / 1e9)
    }

    /// dHash: each bit says whether a pixel is brighter than its right-hand neighbour in a 9 × 8 greyscale copy.
    static func differenceHash(_ image: CGImage) -> UInt64 {
        var pixels = [UInt8](repeating: 0, count: 9 * 8)
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: 9, height: 8, bitsPerComponent: 8, bytesPerRow: 9,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: 9, height: 8))
        }
        var hash: UInt64 = 0
        for y in 0..<8 {
            for x in 0..<8 where pixels[y * 9 + x] > pixels[y * 9 + x + 1] {
                hash |= 1 << UInt64(y * 8 + x)
            }
        }
        return hash
    }
}
