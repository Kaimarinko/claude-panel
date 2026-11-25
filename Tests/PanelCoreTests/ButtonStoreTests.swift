import Foundation
import Testing
@testable import PanelCore

final class ButtonStoreTests {
    // Swift Testing makes a fresh instance per test, so each test gets its own folder.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var store: ButtonStore { ButtonStore(fileURL: dir.appendingPathComponent("buttons.json")) }

    deinit {
        // Restore permissions that a test may have removed, then clean up.
        if let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) {
            for case let url as URL in e { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
        }
        try? FileManager.default.removeItem(at: dir)
    }

    @Test func missingFileLoadsAsMissing() {
        #expect(store.load() == .missing)
    }

    @Test func existingFileWithoutAutoSendKeyStillLoads() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let json = ##"{"version":1,"buttons":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Old","prompt":"p","icon":"play.fill","ringColor":"#8E8E93","folder":"/tmp"}]}"##
        try json.write(to: dir.appendingPathComponent("buttons.json"), atomically: true, encoding: .utf8)
        guard case .loaded(let buttons) = store.load() else { Issue.record("did not load"); return }
        #expect(buttons.count == 1)
        #expect(buttons[0].name == "Old")
        #expect(buttons[0].mode == .fill)
    }

    @Test func v11AutoSendFileMigratesAndKeepsTheLegacyMirrorOnSave() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let json = ##"{"version":1,"buttons":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Old","prompt":"p","icon":"play.fill","ringColor":"#8E8E93","folder":"\##(PanelButton.defaultFolder)","autoSend":true}]}"##
        try Data(json.utf8).write(to: store.fileURL)
        guard case .loaded(let buttons) = store.load() else { Issue.record("did not load"); return }
        #expect(buttons[0].mode == .fillAndSend)
        try store.save(buttons, expectedSnapshot: try Data(contentsOf: store.fileURL))
        let text = String(decoding: try Data(contentsOf: store.fileURL), as: UTF8.self)
        #expect(text.contains("\"mode\""))
        #expect(text.contains("\"autoSend\""))
        // v1.1 reads only autoSend, so the mirrored value must be right, not just present.
        let v11 = try JSONDecoder().decode(V11.self, from: Data(contentsOf: store.fileURL))
        #expect(v11.buttons.first?.autoSend == true)
    }

    /// The shape v1.1 of the app decodes.
    private struct V11: Decodable {
        let buttons: [B]
        struct B: Decodable { let autoSend: Bool? }
    }

    @Test func saveThenLoadIsLossless() throws {
        let buttons = [
            PanelButton(name: "Inbox", prompt: "Run the daily-inbox-triage skill\nthen stop", icon: "tray.full", ringColor: "#34C759", folder: "/tmp/a b"),
            PanelButton(name: "🙂", prompt: "a&b", folder: "/x", mode: .background),
        ]
        try store.save(buttons, expectedSnapshot: nil)
        #expect(store.load() == .loaded(buttons))
    }

    @Test func keepsThePreviousVersionBeforeEachSave() throws {
        let first = [PanelButton(name: "One", prompt: "1", folder: "/x")]
        let second = first + [PanelButton(name: "Two", prompt: "2", folder: "/x")]
        let afterFirst = try store.save(first, expectedSnapshot: nil)
        #expect(!FileManager.default.fileExists(atPath: store.previousURL.path))
        try store.save(second, expectedSnapshot: afterFirst)
        let previous = try JSONDecoder().decode(ButtonFile.self, from: Data(contentsOf: store.previousURL))
        #expect(previous.buttons == first)
        #expect(store.load() == .loaded(second))
    }

    @Test func unparseableFileIsCorrupt() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: store.fileURL)
        guard case .corrupt = store.load() else {
            Issue.record("expected .corrupt")
            return
        }
    }

    @Test func unknownVersionIsCorrupt() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"{"version": 2, "buttons": []}"#.utf8).write(to: store.fileURL)
        guard case .corrupt(let message) = store.load() else {
            Issue.record("expected .corrupt")
            return
        }
        #expect(message == "Unsupported version 2; this app reads version 1.")
    }

    @Test func invalidJSONHasAShortMessage() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: store.fileURL)
        #expect(store.load() == .corrupt("Invalid JSON"))
    }

    @Test func missingFieldHasAShortMessage() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"{"version": 1}"#.utf8).write(to: store.fileURL)
        #expect(store.load() == .corrupt("Missing field 'buttons'"))
    }

    @Test func wrongTypeNamesThePath() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"{"version": 1, "buttons": "x"}"#.utf8).write(to: store.fileURL)
        #expect(store.load() == .corrupt("Wrong type at buttons"))
    }

    @Test func duplicateIdsAreCorrupt() throws {
        let b = PanelButton(name: "A", prompt: "a", folder: "/x")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(ButtonFile(version: 1, buttons: [b, b]))
        try data.write(to: store.fileURL)
        #expect(store.load() == .corrupt("Duplicate button id \(b.id.uuidString)"))
    }

    @Test func saveRefusesWhenTheFileChangedOnDisk() throws {
        let first = try store.save([PanelButton(name: "One", prompt: "1", folder: "/x")], expectedSnapshot: nil)
        let theirs = Data("{\"version\":1,\"buttons\":[]}".utf8)
        try theirs.write(to: store.fileURL)
        #expect(throws: ButtonStoreError.changedOnDisk) {
            try store.save([PanelButton(name: "Two", prompt: "2", folder: "/x")], expectedSnapshot: first)
        }
        #expect(try Data(contentsOf: store.fileURL) == theirs)
    }

    @Test func saveRefusesWhenAFileAppearedWhereNoneWasExpected() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let theirs = Data("{\"version\":1,\"buttons\":[]}".utf8)
        try theirs.write(to: store.fileURL)
        #expect(throws: ButtonStoreError.changedOnDisk) {
            try store.save([PanelButton(name: "Two", prompt: "2", folder: "/x")], expectedSnapshot: nil)
        }
        #expect(try Data(contentsOf: store.fileURL) == theirs)
    }

    @Test func defaultStoreLivesInApplicationSupport() {
        #expect(ButtonStore.defaultStore().fileURL.path.hasSuffix("Library/Application Support/Claude Panel/buttons.json"))
    }

    @Test func missingFieldInsideAButtonNamesThePath() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(##"{"version": 1, "buttons": [{"id": "\##(UUID().uuidString)", "prompt": "p", "icon": "i", "ringColor": "#000000", "folder": "/x"}]}"##.utf8).write(to: store.fileURL)
        #expect(store.load() == .corrupt("Missing field 'name' at buttons.0"))
    }

    @Test func invalidUUIDNamesThePath() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(##"{"version": 1, "buttons": [{"id": "nope", "name": "n", "prompt": "p", "icon": "i", "ringColor": "#000000", "folder": "/x"}]}"##.utf8).write(to: store.fileURL)
        #expect(store.load() == .corrupt("Invalid value at buttons.0.id"))
    }

    @Test func aFailedPreviousCopyLeavesTheOldPreviousIntact() throws {
        let first = try store.save([PanelButton(name: "One", prompt: "1", folder: "/x")], expectedSnapshot: nil)
        let second = try store.save([PanelButton(name: "Two", prompt: "2", folder: "/x")], expectedSnapshot: first)
        let previousBefore = try Data(contentsOf: store.previousURL)
        // Block the temp-copy step: the temp path is a directory whose contents can't be deleted.
        let temp = dir.appendingPathComponent(".buttons.previous.tmp")
        let sub = temp.appendingPathComponent("sub")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: sub.appendingPathComponent("f"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: sub.path)
        #expect(throws: (any Error).self) {
            try store.save([PanelButton(name: "Three", prompt: "3", folder: "/x")], expectedSnapshot: second)
        }
        #expect(try Data(contentsOf: store.previousURL) == previousBefore)
        #expect(try Data(contentsOf: store.fileURL) == second)
    }
}
