import Testing
@testable import PanelCore

struct ButtonValidatorTests {
    func run(
        name: String = "Inbox",
        prompt: String = "Run the daily-inbox-triage skill",
        icon: String = "play.fill",
        color: String = "#8E8E93",
        folder: String = "/ok",
        iconExists: Bool = true,
        folderExists: Bool = true
    ) -> ValidationResult {
        ButtonValidator.validate(
            name: name, prompt: prompt, icon: icon, ringColor: color, folder: folder,
            iconExists: { _ in iconExists }, folderExists: { _ in folderExists }
        )
    }

    @Test func validInputHasNoErrorsOrNotes() {
        let result = run()
        #expect(result.isValid)
        #expect(!result.slashNote)
        #expect(!result.overCapNote)
    }

    @Test func blankNameAndPromptAreErrors() {
        let result = run(name: "  ", prompt: "\n ")
        #expect(result.nameError == "Enter a name")
        #expect(result.promptError == "Enter a prompt")
        #expect(!result.isValid)
    }

    @Test func blankOrUnknownIconIsAnError() {
        #expect(run(icon: " ").iconError == "Pick an icon")
        #expect(run(icon: "nope", iconExists: false).iconError == "No symbol called \"nope\"")
    }

    @Test func badColourIsAnError() {
        #expect(run(color: "#12").colorError == "Pick a colour")
    }

    @Test func missingFolderIsAnError() {
        #expect(run(folderExists: false).folderError == "Folder not found")
    }

    @Test func slashAndCapAreNotesNotErrors() {
        let result = run(prompt: "/context " + String(repeating: "a", count: LinkBuilder.promptCap))
        #expect(result.slashNote)
        #expect(result.overCapNote)
        #expect(result.isValid)
    }
}
