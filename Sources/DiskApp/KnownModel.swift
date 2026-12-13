import AppKit
import DiskCore
import DiskExplain
import DiskScan
import Observation

/// Map, Known space or Duplicates (PLAN 2.1), switched with ⌘1 ⌘2 ⌘3.
public enum Pane: String, CaseIterable, Identifiable {
    case map = "Map", known = "Known space", duplicates = "Duplicates"
    public var id: Self { self }
}

/// Known space for one scan (PLAN 2.5, 4.5, 4.6) and "What is this?" for folders it does not know (PLAN 4.8).
@Observable public final class KnownModel {
    struct Section: Identifiable {
        let title: String
        let rows: [KnownMatch]
        var id: String { title }
    }

    static let emptyText = "Nothing known here. The map shows everything."

    /// Wired by the collector: the ids to collect for a row, already checked by `Safety`.
    static var addToCollector: ((MapModel, [NodeID]) -> Void)?
    /// Replaced by UIShots with a fake model, since Apple Intelligence may be off.
    public static var makeExplainer: () -> FolderExplainer = { FolderExplainer() }

    let store: TreeStore
    /// The scan root's display path: "/" for the startup disk's Data volume.
    let rootPath: String
    @ObservationIgnored private let makeContext: () -> HomeContext
    @ObservationIgnored let explainer: FolderExplainer

    private(set) var loaded = false
    private(set) var sections: [Section] = []
    private(set) var context: HomeContext?
    /// Known place titles by node, for the badges in the list and the hover card.
    private(set) var labels: [NodeID: String] = [:]
    /// Device backup and simulator sentences read from their property lists, by node.
    private(set) var sentences: [NodeID: String] = [:]
    /// Every match, for telling which rows hold another row.
    @ObservationIgnored private var all: [KnownMatch] = []
    /// The simulator systems installed on this Mac; nil when that cannot be told. Replaced in tests.
    public static var installedSimulatorSystems: () -> Set<String>? = {
        let images = NSDictionary(contentsOfFile: "/Library/Developer/CoreSimulator/Images/images.plist")?["images"]
        return (images as? [[String: Any]])
            .map { Set($0.compactMap { ($0["runtimeInfo"] as? [String: Any])?["bundleIdentifier"] as? String }) }
    }

    init(store: TreeStore, rootPath: String, context: @escaping () -> HomeContext = { .current() },
         explainer: FolderExplainer = KnownModel.makeExplainer()) {
        self.store = store
        self.rootPath = rootPath
        self.makeContext = context
        self.explainer = explainer
    }

    static func rootPath(scanRoot: String) -> String {
        scanRoot == Volumes.dataVolume ? "/" : DisplayPaths().display(scanRoot)
    }

    var isEmpty: Bool { loaded && sections.isEmpty }

    /// Finds the known places in the tree; called when the scan is done.
    func load() async {
        let context = makeContext()
        let all = await store.knownPlaces(rootPath: rootPath, context: context, minimumSize: 0)
        self.context = context
        sections = Self.sections(all)
        // Downloads holds new files too, so only its old files carry the label: no badge.
        labels = Dictionary(all.filter { $0.place.children != .filesOlderThanAYear }.map { ($0.node, $0.place.title) },
                            uniquingKeysWith: { a, _ in a })
        self.all = all
        let simulators = all.filter { $0.place.id == "simulator" }
        let installed = simulators.isEmpty ? nil : Self.installedSimulatorSystems()
        sentences = Dictionary(uniqueKeysWithValues: all.compactMap { match in
            switch match.place.id {
            case "deviceBackup": Self.backupSentence(match.path).map { (match.node, $0) }
            case "simulator": Self.simulatorSentence(match.path, installed: installed).map { (match.node, $0) }
            default: nil
            }
        })
        loaded = true
    }

    /// General and developer rows from 50 MB, Claude rows whenever present (PLAN 1, 4.6); each group largest first.
    static func sections(_ matches: [KnownMatch]) -> [Section] {
        let shown = matches.filter { $0.place.group == .claude || $0.size >= KnownPlaces.minimumSize }
            .sorted { $0.size > $1.size }
        return [Section(title: "Apps and macOS", rows: shown.filter { $0.place.group == .general }),
                Section(title: "Developer", rows: shown.filter { $0.place.group == .developer }),
                Section(title: "Claude", rows: shown.filter { $0.place.group == .claude })]
            .filter { !$0.rows.isEmpty }
    }

    func sentence(_ match: KnownMatch) -> String { sentences[match.node] ?? match.place.sentence }

