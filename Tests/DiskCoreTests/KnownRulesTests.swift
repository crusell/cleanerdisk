import Foundation
import DiskCore
import Testing

@Suite struct KnownRulesTests {
    let context = HomeContext(home: "/Users/anna", uid: 501, tmpDir: "/private/var/folders/xy/T")

    @Test func placeForPathPicksTheInnermost() {
        #expect(KnownPlaces.place(for: "/Users/anna/Library/Logs/Claude/main.log", in: context)?.id == "claudeLogs")
        #expect(KnownPlaces.place(for: "/Users/anna/Library/Logs/other.log", in: context)?.id == "logs")
        #expect(KnownPlaces.place(for: "/private/var/folders/xy/T/claude-abc", in: context)?.id == "claudeScratch")
        #expect(KnownPlaces.place(for: "/private/tmp/claude-501", in: context)?.id == "claudeScratch")
        #expect(KnownPlaces.place(for: "/private/tmp/claude-502", in: context) == nil)
        #expect(KnownPlaces.place(for: "/Volumes/X/src/app/.claude/worktrees/w1/a", in: context)?.id == "claudeWorktree")
        #expect(KnownPlaces.place(for: "/Users/anna/Library/Developer/Xcode/iOS DeviceSupport", in: context)?.id
                == "deviceSupport")
        #expect(KnownPlaces.place(for: "/Users/anna/Code", in: context) == nil)
    }

    @Test func newestVersionStays() {
        #expect(KnownPlaces.olderVersions(["2.0.9", "2.0.10", "1.9.99"]).sorted() == ["1.9.99", "2.0.9"])
        #expect(KnownPlaces.olderVersions(["2.1.0"]) == [])
        #expect(KnownPlaces.olderVersions([]) == [])
    }

    @Test func backupSentence() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let date = utc.date(from: DateComponents(year: 2025, month: 3, day: 3, hour: 12))!
        let text = KnownPlaces.backupSentence(device: "Anna's iPhone", date: date, locale: Locale(identifier: "en_GB"))
        #expect(text.hasPrefix("A backup of Anna's iPhone from 3 March 2025."))
    }

    @Test func idsAreUnique() {
        #expect(Set(KnownPlaces.all.map(\.id)).count == KnownPlaces.all.count)
    }

    @Test func snapshotParser() {
        let output = """
            Snapshots for disk /:
            com.apple.TimeMachine.2026-12-12-101530.local
            com.apple.TimeMachine.2026-12-11-090000.local
            """
        let dates = LocalSnapshots.parse(output, timeZone: .gmt)
        #expect(dates.count == 2)
        #expect(dates.first == ISO8601DateFormatter().date(from: "2026-12-11T09:00:00Z"))
        #expect(dates.last == ISO8601DateFormatter().date(from: "2026-12-12T10:15:30Z"))
        #expect(LocalSnapshots.parse("Snapshots for disk /:\n").isEmpty)
    }

    @Test func textRulesCatchProblems() {
        #expect(TextRules.problems("Fine text, in colour.").isEmpty)
        #expect(TextRules.problems("A \u{2014} dash") == ["em dash"])
        #expect(TextRules.problems("Two  spaces") == ["double space"])
        #expect(TextRules.problems("The color of the license") == ["US spelling: color", "US spelling: license"])
        #expect(TextRules.problems("Notarized and organized").count == 2)
    }

    /// Every sentence this phase adds follows the text rules (PLAN phase 5 done-check).
    @Test func allTextFollowsTheRules() {
        let texts = KnownPlaces.all.flatMap { [$0.title, $0.sentence] + ($0.note.map { [$0] } ?? []) }
            + [KnownPlaces.claudeRunningNote, KnownPlaces.worktreeNote,
               KnownPlaces.backupSentence(device: "Anna's iPhone", date: Date(), locale: Locale(identifier: "en_GB")),
               KnownPlaces.sharedNote(1_600_000_000),
               KnownPlaces.simulatorSentence(name: "iPhone 17", runtime: "com.apple.CoreSimulator.SimRuntime.iOS-18-2",
                                             installed: false),
               LocalSnapshots.purgeableCaption(18_000_000_000), LocalSnapshots.snapshotLine(Date())]
            + Safety.messages + LocalSnapshots.texts
        for text in texts {
            #expect(TextRules.problems(text).isEmpty, "\(text)")
            #expect(text.hasSuffix(".") || !text.contains(". "), "\(text)")
        }
    }
}

@Test func knownPlacesSkipTrashedNodes() {
    let tree = Tree(rootName: "/Users/anna")
    var top = DirBatch(parent: 0)
    top.append(name: "Library", flags: .folder)
    tree.append(top)
    var library = DirBatch(parent: 1)
    library.append(name: "Caches", flags: .folder)
    tree.append(library)
    var caches = DirBatch(parent: 2)
    caches.append(name: "big", flags: [], allocated: 90_000_000)
    tree.append(caches)
    let context = HomeContext(home: "/Users/anna", uid: 501, tmpDir: "/private/var/folders/xy/T")
    #expect(tree.knownPlaces(rootPath: "/Users/anna", context: context, minimumSize: 0).contains { $0.place.id == "caches" })
    tree.setRemoved(2, true)
    #expect(!tree.knownPlaces(rootPath: "/Users/anna", context: context, minimumSize: 0).contains { $0.place.id == "caches" })
}
