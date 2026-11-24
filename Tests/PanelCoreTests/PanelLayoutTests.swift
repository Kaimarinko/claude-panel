import CoreGraphics
import Testing
@testable import PanelCore

struct PanelLayoutTests {
    @Test(arguments: [(0, 1), (3, 1), (4, 2), (7, 2), (8, 3)])
    func rowsIncludeThePlusSlot(buttonCount: Int, expectedRows: Int) {
        #expect(PanelLayout.rows(buttonCount: buttonCount) == expectedRows)
    }

    @Test func concreteSizes() {
        #expect(PanelLayout.gridWidth == 286)
        #expect(PanelLayout.size(buttonCount: 0) == CGSize(width: 318, height: 110))
        #expect(PanelLayout.size(buttonCount: 3) == CGSize(width: 318, height: 110))
        #expect(PanelLayout.size(buttonCount: 4) == CGSize(width: 318, height: 198))
        #expect(PanelLayout.errorSize == CGSize(width: 318, height: 120))
    }

    @Test func slotCircleRectsUseTopLeftOrigin() {
        #expect(PanelLayout.slotCircleRect(index: 0) == CGRect(x: 20, y: 16, width: 56, height: 56))
        #expect(PanelLayout.slotCircleRect(index: 3) == CGRect(x: 242, y: 16, width: 56, height: 56))
        #expect(PanelLayout.slotCircleRect(index: 4) == CGRect(x: 20, y: 104, width: 56, height: 56))
    }

    @Test func usableOnlyWithEnoughOverlap() {
        let screens = [CGRect(x: 0, y: 0, width: 1440, height: 900)]
        #expect(PanelLayout.isUsable(frame: CGRect(x: 1100, y: 700, width: 318, height: 110), screens: screens))
        #expect(!PanelLayout.isUsable(frame: CGRect(x: 5000, y: 700, width: 318, height: 110), screens: screens))
        #expect(!PanelLayout.isUsable(frame: CGRect(x: 1430, y: 700, width: 318, height: 110), screens: screens))
        #expect(!PanelLayout.isUsable(frame: CGRect(x: 100, y: 100, width: 318, height: 110), screens: []))
        // Exactly 40pt of overlap in both directions counts as usable.
        #expect(PanelLayout.isUsable(frame: CGRect(x: 1400, y: 860, width: 318, height: 110), screens: screens))
    }
}
