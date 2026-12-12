import AppKit
import Photos

/// Access to the Photos library (PLAN 4.10).
nonisolated enum PhotoAccess: Sendable, Equatable {
    case notDetermined, denied, granted
}

/// One image in the Photos library, as PhotoKit describes it. Nothing inside the library package is read.
nonisolated struct LibraryAsset: Sendable, Equatable {
    var id: String
    var pixelWidth: Int
    var pixelHeight: Int
    var created: Date
    var isFavourite = false
    var inSharedAlbum = false
    var burst: String?
}

/// What the Similar tab needs from Photos. The app uses PhotoKit; tests and UIShots use a fake.
nonisolated protocol PhotoLibrary: Sendable {
    func access() -> PhotoAccess
    /// Shows the system prompt if access was never asked for.
    func requestAccess() async -> PhotoAccess
    /// Every image, bursts with all their frames.
    func assets() async -> [LibraryAsset]
    /// A preview already on this Mac, longest side about `side` px; nil if the photo is only in iCloud. Never downloads.
    func preview(_ id: String, side: Int) async -> CGImage?
    /// `PHAssetChangeRequest.deleteAssets`: macOS asks the user, then the photos go to Recently Deleted.
    func moveToRecentlyDeleted(_ ids: [String]) async throws
}

/// The real library through PhotoKit.
nonisolated final class PhotoKitLibrary: PhotoLibrary, @unchecked Sendable {
    private let lock = NSLock()
    private var fetched: [String: PHAsset] = [:]

    func access() -> PhotoAccess { Self.access(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }

    func requestAccess() async -> PhotoAccess { Self.access(await PHPhotoLibrary.requestAuthorization(for: .readWrite)) }

    private static func access(_ status: PHAuthorizationStatus) -> PhotoAccess {
        switch status {
        case .authorized, .limited: .granted
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    func assets() async -> [LibraryAsset] {
        let options = PHFetchOptions()
        options.includeAllBurstAssets = true
        options.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared]
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        var shared = Set<String>()
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumCloudShared, options: nil).enumerateObjects { album, _, _ in
            PHAsset.fetchAssets(in: album, options: nil).enumerateObjects { asset, _, _ in shared.insert(asset.localIdentifier) }
        }
        var result: [LibraryAsset] = []
        var all: [String: PHAsset] = [:]
        PHAsset.fetchAssets(with: .image, options: options).enumerateObjects { asset, _, _ in
            all[asset.localIdentifier] = asset
            result.append(LibraryAsset(id: asset.localIdentifier, pixelWidth: asset.pixelWidth, pixelHeight: asset.pixelHeight,
                                       created: asset.creationDate ?? .distantPast, isFavourite: asset.isFavorite,
                                       inSharedAlbum: asset.sourceType.contains(.typeCloudShared)
                                           || shared.contains(asset.localIdentifier),
                                       burst: asset.burstIdentifier))
        }
        lock.withLock { fetched = all }
        return result
    }

    func preview(_ id: String, side: Int) async -> CGImage? {
        guard let asset = lock.withLock({ fetched[id] }) ?? PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
        else { return nil }
        // The best local preview first, then whatever small one is there. Each mode calls back exactly once.
        for mode in [PHImageRequestOptionsDeliveryMode.highQualityFormat, .fastFormat] {
            if let image = await request(asset, side: side, mode: mode) { return image }
        }
        return nil
    }

    private func request(_ asset: PHAsset, side: Int, mode: PHImageRequestOptionsDeliveryMode) async -> CGImage? {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = false  // PLAN 4.7: never download
        options.deliveryMode = mode
        options.resizeMode = .fast
        nonisolated(unsafe) let asset = asset
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                                  contentMode: .aspectFit, options: options) { image, _ in
                nonisolated(unsafe) let cgImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                continuation.resume(returning: cgImage)
            }
        }
    }

    func moveToRecentlyDeleted(_ ids: [String]) async throws {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(assets) }
    }
}
