import Foundation
import FoundationModels

/// A language model that answers one prompt under fixed instructions. Tests use a fake.
public protocol FolderModel: Sendable {
    var isAvailable: Bool { get }
    func respond(instructions: String, prompt: String) async throws -> String
}

/// The on-device model (macOS 26 API only). Nothing leaves the Mac.
public struct SystemFolderModel: FolderModel {
    public init() {}

    public var isAvailable: Bool { SystemLanguageModel.default.availability == .available }

    public func respond(instructions: String, prompt: String) async throws -> String {
        let session = LanguageModelSession(model: .default, instructions: instructions)
        return try await session.respond(to: prompt).content
    }
}

/// "What is this?" for a folder Known space does not recognise (PLAN 4.8). Names only, never contents; the answer
/// never changes safety rules or badges.
public struct FolderExplainer: Sendable {
    public static let label = "Guess by Apple Intelligence, on this Mac"
    public static let menuTitle = "What is this?"
    public static let childLimit = 30
    public static let instructions = """
        You explain folders on a Mac to someone deciding whether to remove them. You see only a folder's path and \
        the names of its largest items. Answer in one or two plain sentences, in UK English: what most likely made \
        the folder, and whether it comes back by itself if removed. If you are not sure, say "Not sure." and stop. \
        Do not invent facts.
        """

    public struct Answer: Sendable, Equatable {
        public var text: String
        public var label: String
    }

    let model: any FolderModel

    public init(model: any FolderModel = SystemFolderModel()) {
        self.model = model
    }

    /// Hide "What is this?" when this is false.
    public var isAvailable: Bool { model.isAvailable }

    /// `children` are the names of the folder's largest items, largest first; only the first 30 are sent.
    public func explain(path: String, children: [String]) async throws -> Answer {
        let text = try await model.respond(instructions: Self.instructions, prompt: Self.prompt(path: path, children: children))
        return Answer(text: text.trimmingCharacters(in: .whitespacesAndNewlines), label: Self.label)
    }

    static func prompt(path: String, children: [String]) -> String {
        let names = children.prefix(childLimit).map { "- " + $0 }.joined(separator: "\n")
        return "Folder: \(path)\nLargest items inside:\n" + (names.isEmpty ? "(empty)" : names)
    }
}
