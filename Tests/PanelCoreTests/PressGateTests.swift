import Testing
@testable import PanelCore

struct PressGateTests {
    @Test func beginReturnsIncreasingTokens() {
        var gate = PressGate()
        let a = gate.begin()
        let b = gate.begin()
        #expect(b > a)
    }

    @Test func onlyTheLatestTokenIsCurrent() {
        var gate = PressGate()
        let a = gate.begin()
        #expect(gate.isCurrent(a))
        let b = gate.begin()
        #expect(!gate.isCurrent(a))
        #expect(gate.isCurrent(b))
    }
}
