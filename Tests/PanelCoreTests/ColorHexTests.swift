import Testing
@testable import PanelCore

struct ColorHexTests {
    @Test func parsesSixDigitHexWithOrWithoutHash() {
        #expect(ColorHex.parse("#FF0000") == ColorHex.RGB(r: 1, g: 0, b: 0))
        #expect(ColorHex.parse("00ff00") == ColorHex.RGB(r: 0, g: 1, b: 0))
    }

    @Test(arguments: ["", "#FFF", "#GGGGGG", "+12345", "#1234567", "#12 456"])
    func rejectsInvalidHex(_ value: String) {
        #expect(ColorHex.parse(value) == nil)
    }

    @Test func formatsAndClamps() {
        #expect(ColorHex.format(r: 1, g: 0.5, b: 0) == "#FF8000")
        #expect(ColorHex.format(r: 2, g: -1, b: 0) == "#FF0000")
    }

    @Test func nanFormatsAsZeroInsteadOfTrapping() {
        #expect(ColorHex.format(r: .nan, g: 1, b: .nan) == "#00FF00")
    }

    @Test func roundTripsPresetColours() throws {
        for hex in ["#8E8E93", "#34C759", "#0A84FF", "#BF5AF2", "#FF375F", "#FF9F0A", "#FFD60A", "#FF453A"] {
            let rgb = try #require(ColorHex.parse(hex))
            #expect(ColorHex.format(r: rgb.r, g: rgb.g, b: rgb.b) == hex)
        }
    }
}
