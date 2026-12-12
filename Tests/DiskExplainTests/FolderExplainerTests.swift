import DiskCore
import Testing
@testable import DiskExplain

final class FakeModel: FolderModel, @unchecked Sendable {
    let isAvailable: Bool
    var instructions = "", prompt = ""
    init(available: Bool = true) { isAvailable = available }

    func respond(instructions: String, prompt: String) async throws -> String {
        self.instructions = instructions
        self.prompt = prompt
        return "  Build output from a JavaScript project. It comes back when the project is next built.\n"
    }
}

@Suite struct FolderExplainerTests {
    @Test func sendsPathAndThirtyNamesAndLabelsTheAnswer() async throws {
        let model = FakeModel()
        let explainer = FolderExplainer(model: model)
        let names = (1...40).map { "item \($0)" }
        let answer = try await explainer.explain(path: "/Users/anna/Code/app/node_modules", children: names)
        #expect(answer.label == "Guess by Apple Intelligence, on this Mac")
        #expect(answer.text == "Build output from a JavaScript project. It comes back when the project is next built.")
        #expect(model.instructions == FolderExplainer.instructions)
        #expect(model.prompt.contains("Folder: /Users/anna/Code/app/node_modules"))
        #expect(model.prompt.contains("- item 30\n") || model.prompt.hasSuffix("- item 30"))
        #expect(!model.prompt.contains("item 31"))
        #expect(model.instructions.contains("Not sure"))
    }

    @Test func hiddenWhenTheModelIsNotAvailable() {
        #expect(!FolderExplainer(model: FakeModel(available: false)).isAvailable)
    }

    @Test func textFollowsTheRules() {
        for text in [FolderExplainer.label, FolderExplainer.menuTitle, FolderExplainer.instructions] {
            #expect(TextRules.problems(text).isEmpty, "\(text)")
        }
    }
}
