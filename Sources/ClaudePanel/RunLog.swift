import Foundation

/// One line per background run in ~/Library/Logs/ClaudePanel.log. Never logs the answer text.
enum RunLog {
    static var url: URL { URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/ClaudePanel.log") }

    /// One O_APPEND open and one write per line, so concurrent appends can't interleave or overwrite.
    static func append(_ line: String) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(url.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        let bytes = Array((line + "\n").utf8)
        _ = bytes.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
    }
}
