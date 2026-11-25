import Foundation

/// Text for notifications and the run log.
public enum RunSummary {
    public static let maxLineLength = 120

    public static func body(resultText: String, blockedCount: Int, connectorsNotReady: Bool) -> String {
        var lines = resultText.split(whereSeparator: \.isNewline)
            .map { clean(String($0)) }
            .filter { !$0.isEmpty && !isOnlyPunctuation($0) }
            .prefix(2)
            .map(cap)
        if lines.isEmpty { lines = ["Finished with no answer."] }
        if blockedCount > 0 { lines.append("\(blockedCount) \(blockedCount == 1 ? "tool" : "tools") blocked (read-only)") }
        if connectorsNotReady { lines.append("Some connectors weren't ready") }
        return lines.joined(separator: "\n")
    }

    /// A plain reason when a finished run is really a failure, else nil.
    public static func failureReason(resultText: String, isError: Bool) -> String? {
        let t = resultText.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.contains("claude_code_version_too_old") && (isError || t.hasPrefix("API Error")) {
            return "Claude command line too old: update the Claude app"
        }
        if t.hasPrefix("Not logged in") && (isError || t.contains("/login")) {
            return "Not signed in: run claude auth login"
        }
        guard isError else { return nil }
        let first = t.split(whereSeparator: \.isNewline).first.map { cap(clean(String($0))) } ?? ""
        return first.isEmpty ? "Run failed" : "Run failed: \(first)"
    }

    /// One tab-separated line per run for ~/Library/Logs/ClaudePanel.log. Never includes the answer.
    public static func logLine(timestamp: String, buttonName: String, sessionId: String?, outcome: String,
                               seconds: Int, deniedTools: [String]) -> String {
        let tools = deniedTools.map { field($0).replacingOccurrences(of: ",", with: "") }
        return [field(timestamp), field(buttonName), field(sessionId ?? "-"), field(outcome), "\(seconds)s",
                "blocked=" + tools.joined(separator: ",")]
            .joined(separator: "\t")
    }

    /// Tabs, newlines and other control characters become a space so a field can't break the line.
    private static func field(_ s: String) -> String {
        String(s.unicodeScalars.map { $0.properties.generalCategory == .control || $0.properties.isWhitespace && $0 != " " ? " " : Character($0) })
    }

    private static func isOnlyPunctuation(_ s: String) -> Bool {
        s.unicodeScalars.allSatisfy { CharacterSet.punctuationCharacters.contains($0) || CharacterSet.symbols.contains($0) }
    }

    /// Strips Markdown heading marks and bold markers so the notification reads as plain text.
    static func clean(_ line: String) -> String {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") {
            let rest = s.drop(while: { $0 == "#" })
            if rest.hasPrefix(" ") { s = String(rest) }
        }
        s = s.replacingOccurrences(of: "**", with: "")
        return s.trimmingCharacters(in: .whitespaces)
    }

    static func cap(_ s: String) -> String {
        s.count <= maxLineLength ? s : String(s.prefix(maxLineLength - 1)) + "…"
    }
}
