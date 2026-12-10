import Foundation
import Testing
@testable import PanelCore

final class DemoModeTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    deinit { try? FileManager.default.removeItem(at: dir) }

    @Test func flagIsRecognised() {
        #expect(DemoMode.isRequested(["/path/ClaudePanel", "--demo"]))
        #expect(!DemoMode.isRequested(["/path/ClaudePanel"]))
        #expect(!DemoMode.isRequested(["/path/ClaudePanel", "--demonstrate"]))
    }

    @Test func demoButtonsAreValidAndDistinct() {
        #expect(DemoMode.buttons.count == 6)
        #expect(Set(DemoMode.buttons.map(\.id)).count == 6)
        #expect(Set(DemoMode.buttons.map(\.name)).count == 6)
        // Show off all three press modes.
        #expect(Set(DemoMode.buttons.map(\.mode)) == Set(PressMode.allCases))
    }

    @Test func storeIsAFreshFileOutsideTheRealOne() throws {
        let store = try DemoMode.makeStore(in: dir)
        #expect(store.fileURL != ButtonStore.defaultStore().fileURL)
        #expect(store.fileURL.path.hasPrefix(dir.path))
        #expect(store.load() == .loaded(DemoMode.buttons))
    }

    @Test func makingTheStoreTwiceStartsClean() throws {
        let first = try DemoMode.makeStore(in: dir)
        try first.save([], expectedSnapshot: first.readFile())
        let second = try DemoMode.makeStore(in: dir)
        #expect(second.load() == .loaded(DemoMode.buttons))
    }
}
