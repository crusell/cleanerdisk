import Foundation

/// Local Time Machine snapshots and purgeable space, for the ledger's popovers (PLAN 1, 2.3).
public enum LocalSnapshots {
    /// Snapshot dates from the output of `tmutil listlocalsnapshots /`, oldest first. Lines look like
    /// `com.apple.TimeMachine.2026-12-12-101530.local`; the time is local.
    public static func parse(_ output: String, timeZone: TimeZone = .current) -> [Date] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return output.split(whereSeparator: \.isNewline).compactMap { line -> Date? in
            guard let match = line.firstMatch(of: /(\d{4})-(\d{2})-(\d{2})-(\d{2})(\d{2})(\d{2})/) else { return nil }
            let n = [match.1, match.2, match.3, match.4, match.5, match.6].map { Int($0)! }
            return calendar.date(from: DateComponents(year: n[0], month: n[1], day: n[2], hour: n[3], minute: n[4],
                                                      second: n[5]))
        }.sorted()
    }

    public static let snapshotsText = "Local Time Machine snapshots keep recent versions of your files on this disk. "
        + "macOS removes them by itself when space is needed."
    public static let noSnapshotsText = "There are no local Time Machine snapshots on this disk."
    public static let purgeableText = "Space macOS can free by itself when it is needed, such as local Time Machine "
        + "snapshots and copies of iCloud files. It counts as used until then."

    /// The ledger caption for purgeable space (PLAN 2.3).
    public static func purgeableCaption(_ bytes: UInt64, locale: Locale = .current) -> String {
        "of which macOS can free \(Format.bytes(bytes, locale: locale)) when needed"
    }

    /// One line per snapshot in the popover.
    public static func snapshotLine(_ date: Date, locale: Locale = .current) -> String {
        "Snapshot from " + date.formatted(Date.FormatStyle(date: .long, time: .shortened).locale(locale))
    }

    public static let texts = [snapshotsText, noSnapshotsText, purgeableText]
}
