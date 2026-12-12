import Darwin
import DiskCore
import Foundation
import Synchronization

/// A mounted volume the user can scan.
public struct Volume: Sendable {
    public var name: String
    /// Where it is mounted, such as "/" or "/Volumes/Backup".
    public var path: String
    /// What the scan starts from: the Data volume for the startup disk (PLAN 4.1).
    public var scanRoot: String
    public var isInternal: Bool
    public var figures: VolumeFigures

    public var workers: Int { isInternal ? DiskScanner.internalWorkers : DiskScanner.externalWorkers }
}

public enum Volumes {
    public static let dataVolume = "/System/Volumes/Data"

    /// Visible mounted volumes, the startup disk first.
    public static func list() -> [Volume] {
        let keys: [URLResourceKey] = [.volumeLocalizedNameKey, .volumeIsInternalKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return urls.sorted { $0.path == "/" && $1.path != "/" }.compactMap { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            let root = url.path == "/" ? dataVolume : url.path
            guard let figures = figures(at: root) else { return nil }
            return Volume(name: values?.volumeLocalizedName ?? url.lastPathComponent, path: url.path, scanRoot: root,
                          isInternal: values?.volumeIsInternal ?? false, figures: figures)
        }
    }

    /// The ledger's inputs for the volume whose root is `path`.
    public static func figures(at path: String) -> VolumeFigures? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                         .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: keys),
              let capacity = values.volumeTotalCapacity, let available = values.volumeAvailableCapacity,
              let used = spaceUsed(at: path)
        else { return nil }
        let important = values.volumeAvailableCapacityForImportantUsage ?? Int64(available)
        return VolumeFigures(capacity: UInt64(clamping: capacity), available: UInt64(clamping: available),
                             availableForImportantUsage: UInt64(clamping: important), used: used)
    }

    /// `ATTR_VOL_SPACEUSED`: this volume's share of a shared container.
    static func spaceUsed(at path: String) -> UInt64? {
        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.volattr = attrgroup_t(ATTR_VOL_INFO) | attrgroup_t(ATTR_VOL_SPACEUSED)
        var buffer = (UInt32(0), Int64(0))
        let status = withUnsafeMutableBytes(of: &buffer) { getattrlist(path, &list, $0.baseAddress, $0.count, 0) }
        // The length is 12 only when the file system packed the figure.
        guard status == 0, buffer.0 >= 12 else { return nil }
        return UInt64(clamping: withUnsafeBytes(of: &buffer) { $0.loadUnaligned(fromByteOffset: 4, as: Int64.self) })
    }
}

/// Paths as the user knows them: "/Users/anna" for "/System/Volumes/Data/Users/anna" when the short path leads to the
/// same folder. Checked once per top-level folder.
public final class DisplayPaths: Sendable {
    private let prefix: String
    private let shortened = Mutex([String: Bool]())

    public init(prefix: String = Volumes.dataVolume) { self.prefix = prefix }

    public func display(_ path: String) -> String {
        guard path.hasPrefix(prefix + "/") else { return path }
        let rest = path.dropFirst(prefix.count)  // "/Users/anna"
        let top = String(rest.split(separator: "/", maxSplits: 1).first ?? "")
        let same = shortened.withLock { cache in
            if let known = cache[top] { return known }
            var long = stat(), short = stat()
            let same = lstat(prefix + "/" + top, &long) == 0 && stat("/" + top, &short) == 0
                && long.st_dev == short.st_dev && long.st_ino == short.st_ino
            cache[top] = same
            return same
        }
        return same ? String(rest) : path
    }
}

/// No API says whether the app has Full Disk Access; reading either file means it has (PLAN 6).
public enum FullDiskAccess {
    public static func isGranted() -> Bool {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return [home + "/Library/Application Support/com.apple.TCC/TCC.db",
                "/Library/Preferences/com.apple.TimeMachine.plist"].contains { path in
            let fd = open(path, O_RDONLY)
            if fd >= 0 { close(fd) }
            return fd >= 0
        }
    }
}
