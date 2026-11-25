import Foundation
import Testing
@testable import PanelCore

struct LineBufferTests {
    @Test func returnsCompleteLinesOnly() {
        var b = LineBuffer()
        #expect(b.append(Data("one\ntw".utf8)) == ["one"])
        #expect(b.append(Data("o\nthree\n".utf8)) == ["two", "three"])
        #expect(b.flush() == nil)
    }

    @Test func keepsEmptyLines() {
        var b = LineBuffer()
        #expect(b.append(Data("a\n\nb\n".utf8)) == ["a", "", "b"])
    }

    @Test func multibyteCharacterSplitAcrossChunksSurvives() {
        var b = LineBuffer()
        let bytes = Array("café\n".utf8) // é is C3 A9
        let splitAt = bytes.count - 2      // between C3 and A9
        #expect(b.append(Data(bytes[..<splitAt])) == [])
        #expect(b.append(Data(bytes[splitAt...])) == ["café"])
    }

    @Test func flushReturnsTheUnterminatedTail() {
        var b = LineBuffer()
        _ = b.append(Data("x\ntail".utf8))
        #expect(b.flush() == "tail")
        #expect(b.flush() == nil)
    }
}
