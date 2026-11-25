import Foundation

/// Allow rules in ~/.claude/settings.json are applied by the CLI before it asks the panel, so they
/// would bypass BackgroundPolicy. This reads them and returns the rules a background run must pass
/// as `--disallowedTools` (deny beats allow), or refuses when a rule can't be neutralised that way.
public enum AllowRuleGuard {
    public struct Refusal: Error, Equatable, Sendable {
        public let reason: String
        public init(reason: String) { self.reason = reason }
    }

    public static let unreadableReason = "Couldn't read ~/.claude/settings.json"

    /// Kept as they are even though BackgroundPolicy would deny them. Approved by Kai on 25/11/2026.
    public static let approvedExceptions: Set<String> = ["mcp__metabase-mcp__execute", "mcp__metabase-mcp__retrieve"]

    /// A missing file allows nothing extra; a file that exists but can't be read refuses.
    public static func check(settingsAtPath path: String) -> Result<[String], Refusal> {
        guard FileManager.default.fileExists(atPath: path) else { return check(settingsJSON: nil) }
        guard let data = FileManager.default.contents(atPath: path) else { return .failure(Refusal(reason: unreadableReason)) }
        return check(settingsJSON: data)
    }

    /// - Parameter settingsJSON: the file's contents, or nil when there is no file.
    /// - Returns: the rules to disallow, in order, without duplicates.
    public static func check(settingsJSON: Data?) -> Result<[String], Refusal> {
        guard let settingsJSON else { return .success([]) }
        guard let object = (try? JSONSerialization.jsonObject(with: settingsJSON)) as? [String: Any] else {
            return .failure(Refusal(reason: unreadableReason))
        }
        guard let permissionsValue = object["permissions"] else { return .success([]) }
        guard let permissions = permissionsValue as? [String: Any] else { return .failure(Refusal(reason: unreadableReason)) }
        guard let allowValue = permissions["allow"] else { return .success([]) }
        guard let rules = allowValue as? [String] else { return .failure(Refusal(reason: unreadableReason)) }

        var disallowed: [String] = []
        for rule in rules where !rule.isEmpty && !approvedExceptions.contains(rule) {
            if rule.contains(",") {
                return .failure(Refusal(reason: "A user allow rule can't be passed on safely (\(rule)); background runs won't start"))
            }
            if rule.hasPrefix("mcp__") && !rule.contains("(") {
                let segments = rule.components(separatedBy: "__")
                if segments.count < 3 || segments.contains(where: \.isEmpty) || rule.contains("*") {
                    // Disallowing it would remove the connector's reads too.
                    return .failure(Refusal(reason: "A user allow rule grants a whole connector (\(rule)); background runs won't start"))
                }
            }
            if rule.contains("(") || rule.contains(")") {
                if !disallowed.contains(rule) { disallowed.append(rule) }
                continue
            }
            if rule.contains("*") {
                return .failure(Refusal(reason: "A user allow rule uses a wildcard (\(rule)); background runs won't start"))
            }
            if BackgroundPolicy.fileReaders.contains(rule) {
                // A bare rule skips the path check; disallowing it would remove the tool entirely.
                return .failure(Refusal(reason: "A user allow rule grants \(rule) on every path; background runs won't start"))
            }
            if BackgroundPolicy.decide(toolName: rule, paths: [], folder: "/x", home: "/h") != .allow,
               !disallowed.contains(rule) {
                disallowed.append(rule)
            }
        }
        return .success(disallowed)
    }
}
