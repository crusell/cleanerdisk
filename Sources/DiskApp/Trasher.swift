import DiskCore
import Foundation

/// Moves items to the Trash and back (PLAN 5). The only way out is `FileManager.trashItem`; nothing here erases
/// anything, nothing is retried with more force, nothing asks for more rights. A test greps the app's sources to
/// keep it so.
nonisolated enum Trasher {
    /// One item that passed `Safety`: the type cannot be made from a refusal.
    struct Item: Sendable, Equatable {
        let id: NodeID
        let path: String
        let bytes: UInt64
        /// The file's identity when it was collected; checked again just before the move.
        let device: UInt64
        let inode: UInt64

        init?(id: NodeID, path: String, bytes: UInt64, device: UInt64, inode: UInt64, verdict: Safety.Verdict) {
            if case .refused = verdict { return nil }
            self.id = id
            self.path = path
            self.bytes = bytes
            self.device = device
            self.inode = inode
        }
    }

    /// Where an item went, so Undo can bring it back.
    struct Moved: Sendable, Equatable {
        let id: NodeID
        let original: URL
        let trashed: URL
        let bytes: UInt64
    }

    struct Failure: Sendable, Equatable {
        let path: String
        let reason: String
    }

    static let changed = "It changed since it was collected."
    static let placeTaken = "Something else is in its place now."

    /// Device and inode of a path, without following a symlink.
    static func identity(_ path: String) -> (device: UInt64, inode: UInt64)? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return (UInt64(bitPattern: Int64(info.st_dev)), UInt64(info.st_ino))
    }

    /// In list order, off the main actor. An item that is gone or is no longer the same file is skipped.
    @concurrent static func move(_ items: [Item]) async -> (moved: [Moved], failed: [Failure]) {
        var moved: [Moved] = [], failed: [Failure] = []
        for item in items {
            guard let now = identity(item.path), now.device == item.device, now.inode == item.inode else {
                failed.append(Failure(path: item.path, reason: changed))
                continue
            }
            let url = URL(fileURLWithPath: item.path)
            var result: NSURL?
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: &result)
                moved.append(Moved(id: item.id, original: url, trashed: (result as URL?) ?? url, bytes: item.bytes))
            } catch {
                failed.append(Failure(path: item.path, reason: error.localizedDescription))
            }
        }
        return (moved, failed)
    }

    /// Undo: moves items back from the Trash to where they were, skipping any whose place is taken.
    @concurrent static func putBack(_ items: [Moved]) async -> (restored: [Moved], failed: [Failure]) {
        var restored: [Moved] = [], failed: [Failure] = []
        for item in items.reversed() {
            if identity(item.original.path) != nil {
                failed.append(Failure(path: item.original.path, reason: placeTaken))
                continue
            }
            do {
                try FileManager.default.moveItem(at: item.trashed, to: item.original)
                restored.append(item)
            } catch {
                failed.append(Failure(path: item.original.path, reason: error.localizedDescription))
            }
        }
        return (restored, failed)
    }
}
