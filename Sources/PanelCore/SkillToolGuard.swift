import Foundation

/// `--tools` limits only built-in tools. A skill or command whose frontmatter `allowed-tools` names a
/// connector tool gets that tool approved without asking while the skill runs, which would bypass
/// BackgroundPolicy. This reads those entries and returns the ones a background run must pass as
/// `--disallowedTools`, or refuses when an entry can't be neutralised that way.
public enum SkillToolGuard {
    /// - Parameter files: the contents of every skill and command file (SkillFiles.read).
    /// - Returns: the connector tools to disallow, in order, without duplicates.
    public static func check(files: [String]) -> Result<[String], AllowRuleGuard.Refusal> {
        var disallowed: [String] = []
        for text in files {
            for entry in allowedTools(in: text) where entry.hasPrefix("mcp__") {
                if entry.contains("(") || entry.contains(")") {
                    return .failure(AllowRuleGuard.Refusal(
                        reason: "A skill's allowed-tools entry can't be passed on safely (\(entry)); background runs won't start"))
                }
                let segments = entry.components(separatedBy: "__")
                if segments.count < 3 || segments.contains(where: \.isEmpty) || entry.contains("*") {
                    // Disallowing it would remove the connector's reads too.
                    return .failure(AllowRuleGuard.Refusal(
                        reason: "A skill's allowed-tools grants a whole connector (\(entry)); background runs won't start"))
                }
                if BackgroundPolicy.decide(toolName: entry, paths: [], folder: "/x", home: "/h") != .allow,
                   !disallowed.contains(entry) {
                    disallowed.append(entry)
                }
            }
        }
        return .success(disallowed)
    }

    /// The entries of the top-level `allowed-tools` key in the YAML frontmatter: a comma or space
    /// separated string, a `[a, b]` flow list (over several lines too), or `- a` lines. Quotes and
    /// comments are dropped; commas and spaces inside parentheses stay part of the entry.
    /// A frontmatter block with no closing `---` runs to the end of the text, so a file cut off at
    /// the size cap is still checked.
    public static func allowedTools(in text: String) -> [String] {
        let lines = frontmatter(text)
        var tools: [String] = []
        var i = 0
        while i < lines.count {
            guard let value = value(of: "allowed-tools", in: lines[i]) else { i += 1; continue }
            var parts = [stripComment(value)]
            i += 1
            while i < lines.count, continuesValue(lines[i]) {
                parts.append(stripComment(lines[i]))
                i += 1
            }
            tools += entries(parts.joined(separator: "\n"))
        }
        return tools
    }

    /// The lines between the opening `---` and the closing `---` or `...`; none without an opening line.
    static func frontmatter(_ text: String) -> [String] {
        var body = Substring(text)
        if body.hasPrefix("\u{FEFF}") { body = body.dropFirst() }
        let lines = body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        guard let first = lines.first, trimTrailing(first) == "---" else { return [] }
        var result: [String] = []
        for line in lines.dropFirst() {
            let trimmed = trimTrailing(line)
            if trimmed == "---" || trimmed == "..." { break }
            result.append(line)
        }
        return result
    }

    /// The text after `key:` when the line is that top-level key, else nil.
    static func value(of key: String, in line: String) -> String? {
        guard line.hasPrefix(key) else { return nil }
        let rest = line.dropFirst(key.count).drop(while: { $0 == " " || $0 == "\t" })
        guard rest.first == ":" else { return nil }
        return String(rest.dropFirst())
    }

    /// Indented lines, `- item` lines, blank lines and comment lines continue a key's value.
    static func continuesValue(_ line: String) -> Bool {
        guard let first = line.first else { return true }
        if first == " " || first == "\t" || first == "-" || first == "#" { return true }
        return line.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Drops a `#` comment: one at the start of the line or after whitespace, outside quotes.
    static func stripComment(_ line: String) -> String {
        var quote: Character?
        var previous: Character = " "
        var index = line.startIndex
        while index < line.endIndex {
            let ch = line[index]
            if let open = quote {
                if ch == open { quote = nil }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch == "#" && previous.isWhitespace {
                return String(line[..<index])
            }
            previous = ch
            index = line.index(after: index)
        }
        return line
    }

    /// Splits on commas, brackets and whitespace outside parentheses; drops quotes and list dashes.
    static func entries(_ value: String) -> [String] {
        var result: [String] = []
        var current = ""
        var depth = 0
        func flush() {
            if !current.isEmpty && current != "-" && current != "|" && current != ">" { result.append(current) }
            current = ""
        }
        for ch in value {
            if ch == "\"" || ch == "'" { continue }
            if ch == "(" { depth += 1 }
            if ch == ")" { depth = max(0, depth - 1) }
            if depth == 0 && (ch == "," || ch == "[" || ch == "]" || ch.isWhitespace) {
                flush()
                continue
            }
            current.append(ch)
        }
        flush()
        return result
    }

    static func trimTrailing(_ s: String) -> String {
        var s = Substring(s)
        while let last = s.last, last == " " || last == "\t" { s = s.dropLast() }
        return String(s)
    }
}
