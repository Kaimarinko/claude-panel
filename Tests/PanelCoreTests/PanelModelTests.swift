import Foundation
import Testing
@testable import PanelCore

@MainActor
struct PanelModelTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var fileURL: URL { dir.appendingPathComponent("buttons.json") }

    func makeModel() -> PanelModel { PanelModel(store: ButtonStore(fileURL: fileURL)) }
    func names(_ model: PanelModel) -> [String] { model.buttons.map(\.name) }

    func seeded(_ names: [String]) -> PanelModel {
        let model = makeModel()
        for name in names {
            #expect(model.add(PanelButton(name: name, prompt: "prompt " + name, folder: "/x")))
        }
        return model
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
}
