import Combine
import Foundation
import Testing
@testable import PanelCore

@MainActor
final class PanelModelTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var fileURL: URL { dir.appendingPathComponent("buttons.json") }

    deinit { try? FileManager.default.removeItem(at: dir) }

    func makeModel() -> PanelModel { PanelModel(store: ButtonStore(fileURL: fileURL)) }
    func names(_ model: PanelModel) -> [String] { model.buttons.map(\.name) }

    func seeded(_ names: [String]) -> PanelModel {
        let model = makeModel()
        for name in names {
            #expect(model.add(PanelButton(name: name, prompt: "prompt " + name, folder: "/x")))
        }
        return model
    }

    @Test func stateDidChangeFiresAfterStoreOncePerRealChange() {
        let model = seeded(["A", "B"])
        var emissions: [PanelModel.State] = []
        var consistent = true
        let cancellable = model.stateDidChange.sink { emitted in
            emissions.append(emitted)
            if model.state != emitted { consistent = false }
        }
        #expect(model.add(PanelButton(name: "C", prompt: "p", folder: "/x")))
        #expect(emissions.count == 1)
        #expect(consistent)
        #expect(emissions.first == .ready(model.buttons))
        #expect(model.buttons.map(\.name) == ["A", "B", "C"])
        // A no-op move (already at that index) changes nothing, so it must not emit.
        #expect(model.move(id: model.buttons[0].id, toIndex: 0))
        #expect(emissions.count == 1)
        cancellable.cancel()
    }

    @Test func missingFileStartsEmptyWithoutWriting() {
        let model = makeModel()
        #expect(model.state == .ready([]))
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    @Test func addPersistsAcrossReloads() {
        _ = seeded(["A", "B"])
        #expect(names(makeModel()) == ["A", "B"])
    }

    @Test func updateReplacesTheMatchingButton() {
        let model = seeded(["A", "B"])
        var b = model.buttons[1]
        b.name = "B2"
        b.ringColor = "#FF453A"
        #expect(model.update(b))
        #expect(makeModel().buttons[1] == b)
    }

    @Test func duplicateInsertsACopyAfterTheOriginal() {
        let model = seeded(["A", "B"])
        let a = model.buttons[0]
        #expect(model.duplicate(id: a.id))
        #expect(names(model) == ["A", "A", "B"])
        let copy = model.buttons[1]
        #expect(copy.id != a.id)
        #expect(copy.prompt == a.prompt)
        #expect(copy.icon == a.icon)
        #expect(copy.ringColor == a.ringColor)
        #expect(copy.folder == a.folder)
    }

    @Test func deleteRemovesTheButton() {
        let model = seeded(["A", "B", "C"])
        #expect(model.delete(id: model.buttons[1].id))
        #expect(names(makeModel()) == ["A", "C"])
    }

    @Test func moveForwardAndBackward() {
        let model = seeded(["A", "B", "C", "D"])
        #expect(model.move(id: model.buttons[0].id, toIndex: 2))
        #expect(names(model) == ["B", "C", "A", "D"])
        #expect(model.move(id: model.buttons[3].id, toIndex: 0))
        #expect(names(model) == ["D", "B", "C", "A"])
        #expect(names(makeModel()) == ["D", "B", "C", "A"])
    }

    @Test func corruptFileBlocksChangesAndIsLeftUntouched() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let broken = Data("{ broken".utf8)
        try broken.write(to: fileURL)
        let model = makeModel()
        guard case .error = model.state else {
            Issue.record("expected error state")
            return
        }
        #expect(model.add(PanelButton(name: "A", prompt: "a", folder: "/x")) == false)
        #expect(model.lastSaveError != nil)
        #expect(try Data(contentsOf: fileURL) == broken)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("buttons.previous.json").path))
    }

    @Test func unknownIdIsReported() {
        let model = seeded(["A"])
        #expect(model.delete(id: UUID()) == false)
        #expect(model.lastSaveError == "That button no longer exists.")
        #expect(names(model) == ["A"])
    }

    @Test func noOpMutationDoesNotTouchThePreviousCopy() throws {
        let model = seeded(["A", "B"])
        #expect(model.delete(id: model.buttons[1].id))
        #expect(model.move(id: model.buttons[0].id, toIndex: 0))
        let previous = try JSONDecoder().decode(ButtonFile.self, from: Data(contentsOf: dir.appendingPathComponent("buttons.previous.json")))
        #expect(previous.buttons.map(\.name) == ["A", "B"])
    }

    @Test func editsOnDiskAreNotOverwritten() throws {
        let model = seeded(["A"])
        let theirs = try JSONEncoder().encode(ButtonFile(version: 1, buttons: [PanelButton(name: "Theirs", prompt: "t", folder: "/x")]))
        try theirs.write(to: fileURL)
        #expect(model.add(PanelButton(name: "B", prompt: "b", folder: "/x")) == false)
        #expect(model.lastSaveError == "buttons.json changed outside the panel, so it was reloaded. Try again.")
        #expect(try Data(contentsOf: fileURL) == theirs)
        #expect(names(model) == ["Theirs"])
        #expect(model.add(PanelButton(name: "B", prompt: "b", folder: "/x")))
        #expect(names(makeModel()) == ["Theirs", "B"])
    }

    @Test func aFileAppearingAfterAMissingLoadIsNotOverwritten() throws {
        let model = makeModel()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let theirs = try JSONEncoder().encode(ButtonFile(version: 1, buttons: [PanelButton(name: "Theirs", prompt: "t", folder: "/x")]))
        try theirs.write(to: fileURL)
        #expect(model.add(PanelButton(name: "A", prompt: "a", folder: "/x")) == false)
        #expect(try Data(contentsOf: fileURL) == theirs)
        #expect(names(model) == ["Theirs"])
    }

    @Test func aCorruptEditOnDiskReloadsIntoTheErrorState() throws {
        let model = seeded(["A"])
        try Data("{ broken".utf8).write(to: fileURL)
        #expect(model.add(PanelButton(name: "B", prompt: "b", folder: "/x")) == false)
        #expect(model.state == .error("Invalid JSON"))
    }

    @Test func unreadableReloadSaysSo() throws {
        let model = seeded(["A"])
        try Data("{ broken".utf8).write(to: fileURL)
        #expect(model.add(PanelButton(name: "B", prompt: "b", folder: "/x")) == false)
        #expect(model.lastSaveError == "buttons.json changed outside the panel and can't be read.")
    }

    @Test func addRefusesADuplicateId() throws {
        let model = seeded(["A"])
        let before = try Data(contentsOf: fileURL)
        #expect(model.add(model.buttons[0]) == false)
        #expect(model.lastSaveError == "A button with that id already exists.")
        #expect(try Data(contentsOf: fileURL) == before)
        #expect(names(model) == ["A"])
    }

    @Test func repeatedAddsKeepTheSnapshotCurrent() {
        let model = seeded(["A", "B", "C"])
        #expect(names(makeModel()) == ["A", "B", "C"])
        #expect(model.lastSaveError == nil)
    }

    @Test func saveFailureLeavesStateUnchanged() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let blocker = dir.appendingPathComponent("blocker")
        try Data("x".utf8).write(to: blocker)
        let model = PanelModel(store: ButtonStore(fileURL: blocker.appendingPathComponent("buttons.json")))
        #expect(model.add(PanelButton(name: "A", prompt: "a", folder: "/x")) == false)
        #expect(model.state == .ready([]))
        #expect(model.lastSaveError?.hasPrefix("Couldn't save") == true)
    }

    @Test func moveClampsOutOfRangeIndexes() {
        let model = seeded(["A", "B", "C"])
        #expect(model.move(id: model.buttons[0].id, toIndex: 99))
        #expect(names(model) == ["B", "C", "A"])
        #expect(model.move(id: model.buttons[2].id, toIndex: -5))
        #expect(names(model) == ["A", "B", "C"])
    }
}
