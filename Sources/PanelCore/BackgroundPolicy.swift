import Foundation

public enum PolicyDecision: Equatable, Sendable {
    case allow
    case deny(String)
}

/// The read-only rule for background runs. Pure: it sees only the tool name, the tool's path
/// inputs, the button folder and the home directory.
public enum BackgroundPolicy {
    public static let denyMessage = "Claude Panel background runs are read-only: this tool can change or send data, so it isn't allowed."
    public static let outsideFolderMessage = "Claude Panel background runs can only read files in this button's folder and these parts of ~/.claude: skills, plugins, CLAUDE.md, voice-profile.md, project memory and scheduled-tasks. This path isn't one of them."
    public static let readVerbs: Set<String> = ["get", "list", "search", "read", "query", "fetch"]
    /// The CLI's built-in tools for a background run. The runner passes exactly this list as
    /// `--tools`, which removes every other built-in tool. That is what makes allowing Skill
    /// safe: a skill's `allowed-tools` could otherwise grant built-in tools behind the panel's
    /// back. If the runner ever stops passing it, Skill must be denied.
    public static let cliTools = ["Read", "Glob", "Grep", "ToolSearch", "Skill", "TodoWrite"]
    static let housekeeping: Set<String> = ["ToolSearch", "Skill", "TodoWrite"]
    static let fileReaders: Set<String> = ["Read", "Glob", "Grep"]
    /// Any of these words anywhere in a connector action name means write or egress.
    static let writeWords: Set<String> = [
        "create", "update", "delete", "remove", "send", "post", "write", "set", "add", "put",
        "patch", "upload", "move", "copy", "trash", "archive", "mark", "label", "share",
        "execute", "run", "apply", "submit", "publish", "merge", "invite", "schedule", "cancel",
        "reply", "forward", "respond", "clear", "restore", "duplicate", "insert", "append",
        "import", "certify", "url", "webhook", "http", "request",
        "purge", "destroy", "drop", "revoke", "grant", "approve", "transition", "assign", "edit",
        "modify", "save", "sync", "rename", "enable", "disable", "install", "comment", "close",
        "replace", "overwrite", "reset", "trigger", "invoke", "start", "stop", "deploy", "accept",
    ]

    /// - Parameter paths: the tool's path-like inputs (StreamProtocol.pathInputs); nil when one
    ///   of them wasn't a string, which is refused.
    public static func decide(toolName: String, paths: [String]?, folder: String, home: String) -> PolicyDecision {
        if housekeeping.contains(toolName) { return .allow }
        if fileReaders.contains(toolName) {
            guard isSafeRoot(folder), isSafeRoot(home), let paths,
                  paths.allSatisfy({ isAllowedPath($0, folder: folder, home: home) }) else {
                return .deny(outsideFolderMessage)
            }
            return .allow
        }
        if isReadOnlyConnectorTool(toolName) { return .allow }
        return .deny(denyMessage)
    }

    /// `mcp__<server>__<action>`. The `__` split is ambiguous, so every split point must pass:
    /// the action must start with a read verb (after skipping leading words that repeat the
    /// server's name, never a verb) and contain no write or egress word.
    public static func isReadOnlyConnectorTool(_ name: String) -> Bool {
        let segments = name.components(separatedBy: "__")
        guard segments.count >= 3, segments[0] == "mcp" else { return false }
        let rest = Array(segments.dropFirst())
        for k in 1..<rest.count {
            let server = rest[0..<k].joined(separator: "__")
            let action = rest[k...].joined(separator: "__")
            if !actionIsReadOnly(action, server: server) { return false }
        }
        return true
    }

    static func actionIsReadOnly(_ action: String, server: String) -> Bool {
        let serverWords = Set(words(server)).subtracting(["claude", "ai", "mcp"])
        var actionWords = words(action)
        while let first = actionWords.first, serverWords.contains(first),
              !readVerbs.contains(first), !writeWords.contains(first) {
            actionWords.removeFirst()
        }
        guard let verb = actionWords.first, readVerbs.contains(verb) else { return false }
        return !actionWords.contains(where: { writeWords.contains($0) })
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

    static func isSafeRoot(_ path: String) -> Bool {
        path.hasPrefix("/") && path != "/"
    }

    static func hasDotDot(_ path: String) -> Bool {
        path.split(separator: "/", omittingEmptySubsequences: true).contains("..")
    }

    /// Denies empty paths, bare `~`, and any path with a `..` component (before or after
    /// wildcards). Otherwise allows a path that, with symlinks resolved, is inside the button
    /// folder, or that (standardised, not symlink-resolved) is one of the allowed ~/.claude
    /// locations: skills/, plugins/, CLAUDE.md, voice-profile.md, projects/<dir>/memory/,
    /// scheduled-tasks/<task>/ (read-only, so a run can report a task's state; changing it is
    /// a follow-up step in the Claude app).
    /// ~/.claude is not symlink-resolved on purpose: skills entries are Kai's own symlinks into
    /// his skill repos, which can live outside the button folder.
    static func isAllowedPath(_ raw: String, folder: String, home: String) -> Bool {
        if raw.isEmpty || raw == "~" || hasDotDot(raw) { return false }
        let expanded = expand(raw, home: home, relativeTo: folder)
        if within(resolve(expanded), resolve(folder)) { return true }
        return isAllowedDotClaude(standardise(expanded), home: standardise(home))
    }

    static func isAllowedDotClaude(_ path: String, home: String) -> Bool {
        let base = home + "/.claude/"
        guard path.hasPrefix(base) else { return false }
        let rel = String(path.dropFirst(base.count))
        if rel == "CLAUDE.md" || rel == "voice-profile.md" { return true }
        if rel.hasPrefix("skills/") || rel.hasPrefix("plugins/") { return true }
        let parts = rel.split(separator: "/", omittingEmptySubsequences: true)
        if parts.count >= 2 && parts[0] == "scheduled-tasks" { return true }
        return parts.count >= 3 && parts[0] == "projects" && parts[2] == "memory"
    }

    static func expand(_ path: String, home: String, relativeTo base: String) -> String {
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
