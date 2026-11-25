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

    @Test func longLineSplitAcrossManyChunksComesBackIntact() {
        var b = LineBuffer()
        let line = String((0..<300 * 1024).map { Character(UnicodeScalar(UInt8(97 + $0 % 26))) })
        let bytes = Data((line + "\n").utf8)
        var lines: [String] = []
        var offset = 0
        while offset < bytes.count {
            let end = min(offset + 64 * 1024, bytes.count)
            lines += b.append(bytes.subdata(in: offset..<end))
            offset = end
        }
        #expect(lines.count == 1)
        #expect(lines.first == line)
        #expect(b.flush() == nil)
    }

    @Test func severalLinesInOneChunkThenAPartialTail() {
        var b = LineBuffer()
        #expect(b.append(Data("one\ntwo\nthree\npart".utf8)) == ["one", "two", "three"])
        #expect(b.flush() == "part")
        #expect(b.flush() == nil)
    }

    @Test func aChunkThatIsJustANewlineGivesOneEmptyLine() {
        var b = LineBuffer()
        #expect(b.append(Data("\n".utf8)) == [""])
        #expect(b.flush() == nil)
    }
}
