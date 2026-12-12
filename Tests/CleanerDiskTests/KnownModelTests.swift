import DiskCore
import DiskExplain
import Foundation
import Testing
@testable import DiskApp

private final class FakeModel: FolderModel, @unchecked Sendable {
    let isAvailable: Bool
    var prompt = ""
    init(available: Bool) { isAvailable = available }

    func respond(instructions: String, prompt: String) async throws -> String {
        self.prompt = prompt
        return "Files a build tool made. They come back when the project is next built."
    }
}

/// A tree rooted at `/Users/test` from file paths and sizes; folders are made on the way.
private func store(_ files: [String: UInt64]) -> TreeStore {
    final class Folder { var folders: [String: Folder] = [:]; var files: [String: UInt64] = [:] }
    let top = Folder()
    for (path, size) in files {
        var folder = top
        let parts = path.split(separator: "/").map(String.init)
        for part in parts.dropLast() {
            if folder.folders[part] == nil { folder.folders[part] = Folder() }
            folder = folder.folders[part]!
        }
        folder.files[parts.last!] = size
    }
    let tree = Tree(rootName: "/Users/test")
    var queue: [(NodeID, Folder)] = [(0, top)]
    while !queue.isEmpty {
        let (id, folder) = queue.removeFirst()
        var batch = DirBatch(parent: id)
        let names = folder.folders.keys.sorted()
        names.forEach { batch.append(name: $0, flags: .folder) }
        folder.files.sorted { $0.key < $1.key }.forEach { batch.append(name: $0.key, flags: [], allocated: $0.value) }
        let range = tree.append(batch)
        for (offset, name) in names.enumerated() { queue.append((range.lowerBound + NodeID(offset), folder.folders[name]!)) }
    }
    return TreeStore(tree: tree)
}

private let context = HomeContext(home: "/Users/test", uid: 501, tmpDir: "/private/var/folders/xy/T", claudeRunning: true)

private func model(_ files: [String: UInt64], available: Bool = true) async -> KnownModel {
    let known = KnownModel(store: store(files), rootPath: "/Users/test", context: { context },
                           explainer: FolderExplainer(model: FakeModel(available: available)))
    await known.load()
    return known
}

@MainActor @Suite struct KnownModelTests {
    static let files: [String: UInt64] = [
        "Library/Caches/com.example/big.bin": 80_000_000,
        "Library/Developer/Xcode/DerivedData/App/build.o": 60_000_000,
        "Library/Logs/small.log": 1_000_000,
        ".claude/projects/app/session.jsonl": 3_000,
        ".claude/settings.json": 100,
        "Code/app/node_modules/x.js": 5_000,
    ]

    @Test func groupsGeneralAndClaudeLargestFirst() async {
        let known = await model(Self.files)
        #expect(known.sections.map(\.title) == ["Apps and macOS", "Claude"])
        #expect(known.sections[0].rows.map(\.place.title) == ["App caches", "Xcode build files"])
        // Claude rows are shown at any size; general rows from 50 MB.
        #expect(known.sections[1].rows.map(\.place.title) == ["Claude session history"])
        #expect(known.sections[1].rows[0].children.map(\.path) == ["/Users/test/.claude/projects/app"])
        // Claude is running, so its rows carry the note.
        #expect(known.notes(known.sections[1].rows[0]) == [KnownPlaces.claudeRunningNote])
        #expect(known.notes(known.sections[0].rows[0]).isEmpty)
        #expect(!known.isEmpty)
    }

    @Test func smallPlacesStillGetABadge() async {
        let known = await model(Self.files)
        #expect(Set(known.labels.values) == ["App caches", "Xcode build files", "Logs", "Claude session history"])
    }

    @Test func emptyStateWhenNothingIsKnown() async {
        let known = await model(["Documents/letter.txt": 2_000, "Library/Caches/tiny": 10])
        #expect(known.isEmpty)
        #expect(known.sections.isEmpty)
        #expect(KnownModel.emptyText == "Nothing known here. The map shows everything.")
        #expect(TextRules.problems(KnownModel.emptyText).isEmpty)
    }

    @Test func notEmptyBeforeTheScanIsDone() {
        let known = KnownModel(store: store([:]), rootPath: "/Users/test", context: { context },
                               explainer: FolderExplainer(model: FakeModel(available: true)))
        #expect(!known.loaded && !known.isEmpty)
    }

    @Test func whatIsThisHiddenWhenTheModelIsNotAvailable() async {
        let known = await model(Self.files, available: false)
        #expect(!known.canExplain(1, flags: .folder))
    }

    @Test func whatIsThisOnlyForFoldersWithoutALabel() async throws {
        let known = await model(Self.files)
        let labelled = try #require(known.labels.keys.first)
        #expect(!known.canExplain(labelled, flags: .folder))
        #expect(known.canExplain(999, flags: .folder))
        #expect(!known.canExplain(999, flags: []))
    }

    @Test func explainsWithTheModelOrTheKnownSentence() async {
        let fake = FakeModel(available: true)
        let s = store(Self.files)
        let known = KnownModel(store: s, rootPath: "/Users/test", context: { context }, explainer: FolderExplainer(model: fake))
        await known.load()
        // Root children are sorted: .claude 1, Code 2, Library 3.
        known.explain(2, name: "Code")
        #expect(known.explanation?.answer == .asking)
        while known.explanation?.answer == .asking { try? await Task.sleep(for: .milliseconds(10)) }
        guard case .guess(let answer)? = known.explanation?.answer else { Issue.record("no guess"); return }
        #expect(answer.label == FolderExplainer.label)
        #expect(fake.prompt.contains("Folder: /Users/test/Code\n") && fake.prompt.contains("- app"))
        #expect(known.answer(for: 2) == known.explanation?.answer)

        // Library/Caches/com.example is inside a known place: its sentence, no guess.
        let caches = known.sections[0].rows[0].node
        let inside = await s.info(caches).children.lowerBound
        known.explain(inside, name: "com.example")
        while known.explanation?.answer == .asking { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(known.explanation?.answer == .known(title: "App caches", sentence: KnownPlaces.all[0].sentence))
    }
}

@MainActor @Suite struct KnownCollectTests {
    @Test func offersTheRowOrWhatIsInsideIt() async throws {
        let known = await model(KnownModelTests.files)
        let caches = try #require(known.sections[0].rows.first { $0.place.id == "caches" })
        // The caches folder itself is refused; what is inside it is offered.
        #expect(await known.collectable(caches) == Array(await known.store.info(caches.node).children))
        let build = try #require(known.sections[0].rows.first { $0.place.id == "derivedData" })
        #expect(await known.collectable(build) == [build.node])
        // Session history may hold memory, so it is refused and offers its project folders.
        let history = try #require(known.sections[1].rows.first)
        #expect(await known.collectable(history) == history.children.map(\.id))
    }
}
