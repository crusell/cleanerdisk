/// Space figures of the volume being scanned, as macOS reports them.
public struct VolumeFigures: Sendable, Equatable {
    /// The container's size.
    public var capacity: UInt64
    /// Free now.
    public var available: UInt64
    /// Free once macOS removes what it can fetch or make again.
    public var availableForImportantUsage: UInt64
    /// Used by this volume.
    public var used: UInt64

    public init(capacity: UInt64, available: UInt64, availableForImportantUsage: UInt64, used: UInt64) {
        self.capacity = capacity
        self.available = available
        self.availableForImportantUsage = availableForImportantUsage
        self.used = used
    }
}

/// The bar that adds up (PLAN 2.3, 4.1). `found + notRead + otherVolumes + free == capacity`, always.
public struct Ledger: Sendable, Equatable {
    public var capacity: UInt64
    /// Allocated size of everything in the map, up to what the volume uses.
    public var found: UInt64
    /// Used on this volume but not in the map.
    public var notRead: UInt64
    /// The system volume, virtual memory, recovery and other volumes sharing the container.
    public var otherVolumes: UInt64
    public var free: UInt64
    /// Space macOS frees by itself when needed; part of the used space.
    public var purgeable: UInt64
    /// How much the scan counted beyond what the volume uses (storage shared by copies not recognised as such).
    public var countedTwice: UInt64

    public init(volume v: VolumeFigures, scanned: UInt64) {
        capacity = v.capacity
        free = min(v.available, v.capacity)
        // Figures taken at slightly different moments can overlap; the used part gives way so the bar still adds up.
        let used = min(v.used, v.capacity - free)
        found = min(scanned, used)
        notRead = used - found
        otherVolumes = v.capacity - free - used
        purgeable = min(v.availableForImportantUsage - min(v.availableForImportantUsage, v.available), used)
        countedTwice = scanned - found
    }

    /// The bar's four parts; equals `capacity`.
    public var total: UInt64 { found + notRead + otherVolumes + free }
}
