import Foundation
import Testing
@testable import PanelCore

struct ButtonStoreTests {
    // Swift Testing makes a fresh instance per test, so each test gets its own folder.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var store: ButtonStore { ButtonStore(fileURL: dir.appendingPathComponent("buttons.json")) }

    @Test func missingFileLoadsAsMissing() {
        #expect(store.load() == .missing)
    }

    @Test func saveThenLoadIsLossless() throws {
        let buttons = [
            PanelButton(name: "Inbox", prompt: "Run the daily-inbox-triage skill\nthen stop", icon: "tray.full", ringColor: "#34C759", folder: "/tmp/a b"),
            PanelButton(name: "🙂", prompt: "a&b", folder: "/x"),
        ]
        try store.save(buttons)
        #expect(store.load() == .loaded(buttons))
    }

    @Test func keepsThePreviousVersionBeforeEachSave() throws {
        let first = [PanelButton(name: "One", prompt: "1", folder: "/x")]
        let second = first + [PanelButton(name: "Two", prompt: "2", folder: "/x")]
        try store.save(first)
        #expect(!FileManager.default.fileExists(atPath: store.previousURL.path))
        try store.save(second)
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
        #expect(message.contains("version 2"))
    }

    @Test func defaultStoreLivesInApplicationSupport() {
        #expect(ButtonStore.defaultStore().fileURL.path.hasSuffix("Library/Application Support/Claude Panel/buttons.json"))
    }
}
