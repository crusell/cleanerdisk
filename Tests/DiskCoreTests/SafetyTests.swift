import DiskCore
import Testing

/// Every row of PLAN 5, plus 4.6 and 4.7, and near misses.
@Suite struct SafetyTests {
    static let context = HomeContext(home: "/Users/anna", uid: 501, tmpDir: "/private/var/folders/xy/T",
                                     appPath: "/Applications/CleanerDisk.app")
    static let running = HomeContext(home: "/Users/anna", uid: 501, tmpDir: "/private/var/folders/xy/T",
                                     claudeRunning: true)

    struct Case: CustomTestStringConvertible, Sendable {
        var path: String
        var item = Safety.Item()
        var volume = Safety.Volume()
        var context = SafetyTests.context
        var expected: Safety.Verdict
        var testDescription: String { path }
    }

    static func refused(_ path: String, _ reason: String, item: Safety.Item = .init(), volume: Safety.Volume = .init(),
                        context: HomeContext = SafetyTests.context) -> Case {
        Case(path: path, item: item, volume: volume, context: context, expected: .refused(reason))
    }

    static func caution(_ path: String, _ notes: [String], item: Safety.Item = .init(),
                        context: HomeContext = SafetyTests.context) -> Case {
        Case(path: path, item: item, context: context, expected: .caution(notes))
    }

    static func allowed(_ path: String) -> Case { Case(path: path, expected: .allowed) }

    static let home = "/Users/anna"
    static let caches = KnownPlaces.all.first { $0.id == "caches" }!.sentence

    static let refusals: [Case] = [
        refused("/", Safety.volumeRoot),
        refused("/Volumes/Backup", Safety.volumeRoot, volume: .init(root: "/Volumes/Backup")),
        refused("/Volumes/Backup/disk", Safety.mountPoint, item: .init(flags: .mountPoint)),
        refused("/Users/anna/file", Safety.system, volume: .init(isSealedSystem: true)),
        refused("/Users/anna/file", Safety.system, item: .init(flags: .restricted)),
    ] + ["/System", "/Library", "/Applications", "/Users", "/usr", "/bin", "/sbin", "/private", "/opt", "/cores",
         "/Volumes", "/System/Library/Fonts", "/usr/local/bin/tool", "/bin/ls", "/sbin/mount", "/private/var/db/uuidtext",
         "/private/var/vm/sleepimage"].map { refused($0, Safety.system) } + [
        refused("/Users/bob", Safety.otherUser),
        refused("/Users/bob/Documents/a.txt", Safety.otherUser),
        refused(home, Safety.homeFolder),
    ] + ["Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public",
         "Library/Caches", "Library/Application Support", "Library/Containers"].map {
        refused(home + "/" + $0, Safety.standardFolder)
    } + ["Pictures/Photos Library.photoslibrary/originals/a.heic", "Music/Music.musiclibrary/x", "Movies/TV.tvlibrary/x",
         "Pictures/Aperture.aplibrary/x", "Movies/iMovie Library.imovielibrary/x"].map {
        refused(home + "/" + $0, Safety.insideLibrary)
    } + [
        refused(home + "/Library/Mail/V10/x", Safety.mailData),
        refused(home + "/Library/Messages/Attachments/x", Safety.messagesData),
        refused("/Volumes/TM/Backups.backupdb", Safety.timeMachine),
        refused("/Volumes/TM/Backups.backupdb/Mac/Latest", Safety.timeMachine),
        refused("/Volumes/NAS/Mac.backupbundle", Safety.timeMachine),
        refused("/Volumes/NAS/Mac.sparsebundle/bands/1", Safety.timeMachine),
        refused("/Volumes/X/.Spotlight-V100", Safety.diskIndex),
        refused("/Volumes/X/.fseventsd/0001", Safety.diskIndex),
        refused("/Volumes/X/.DocumentRevisions-V100", Safety.diskIndex),
        refused("/Volumes/X/.Trashes/501/a", Safety.trash),
        refused(home + "/.Trash", Safety.trash),
        refused(home + "/.Trash/old.zip", Safety.trash),
        refused("/Applications/CleanerDisk.app", Safety.itself),
        refused("/Applications/CleanerDisk.app/Contents/Info.plist", Safety.itself),
        refused(home + "/Downloads/x", Safety.itself,
                context: HomeContext(home: home, uid: 501, tmpDir: "/t", appPath: home + "/Downloads/x/CleanerDisk.app")),
        refused(home + "/Code", Safety.notRead, item: .init(flags: .notRead)),
        refused("/Volumes/Stick/a", Safety.noTrash, volume: .init(root: "/Volumes/Stick", hasTrash: false)),
        refused("/Volumes/DVD/a", Safety.readOnly, volume: .init(root: "/Volumes/DVD", isReadOnly: true)),
    ] + [".claude/settings.json", ".claude/settings.local.json", ".claude/CLAUDE.md", ".claude/skills",
         ".claude/skills/x/SKILL.md", ".claude/plugins", ".claude/projects/p/memory", ".claude/projects/p/memory/a.md",
         ".claude/sessions", ".claude/.credentials.json", ".claude.json"].map {
        refused(home + "/" + $0, KnownPlaces.neverOfferReason)
    } + [
        refused(home + "/.claude", KnownPlaces.holdsNeverOfferReason),
        refused(home + "/.claude/projects", KnownPlaces.holdsNeverOfferReason),
        refused(home + "/.claude/projects/p", KnownPlaces.holdsNeverOfferReason, item: .init(holdsNeverOffer: true)),
    ]

