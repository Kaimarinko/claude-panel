import Foundation
import Testing
@testable import PanelCore

final class ButtonStoreTests {
    // Swift Testing makes a fresh instance per test, so each test gets its own folder.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var store: ButtonStore { ButtonStore(fileURL: dir.appendingPathComponent("buttons.json")) }

    deinit { try? FileManager.default.removeItem(at: dir) }

    @Test func missingFileLoadsAsMissing() {
        #expect(store.load() == .missing)
    }

    @Test func saveThenLoadIsLossless() throws {
        let buttons = [
            PanelButton(name: "Inbox", prompt: "Run the daily-inbox-triage skill\nthen stop", icon: "tray.full", ringColor: "#34C759", folder: "/tmp/a b"),
            PanelButton(name: "🙂", prompt: "a&b", folder: "/x"),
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
}