    func notes(_ match: KnownMatch) -> [String] {
        var notes = context.map { KnownPlaces.notes(for: match.place, in: $0) } ?? []
        // Mostly clones: the size is true on disk, but not all of it comes back (PLAN 1.6).
        if match.shared > 0, match.shared >= match.size / 2 { notes.append(KnownPlaces.sharedNote(match.shared)) }
        return notes
    }

    /// The home folder as "~".
    func shortPath(_ path: String) -> String {
        guard let home = context?.home, path.hasPrefix(home + "/") else { return path }
        return "~" + path.dropFirst(home.count)
    }

    func label(_ id: NodeID) -> [String] { labels[id].map { [$0] } ?? [] }

    private static func backupSentence(_ path: String) -> String? {
        guard let info = NSDictionary(contentsOfFile: path + "/Info.plist"),
              let device = info["Device Name"] as? String, let date = info["Last Backup Date"] as? Date else { return nil }
        return KnownPlaces.backupSentence(device: device, date: date)
    }

    /// The sentence for one simulator from its `device.plist`. A simulator is called not installed only when the
    /// list of installed systems could be read and does not hold its system.
    static func simulatorSentence(_ path: String, installed: Set<String>?) -> String? {
        guard let device = NSDictionary(contentsOfFile: path + "/device.plist"),
              let name = device["name"] as? String, let runtime = device["runtime"] as? String else { return nil }
        let there = installed.map { $0.contains { runtime == $0 || runtime.hasPrefix($0 + "-") } } ?? true
        return KnownPlaces.simulatorSentence(name: name, runtime: runtime, installed: there)
    }

    // MARK: Add to Collector

    /// The row itself if `Safety` allows it, otherwise what is inside that it allows (docs/phases/5-core.md).
    /// Downloads offers only its old files.
    func collectable(_ match: KnownMatch) async -> [NodeID] {
        guard match.place.collectable, let context else { return [] }
        func allowed(_ id: NodeID) async -> Bool {
            if case .refused = await store.safety(id, rootPath: rootPath, context: context) { return false }
            return true
        }
        // Rows inside this one that do not come back, such as a leftover drag copy inside the caches: they stay
        // out, so this row's sentence stays true. Collect them from their own row.
        let kept = all.filter { !$0.place.comesBack && $0.node != match.node && $0.path.hasPrefix(match.path + "/") }
        if kept.isEmpty, match.place.children != .filesOlderThanAYear, await allowed(match.node) { return [match.node] }
        var result: [NodeID] = []
        for id in match.children.isEmpty ? Array(await store.info(match.node).children) : match.children.map(\.id) {
            if !kept.isEmpty {
                let path = DisplayPaths().display(await store.path(id))
                if kept.contains(where: { $0.path == path || $0.path.hasPrefix(path + "/") }) { continue }
            }
            if await allowed(id) { result.append(id) }
        }
        return result
    }

    // MARK: What is this?

    enum Answer: Equatable {
        case asking
        case guess(FolderExplainer.Answer)
        /// Inside a known place after all: its own sentence, no guess.
        case known(title: String, sentence: String)
        case failed(String)
    }

    struct Explanation: Equatable {
        let id: NodeID
        let name: String
        var answer: Answer
    }

    /// The open answer card.
    var explanation: Explanation?
    /// Answers kept for the session only (PLAN 4.8).
    @ObservationIgnored private var answers: [NodeID: Answer] = [:]

    /// Offered for folders without a known label, and only when the on-device model is there.
    func canExplain(_ id: NodeID, flags: NodeFlags) -> Bool {
        explainer.isAvailable && flags.isFolder && labels[id] == nil
    }

    /// The answer for a node already asked about, for the hover card.
    func answer(for id: NodeID) -> Answer? { explanation?.id == id ? explanation?.answer : answers[id] }

    func explain(_ id: NodeID, name: String) {
        if let answer = answers[id] {
            explanation = Explanation(id: id, name: name, answer: answer)
            return
        }
        explanation = Explanation(id: id, name: name, answer: .asking)
        Task {
            let answer: Answer
            let path = id == 0 ? rootPath : DisplayPaths().display(await store.path(id))
            if let context, let place = KnownPlaces.place(for: path, in: context) {
                answer = .known(title: place.title, sentence: place.sentence)
            } else {
                do {
                    answer = .guess(try await explainer.explain(path: path, children: await store.largestChildNames(id)))
                } catch {
                    answer = .failed("No answer: \(error.localizedDescription)")
                }
            }
            answers[id] = answer
            if explanation?.id == id { explanation?.answer = answer }
        }
    }
}
