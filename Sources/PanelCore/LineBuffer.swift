import Foundation

/// Splits a byte stream into newline-terminated UTF-8 lines. Bytes are held until their line
/// ends, so a multi-byte character split across chunks decodes correctly.
public struct LineBuffer: Sendable {
    private var pending = Data()

    public init() {}

    /// Appends a chunk and returns every line it completed, without the newline.
    public mutating func append(_ chunk: Data) -> [String] {
        pending.append(chunk)
        var lines: [String] = []
        while let newline = pending.firstIndex(of: 0x0A) {
            lines.append(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self))
            pending.removeSubrange(pending.startIndex...newline)
        }
        return lines
    }

    /// The last line when the stream ended without a newline, or nil.
    public mutating func flush() -> String? {
        guard !pending.isEmpty else { return nil }
        defer { pending = Data() }
        return String(decoding: pending, as: UTF8.self)
    }
}
