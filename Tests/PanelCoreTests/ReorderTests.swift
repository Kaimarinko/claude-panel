import Foundation
import Testing
@testable import PanelCore

@MainActor
final class ReorderTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    deinit { try? FileManager.default.removeItem(at: dir) }

    @Test func finalIndexCases() {
        #expect(Reorder.finalIndex(from: 0, insertBefore: 2, count: 4) == 1)
        #expect(Reorder.finalIndex(from: 3, insertBefore: 0, count: 4) == 0)
        #expect(Reorder.finalIndex(from: 1, insertBefore: 1, count: 4) == 1)
        #expect(Reorder.finalIndex(from: 1, insertBefore: 2, count: 4) == 1)
        #expect(Reorder.finalIndex(from: 0, insertBefore: 4, count: 4) == 3)
        #expect(Reorder.finalIndex(from: 3, insertBefore: 4, count: 4) == 3)
    }

    @Test func appliedThroughModel() {
        let model = PanelModel(store: ButtonStore(fileURL: dir.appendingPathComponent("buttons.json")))
        for n in ["A", "B", "C", "D"] {
            #expect(model.add(PanelButton(name: n, prompt: "p", folder: "/x")))
        }
        func drop(_ name: String, before: Int) {
            let from = model.buttons.firstIndex { $0.name == name }!
            let to = Reorder.finalIndex(from: from, insertBefore: before, count: model.buttons.count)
            #expect(model.move(id: model.buttons[from].id, toIndex: to))
        }
        drop("A", before: 2)
        #expect(model.buttons.map(\.name) == ["B", "A", "C", "D"])
        drop("D", before: 0)
        #expect(model.buttons.map(\.name) == ["D", "B", "A", "C"])
        drop("D", before: 4)
        #expect(model.buttons.map(\.name) == ["B", "A", "C", "D"])
        drop("B", before: 2)
        #expect(model.buttons.map(\.name) == ["A", "B", "C", "D"])
    }
}
