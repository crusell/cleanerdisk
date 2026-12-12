import Foundation

/// A place whose purpose the app knows (PLAN 4.5, 4.6). Patterns use `~`, `$TMPDIR`, `$TMPROOT`, `<uid>`, globs and `**`.
public struct KnownPlace: Sendable, Hashable, Identifiable {
    public enum Group: Sendable { case general, claude }

    /// What the row lists under itself.
    public enum Children: Sendable {
        case none
        /// The largest files anywhere inside, such as runaway task output.
        case largestFiles
        /// The folders directly inside, largest first.
        case folders
        /// Files anywhere inside last changed more than a year ago; the row's size is theirs only.
        case filesOlderThanAYear
    }

    public let id: String
    public let group: Group
    public let patterns: [String]
    public let title: String
    /// What it is, then what happens if it goes (PLAN 2.5).
    public let sentence: String
    /// macOS or an app makes it again by itself.
    public let comesBack: Bool
    /// A fixed note for the confirm sheet.
    public let note: String?
    public let children: Children
    /// The row can go to the collector (the Trash row cannot).
    public let collectable: Bool

    init(_ id: String, _ group: Group, _ patterns: [String], title: String, sentence: String, comesBack: Bool,
         note: String? = nil, children: Children = .none, collectable: Bool = true) {
        self.id = id
        self.group = group
        self.patterns = patterns
        self.title = title
        self.sentence = sentence
        self.comesBack = comesBack
        self.note = note
        self.children = children
        self.collectable = collectable
    }

    public static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

public enum KnownPlaces {
    /// General rows are shown only from this size (PLAN 1); Claude rows whenever present (PLAN 4.6).
    public static let minimumSize: UInt64 = 50_000_000

    public static let claudeRunningNote = "Quit Claude sessions first; running sessions may still write here."
    public static let worktreeNote = "Afterwards run git worktree prune in the repository."
    public static let neverOfferReason = "Claude keeps your settings, memory or sign-in here."
    public static let holdsNeverOfferReason = "This holds Claude settings or memory. Collect what is inside instead."

    public static let all: [KnownPlace] = [
        // PLAN 1, "Known space".
        KnownPlace("caches", .general, ["~/Library/Caches"], title: "App caches",
                   sentence: "Files apps keep to start faster. Apps make them again; some will be slower the first time.",
                   comesBack: true),
        KnownPlace("logs", .general, ["~/Library/Logs"], title: "Logs",
                   sentence: "Records apps keep of what they did. Apps start new ones; old ones only help to report a problem.",
                   comesBack: true),
        KnownPlace("systemLogs", .general, ["/Library/Logs", "/private/var/log"], title: "System logs",
                   sentence: "Records macOS keeps of what it did. macOS starts new ones; old ones only help to report a problem.",
                   comesBack: true),
        KnownPlace("derivedData", .general, ["~/Library/Developer/Xcode/DerivedData"], title: "Xcode build files",
                   sentence: "Build files Xcode makes again when a project is next built.", comesBack: true),
        KnownPlace("archives", .general, ["~/Library/Developer/Xcode/Archives"], title: "Xcode archives",
                   sentence: "Builds you archived in Xcode. They do not come back, and crash reports from those builds need them.",
                   comesBack: false),
        KnownPlace("deviceSupport", .general, ["~/Library/Developer/Xcode/*DeviceSupport"], title: "Device support files",
                   sentence: "Debug files Xcode copies from a connected device. Xcode copies them again when that device is next connected.",
                   comesBack: true),
        KnownPlace("simulators", .general, ["~/Library/Developer/CoreSimulator"], title: "Simulators",
                   sentence: "Simulated devices for Xcode and their caches. The apps and data in each simulator are lost; Xcode can make new ones.",
                   comesBack: false),
        KnownPlace("deviceBackup", .general, ["~/Library/Application Support/MobileSync/Backup/*"],
                   title: "iPhone or iPad backup",
                   sentence: "A backup of an iPhone or iPad. This is the only copy; it cannot be made again without the device.",
                   comesBack: false),
        KnownPlace("trash", .general, ["~/.Trash"], title: "Trash",
                   sentence: "Things you moved to the Trash. The space is free once you empty the Trash in Finder.",
                   comesBack: false, collectable: false),
        KnownPlace("oldDownloads", .general, ["~/Downloads"], title: "Downloads older than a year",
                   sentence: "Files you downloaded more than a year ago. They come back only if you download them again.",
                   comesBack: false, children: .filesOlderThanAYear),
        KnownPlace("mailDownloads", .general,
                   ["~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads"], title: "Mail downloads",
                   sentence: "Copies of attachments you opened in Mail. The messages keep the originals.", comesBack: true),

        // PLAN 4.6, the Claude group.
        KnownPlace("claudeScratch", .claude, ["$TMPROOT/claude-<uid>", "$TMPDIR/claude*"], title: "Claude scratch files",
                   sentence: "Scratch files and background task output from Claude sessions. Sessions make new ones; output of a running task is lost.",
                   comesBack: true, children: .largestFiles),
        KnownPlace("claudeProjects", .claude, ["~/.claude/projects"], title: "Claude session history",
                   sentence: "Transcripts and saved tool output of past Claude sessions. They do not come back, and those sessions can no longer be resumed.",
                   comesBack: false, children: .folders),
        KnownPlace("claudeFileHistory", .claude, ["~/.claude/file-history"], title: "Claude checkpoints",
                   sentence: "Copies of files from before Claude edited them. Without them, past sessions cannot be rewound.",
                   comesBack: false),
        KnownPlace("claudeShellSnapshots", .claude, ["~/.claude/shell-snapshots"], title: "Claude shell snapshots",
                   sentence: "Shell settings Claude saves when a session starts. Sessions save them again.", comesBack: true),
        KnownPlace("claudeDebug", .claude, ["~/.claude/debug"], title: "Claude debug logs",
                   sentence: "Debug logs from Claude sessions. Sessions write new ones.", comesBack: true),
        KnownPlace("claudeTelemetry", .claude, ["~/.claude/telemetry"], title: "Claude usage records",
                   sentence: "Usage records Claude keeps before sending them. Claude starts new ones.", comesBack: true),
        KnownPlace("claudeCache", .claude, ["~/.claude/cache"], title: "Claude cache",
                   sentence: "Files Claude keeps to start faster. Claude makes them again.", comesBack: true),
        KnownPlace("claudeDownloads", .claude, ["~/.claude/downloads"], title: "Claude downloads",
                   sentence: "Files Claude downloaded, such as updates. Claude downloads them again when needed.", comesBack: true),
        KnownPlace("claudeBackups", .claude, ["~/.claude/backups"], title: "Claude backups",
                   sentence: "Backup copies of Claude's settings. Claude makes new ones; older copies do not come back.",
                   comesBack: false),
        KnownPlace("claudeVersions", .claude, ["~/.local/share/claude/versions/*"], title: "Older Claude Code version",
                   sentence: "An older installed version of Claude Code. The newest version stays and keeps working.",
                   comesBack: false),
        KnownPlace("claudeVMBundles", .claude, ["~/Library/Application Support/Claude/vm_bundles"],
                   title: "Claude virtual machine images",
                   sentence: "Disk images the Claude app uses to run code in a virtual machine. The app downloads them again when needed.",
                   comesBack: true),
        KnownPlace("claudeBundledCLI", .claude, ["~/Library/Application Support/Claude/claude-code*"],
                   title: "Claude Code bundled with the app",
                   sentence: "A copy of Claude Code that comes with the Claude app. The app installs it again when needed.",
                   comesBack: true),
        KnownPlace("claudeAppCache", .claude, ["~/Library/Application Support/Claude/Cache",
                                               "~/Library/Application Support/Claude/Code Cache",
                                               "~/Library/Application Support/Claude/GPUCache"],
                   title: "Claude app cache", sentence: "Files the Claude app keeps to start faster. The app makes them again.",
                   comesBack: true),
        KnownPlace("claudeLogs", .claude, ["~/Library/Logs/Claude"], title: "Claude app logs",
                   sentence: "Logs from the Claude app. The app writes new ones.", comesBack: true),
        KnownPlace("claudeWorktree", .claude, ["**/.claude/worktrees/*"], title: "Claude worktree",
                   sentence: "A git worktree a Claude session made, with a full copy of the repository's files. Changes not committed in it are lost.",
                   comesBack: false, note: worktreeNote),
    ]

