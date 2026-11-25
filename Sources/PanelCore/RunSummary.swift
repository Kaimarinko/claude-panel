import Foundation

/// Text for notifications and the run log.
public enum RunSummary {
    public static let maxLineLength = 120

    public static func body(resultText: String, blockedCount: Int, connectorsNotReady: Bool) -> String {
        var lines = resultText.split(whereSeparator: \.isNewline)
            .map { clean(String($0)) }
            .filter { !$0.isEmpty }
            .prefix(2)
            .map(cap)
        if lines.isEmpty { lines = ["Finished with no answer."] }
        if blockedCount > 0 { lines.append("\(blockedCount) \(blockedCount == 1 ? "tool" : "tools") blocked (read-only)") }
        if connectorsNotReady { lines.append("Some connectors weren't ready") }
        return lines.joined(separator: "\n")
    }

    /// A plain reason when a finished run is really a failure, else nil.
    public static func failureReason(resultText: String, isError: Bool) -> String? {
        if resultText.contains("claude_code_version_too_old") && (isError || resultText.hasPrefix("API Error")) {
            return "Claude command line too old: update the Claude app"
        }
        if resultText.hasPrefix("Not logged in") { return "Not signed in: run claude auth login" }
        guard isError else { return nil }
        let first = resultText.split(whereSeparator: \.isNewline).first.map { cap(clean(String($0))) } ?? ""
        return first.isEmpty ? "Run failed" : "Run failed: \(first)"
    }

    /// One tab-separated line per run for ~/Library/Logs/ClaudePanel.log. Never includes the answer.
    public static func logLine(timestamp: String, buttonName: String, sessionId: String?, outcome: String,
                               seconds: Int, deniedTools: [String]) -> String {
        let name = buttonName.map { $0 == "\t" || $0.isNewline ? " " : String($0) }.joined()
        return [timestamp, name, sessionId ?? "-", outcome, "\(seconds)s", "blocked=" + deniedTools.joined(separator: ",")]
            .joined(separator: "\t")
    }

    /// Strips Markdown heading marks and bold markers so the notification reads as plain text.
    static func clean(_ line: String) -> String {
        var s = line.trimmingCharacters(in: .whitespaces)
        while s.hasPrefix("#") { s.removeFirst() }
        s = s.replacingOccurrences(of: "**", with: "")
        return s.trimmingCharacters(in: .whitespaces)
    }

    static func cap(_ s: String) -> String {
        s.count <= maxLineLength ? s : String(s.prefix(maxLineLength - 1)) + "…"
    }
}
