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

    @Test func jsonWithoutAutoSendDecodesToFalse() throws {
        let json = ##"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"A","prompt":"p","icon":"play.fill","ringColor":"#8E8E93","folder":"/tmp"}"##
        let button = try JSONDecoder().decode(PanelButton.self, from: Data(json.utf8))
        #expect(button.autoSend == false)
    }

    @Test func autoSendTrueRoundTrips() throws {
        let button = PanelButton(name: "A", prompt: "a", autoSend: true)
        let data = try JSONEncoder().encode(button)
        #expect(String(decoding: data, as: UTF8.self).contains("\"autoSend\":true"))
        #expect(try JSONDecoder().decode(PanelButton.self, from: data) == button)
    }

    @Test func autoSendDefaultsToFalse() {
        #expect(PanelButton(name: "A", prompt: "a").autoSend == false)
    }

    @Test func defaultFolderWithAutoSendWillAutoSend() {
        let b = PanelButton(name: "A", prompt: "a", autoSend: true)
        #expect(b.autoSendEligible)
        #expect(b.willAutoSend)
    }

    @Test func defaultFolderWithTrailingSlashWillAutoSend() {
        let b = PanelButton(name: "A", prompt: "a", folder: PanelButton.defaultFolder + "/", autoSend: true)
        #expect(b.willAutoSend)
    }

    @Test func otherFolderNeverAutoSends() {
        let b = PanelButton(name: "A", prompt: "a", folder: "/tmp/other", autoSend: true)
        #expect(!b.autoSendEligible)
        #expect(!b.willAutoSend)
    }

    @Test func autoSendFalseNeverAutoSends() {
        let b = PanelButton(name: "A", prompt: "a", autoSend: false)
        #expect(b.autoSendEligible)
        #expect(!b.willAutoSend)
    }

    @Test func sanitisedClearsAutoSendForOtherFolderAndKeepsItForDefault() {
        let other = PanelButton(name: "A", prompt: "a", folder: "/tmp/other", autoSend: true).sanitised()
        #expect(other.autoSend == false)
        let def = PanelButton(name: "A", prompt: "a", autoSend: true).sanitised()
        #expect(def.autoSend == true)
    }

    @Test func willAutoSendImpliesLinkHasNoFolder() {
        let d = PanelButton.defaultFolder
        for folder in [d, d + "/", d + "/./"] {
            let b = PanelButton(name: "A", prompt: "a b", folder: folder, autoSend: true)
            #expect(b.willAutoSend)
            let url = LinkBuilder.url(prompt: b.prompt, folder: LinkBuilder.linkFolder(for: b.folder))
            #expect(url != nil)
            #expect(url?.absoluteString.contains("folder=") == false)
        }
    }
}
