import CoreGraphics
import CryptoKit
import DiskCore
import Foundation
import Vision

/// Entry points for the app: photos from a scanned tree, photos from an image in memory (the Photos library,
/// PLAN 4.10), and exact copies among photos, which belong in the Exact tab (PLAN 4.4).
extension SimilarPhotos {
    /// Eligible photos under the scope's folder, with the exact search's rules: `~/Library`, hidden items, packages,
    /// cloud roots and dataless files are left out. Each comes with its node, for the collector.
    public static func files(in store: TreeStore, scope: ExactScope) async -> [(file: PhotoFile, id: NodeID)] {
        guard !ExactScope.isInCloud(await store.path(scope.root)) else { return [] }
        return await store.files(under: scope.root, minSize: minimumSize, excluding: ExactScope.excluded, enter: scope.enters)
            .map { (PhotoFile(path: $0.path, size: $0.allocated, flags: $0.flags), $0.id) }
            .filter { isEligible($0.file) }
    }

    /// A photo from an image already in memory, such as a local Photos preview of about 448 px. `id` takes the place
    /// of the path. Same Vision revision and hash as files, so the same thresholds apply.
    public static func photo(from image: CGImage, id: String, pixelWidth: Int, pixelHeight: Int, captureDate: Date,
                             size: UInt64 = 0) async throws -> Photo? {
        let observation = try await GenerateImageFeaturePrintRequest(revision).perform(on: image)
        guard let floats = PhotoReader.floats(of: observation) else { return nil }
        return Photo(path: id, size: size, pixelWidth: pixelWidth, pixelHeight: pixelHeight, captureDate: captureDate,
                     hash: PhotoReader.differenceHash(image), print: QuantisedPrint(floats))
    }
}

/// Exact copies among photos. Only files whose size matches another's are read, whole, and only if they are on this
/// Mac (PLAN 4.7).
public enum PhotoCopies {
    /// SHA-256 of the whole file, by path, for photos that share a byte length with another photo.
    public static func digests(_ photos: [Photo]) -> [String: SHA256Digest] {
        var result: [String: SHA256Digest] = [:]
        for set in Dictionary(grouping: photos, by: \.size).values where set.count > 1 {
            for photo in set where !Task.isCancelled {
                if let digest = digest(photo.path) { result[photo.path] = digest }
            }
        }
        return result
    }

    static func digest(_ path: String) -> SHA256Digest? {
        guard PhotoReader.isLocalRegularFile(path), let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while !Task.isCancelled, let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return Task.isCancelled ? nil : hasher.finalize()
    }

    /// Each group with exact copies of an earlier member left out; groups left with one photo go.
    public static func droppingExactCopies(_ groups: [PhotoGroup], digests: [String: SHA256Digest]) -> [PhotoGroup] {
        groups.compactMap { group in
            var seen = Set<SHA256Digest>()
            let kept = group.photos.filter { photo in digests[photo.path].map { seen.insert($0).inserted } ?? true }
            guard kept.count > 1 else { return nil }
            guard kept.count < group.photos.count else { return group }
            let others = kept.dropFirst()
            return PhotoGroup(photos: kept, keeperReason: others.map { SimilarPhotos.reason(kept[0], over: $0) }.max()!,
                              frees: others.reduce(0) { $0 + $1.size })
        }
        .sorted { $0.frees > $1.frees }
    }
}
