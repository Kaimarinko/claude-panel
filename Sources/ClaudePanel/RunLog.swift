import Foundation

/// One line per background run in ~/Library/Logs/ClaudePanel.log. Never logs the answer text.
enum RunLog {
    static var url: URL { URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/ClaudePanel.log") }

    static func append(_ line: String) {
        let data = Data((line + "\n").utf8)
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: url.path, contents: data)
            return
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }

    static func timestamp(_ date: Date = Date()) -> String {
        ISO8601DateFormatter().string(from: date)
    }
}
