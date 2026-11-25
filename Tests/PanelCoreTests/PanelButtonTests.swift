import Foundation
import Testing
@testable import PanelCore

struct PanelButtonTests {
    @Test func defaultsMatchTheSpec() {
        let button = PanelButton(name: "Inbox", prompt: "Run it")
        #expect(button.icon == "play.fill")
        #expect(button.ringColor == "#8E8E93")
        #expect(button.folder.hasSuffix("/Desktop/Claude"))
        #expect(button.folder.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path))
    }

    @Test func encodesAndDecodesLosslessly() throws {
        let file = ButtonFile(version: 1, buttons: [PanelButton(name: "A", prompt: "a\nb", icon: "tray.full", ringColor: "#34C759", folder: "/tmp/a b")])
        let data = try JSONEncoder().encode(file)
        #expect(try JSONDecoder().decode(ButtonFile.self, from: data) == file)
    }

    private static let baseJSON = ##""id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"A","prompt":"p","icon":"play.fill","ringColor":"#8E8E93","folder":"/tmp""##

    private func decode(_ extra: String) throws -> PanelButton {
        let json = "{" + Self.baseJSON + extra + "}"
        return try JSONDecoder().decode(PanelButton.self, from: Data(json.utf8))
    }

    @Test func jsonWithoutModeOrAutoSendDecodesToFill() throws {
        #expect(try decode("").mode == .fill)
    }

    @Test func legacyAutoSendTrueDecodesToFillAndSend() throws {
        #expect(try decode(##","autoSend":true"##).mode == .fillAndSend)
    }

    @Test func legacyAutoSendFalseDecodesToFill() throws {
        #expect(try decode(##","autoSend":false"##).mode == .fill)
    }

    @Test func modeWinsOverLegacyAutoSend() throws {
        #expect(try decode(##","mode":"background","autoSend":true"##).mode == .background)
    }

    @Test func unknownModeDecodesToFillInsteadOfFailing() throws {
        #expect(try decode(##","mode":"teleport""##).mode == .fill)
    }

    @Test func nonStringModeFailsToDecode() {
        #expect(throws: (any Error).self) { try decode(##","mode":1"##) }
    }

    @Test(arguments: PressMode.allCases)
    func modeRoundTripsWithALegacyMirror(mode: PressMode) throws {
        let button = PanelButton(name: "A", prompt: "a", mode: mode)
        let data = try JSONEncoder().encode(button)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"mode\":\"\(mode.rawValue)\""))
        #expect(text.contains("\"autoSend\":true") == (mode == .fillAndSend))
        #expect(text.contains("\"autoSend\":false") == (mode != .fillAndSend))
        #expect(try JSONDecoder().decode(PanelButton.self, from: data) == button)
    }

    @Test func modeDefaultsToFill() {
        #expect(PanelButton(name: "A", prompt: "a").mode == .fill)
    }

    @Test func defaultFolderFillAndSendWillAutoSend() {
        let b = PanelButton(name: "A", prompt: "a", mode: .fillAndSend)
        #expect(b.autoSendEligible)
        #expect(b.willAutoSend)
        #expect(!b.runsInBackground)
    }

    @Test func defaultFolderWithTrailingSlashWillAutoSend() {
        let b = PanelButton(name: "A", prompt: "a", folder: PanelButton.defaultFolder + "/", mode: .fillAndSend)
        #expect(b.willAutoSend)
    }

    @Test func otherFolderNeverAutoSends() {
        let b = PanelButton(name: "A", prompt: "a", folder: "/tmp/other", mode: .fillAndSend)
        #expect(!b.autoSendEligible)
        #expect(!b.willAutoSend)
    }

    @Test func fillAndBackgroundNeverAutoSend() {
        #expect(!PanelButton(name: "A", prompt: "a", mode: .fill).willAutoSend)
        #expect(!PanelButton(name: "A", prompt: "a", mode: .background).willAutoSend)
    }

    @Test func backgroundRunsInBackgroundInAnyFolder() {
        #expect(PanelButton(name: "A", prompt: "a", folder: "/tmp/other", mode: .background).runsInBackground)
    }

    @Test func sanitisedDropsFillAndSendForOtherFolderOnly() {
        #expect(PanelButton(name: "A", prompt: "a", folder: "/tmp/other", mode: .fillAndSend).sanitised().mode == .fill)
        #expect(PanelButton(name: "A", prompt: "a", mode: .fillAndSend).sanitised().mode == .fillAndSend)
        #expect(PanelButton(name: "A", prompt: "a", folder: "/tmp/other", mode: .background).sanitised().mode == .background)
    }

    @Test func willAutoSendImpliesLinkHasNoFolder() {
        let d = PanelButton.defaultFolder
        for folder in [d, d + "/", d + "/./"] {
            let b = PanelButton(name: "A", prompt: "a b", folder: folder, mode: .fillAndSend)
            #expect(b.willAutoSend)
            let url = LinkBuilder.url(prompt: b.prompt, folder: LinkBuilder.linkFolder(for: b.folder))
            #expect(url != nil)
            #expect(url?.absoluteString.contains("folder=") == false)
        }
    }
}