    static let cautions: [Case] = [
        caution(home + "/Library/Caches/com.example", [caches]),
        caution(home + "/Library/Application Support/Example", [Safety.appData]),
        caution("/Applications/Example.app", [Safety.runningApp], item: .init(isRunningApp: true)),
        caution(home + "/Library/Application Support/MobileSync/Backup/abc123", [Safety.deviceBackup]),
        caution(home + "/Pictures/Photos Library.photoslibrary", [Safety.wholeLibrary]),
        caution(home + "/.zsh_history", [Safety.hiddenAtHome]),
        caution(home + "/Code/big", [Safety.manyItems], item: .init(itemCount: 10_001)),
        caution(home + "/Library/Mobile Documents/com~apple~CloudDocs/a", [Safety.syncs, Safety.appData]),
        caution(home + "/Library/CloudStorage/OneDrive-Personal/a", [Safety.syncs, Safety.appData]),
        caution(home + "/Documents/report.pdf", [Safety.syncs], item: .init(flags: .dataless)),
        caution(home + "/Code/repo/.claude/worktrees/w", [KnownPlaces.worktreeNote]),
        caution(home + "/Code/repo/.claude/worktrees/w", [KnownPlaces.claudeRunningNote, KnownPlaces.worktreeNote],
                context: running),
        caution(home + "/.claude/file-history", [KnownPlaces.claudeRunningNote], context: running),
        caution("/private/tmp/claude-501/tasks/out.txt", [KnownPlaces.claudeRunningNote], context: running),
    ]

    static let allowedCases: [Case] = [
        allowed(home + "/Code/project"),
        allowed(home + "/System"),
        allowed(home + "/Documents/usr"),
        allowed(home + "/Downloads/file.zip"),
        allowed(home + "/Movies/Old.photoslibrary-copy"),
        allowed("/Library/Logs/DiagnosticReports"),
        allowed("/private/tmp/claude-501"),
        allowed("/Users/Shared/Installer.pkg"),
        allowed(home + "/.claude/projects/p/session.jsonl"),
        allowed(home + "/.claude/file-history"),
        allowed(home + "/.local/share/claude/versions/2.1.0"),
    ]

    @Test(arguments: refusals + cautions + allowedCases)
    func table(_ c: Case) {
        #expect(Safety.check(c.path, c.item, volume: c.volume, context: c.context) == c.expected)
    }

    @Test func trailingSlashIsTheSamePath() {
        #expect(Safety.check(Self.home + "/", context: Self.context) == .refused(Safety.homeFolder))
    }
}
