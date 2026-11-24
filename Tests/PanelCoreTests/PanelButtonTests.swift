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
}
