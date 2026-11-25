import Foundation

public enum PolicyDecision: Equatable, Sendable {
    case allow
    case deny(String)
}

/// The read-only rule for background runs. Pure: it sees only the tool name, the tool's path
/// inputs, the button folder and the home directory.
public enum BackgroundPolicy {
    public static let denyMessage = "Claude Panel background runs are read-only"
    public static let readVerbs: Set<String> = ["get", "list", "search", "read", "query", "fetch"]
    static let housekeeping: Set<String> = ["ToolSearch", "Skill", "TodoWrite"]
    static let fileReaders: Set<String> = ["Read", "Glob", "Grep"]

    /// - Parameter paths: the tool's path-like inputs (StreamProtocol.pathInputs); nil when one
    ///   of them wasn't a string, which is refused.
    public static func decide(toolName: String, paths: [String]?, folder: String, home: String) -> PolicyDecision {
        if housekeeping.contains(toolName) { return .allow }
        if fileReaders.contains(toolName) {
            guard let paths, paths.allSatisfy({ isAllowedPath($0, folder: folder, home: home) }) else {
                return .deny(denyMessage)
            }
            return .allow
        }
        if isReadOnlyConnectorTool(toolName) { return .allow }
        return .deny(denyMessage)
    }

    /// `mcp__<server>__<action>` whose action, after skipping words that repeat the server's
    /// name, starts with a read verb.
    public static func isReadOnlyConnectorTool(_ name: String) -> Bool {
        let parts = name.components(separatedBy: "__")
        guard parts.count >= 3, parts[0] == "mcp" else { return false }
        let server = parts[1..<(parts.count - 1)].joined(separator: "_")
        let serverWords = Set(words(server)).subtracting(["claude", "ai", "mcp"])
        var action = words(parts[parts.count - 1])
        while let first = action.first, serverWords.contains(first) { action.removeFirst() }
        guard let verb = action.first else { return false }
        return readVerbs.contains(verb)
    }

    /// Lowercased words, split on `_ - . space` and lower→upper camelCase boundaries.
    static func words(_ s: String) -> [String] {
        var result: [String] = []
        var current = ""
        var previousWasLower = false
        for ch in s {
            if ch == "_" || ch == "-" || ch == "." || ch == " " {
                if !current.isEmpty { result.append(current.lowercased()) }
                current = ""
                previousWasLower = false
                continue
            }
            if ch.isUppercase && previousWasLower && !current.isEmpty {
                result.append(current.lowercased())
                current = ""
            }
            current.append(ch)
            previousWasLower = ch.isLowercase || ch.isNumber
        }
        if !current.isEmpty { result.append(current.lowercased()) }
        return result
    }

    /// Inside the button folder after resolving symlinks, or inside ~/.claude after removing `..`.
    /// ~/.claude is not symlink-resolved on purpose: ~/.claude/skills entries are Kai's own
    /// symlinks into his skill repos, which can live outside the button folder.
    static func isAllowedPath(_ raw: String, folder: String, home: String) -> Bool {
        let expanded = expand(raw, home: home, relativeTo: folder)
        if within(resolve(expanded), resolve(folder)) { return true }
        return within(standardise(expanded), standardise(home + "/.claude"))
    }

    static func expand(_ path: String, home: String, relativeTo base: String) -> String {
        if path.isEmpty { return base }
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home + path.dropFirst(1) }
        if path.hasPrefix("/") { return path }
        return base + "/" + path
    }

    static func standardise(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }

    /// Resolves symlinks in the longest existing prefix, then re-appends the rest, so a glob
    /// pattern or a not-yet-existing file under a symlinked directory still resolves.
    static func resolve(_ path: String) -> String {
        var existing = URL(fileURLWithPath: path).standardizedFileURL
        var tail: [String] = []
        while existing.path != "/" && !FileManager.default.fileExists(atPath: existing.path) {
            tail.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        var resolved = existing.resolvingSymlinksInPath()
        for component in tail { resolved.appendPathComponent(component) }
        return resolved.path
    }

    static func within(_ path: String, _ root: String) -> Bool {
        path == root || path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }
}