    /// Claude's own settings and memory: never offered, nor any folder holding them (PLAN 4.6).
    public static let neverOffer = [
        "~/.claude/settings*.json", "~/.claude/CLAUDE.md", "~/.claude/skills", "~/.claude/plugins",
        "~/.claude/agents", "~/.claude/commands", "~/.claude/hooks", "~/.claude/projects/*/memory",
        "~/.claude/.credentials.json", "~/.claude/sessions", "~/.claude.json",
    ]

    /// The known place that is `path` or holds it; the innermost wins.
    public static func place(for path: String, in context: HomeContext) -> KnownPlace? {
        for p in Path.selfAndAncestors(path) {
            if let place = all.first(where: { $0.patterns.contains { Path.matches(p, context.expand($0)) } }) {
                return place
            }
        }
        return nil
    }

    /// The notes the confirm sheet shows for a known place.
    public static func notes(for place: KnownPlace, in context: HomeContext) -> [String] {
        var notes = place.note.map { [$0] } ?? []
        if place.group == .claude && context.claudeRunning { notes.insert(claudeRunningNote, at: 0) }
        return notes
    }

    /// Why a path must not be offered, if it is Claude's settings or memory, inside them, or holds them.
    public static func neverOfferReason(_ path: String, in context: HomeContext) -> String? {
        let patterns = neverOffer.map(context.expand)
        if Path.selfAndAncestors(path).contains(where: { p in patterns.contains { Path.matches(p, $0) } }) {
            return neverOfferReason
        }
        return patterns.contains { Path.holds(path, $0) } ? holdsNeverOfferReason : nil
    }

    /// Version folder names minus the newest, which stays (PLAN 4.6).
    public static func olderVersions(_ names: [String]) -> [String] {
        guard let newest = names.max(by: versionLess) else { return [] }
        return names.filter { $0 != newest }
    }

    static func versionLess(_ a: String, _ b: String) -> Bool {
        let x = a.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        let y = b.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        return x != y ? x.lexicographicallyPrecedes(y) : a < b
    }

    /// The sentence for one device backup, from its `Info.plist` (read in the app).
    public static func backupSentence(device: String, date: Date, locale: Locale = .current) -> String {
        let day = date.formatted(Date.FormatStyle(date: .long, time: .omitted).locale(locale))
        return "A backup of \(device) from \(day). This is the only copy; it cannot be made again without the device."
    }
}
