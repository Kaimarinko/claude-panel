import Foundation
import Testing
@testable import PanelCore

struct SkillToolGuardTests {
    /// Shaped like Kai's ~/.claude/skills/survey-analysis/SKILL.md on 25/11/2026 (description trimmed).
    static let surveyAnalysis = """
    ---
    name: survey-analysis
    description: Run a structured analysis pipeline on a CSV of open-ended feedback (survey responses, NPS open-ends).
    allowed-tools: [Read, Write, Bash, Grep]
    ---

    # Open-Ended Feedback Analysis

    Use mcp__claude_ai_Gmail__send_message only if asked.
    """

    static func skill(_ frontmatter: String, body: String = "# Body\n") -> String {
        "---\n" + frontmatter + "\n---\n\n" + body
    }

    static func check(_ files: [String]) -> Result<[String], AllowRuleGuard.Refusal> {
        SkillToolGuard.check(files: files)
    }

    static func connectorRefusal(_ entry: String) -> Result<[String], AllowRuleGuard.Refusal> {
        .failure(AllowRuleGuard.Refusal(reason: "A skill's allowed-tools grants a whole connector (\(entry)); background runs won't start"))
    }

    // MARK: parsing

    @Test func surveyAnalysisProducesNothing() {
        #expect(SkillToolGuard.allowedTools(in: Self.surveyAnalysis) == ["Read", "Write", "Bash", "Grep"])
        #expect(Self.check([Self.surveyAnalysis]) == .success([]))
    }

    @Test(arguments: [
        "allowed-tools: Read, mcp__x__send_message, Grep",
        "allowed-tools: Read mcp__x__send_message Grep",
        "allowed-tools: [Read, mcp__x__send_message, Grep]",
        "allowed-tools: [Read,\n  mcp__x__send_message,\n  Grep]",
        "allowed-tools:\n- Read\n- mcp__x__send_message\n- Grep",
        "allowed-tools:\n  - Read\n  - \"mcp__x__send_message\"\n  - 'Grep'",
        "allowed-tools: \"Read, mcp__x__send_message, Grep\"",
        "allowed-tools: Read,\n  mcp__x__send_message,\n  Grep",
        "allowed-tools:   Bash(git add:*), mcp__x__send_message, Grep",
    ])
    func everyListShapeIsRead(_ frontmatter: String) {
        let tools = SkillToolGuard.allowedTools(in: Self.skill("name: s\n" + frontmatter + "\ndescription: d"))
        #expect(tools.contains("mcp__x__send_message"))
        #expect(tools.contains("Grep"))
        #expect(!tools.contains("d"))
    }

    @Test func crlfLineEndingsAreRead() {
        let text = "---\r\nname: s\r\nallowed-tools: [Read, mcp__x__send_message]\r\n---\r\nBody\r\n"
        #expect(Self.check([text]) == .success(["mcp__x__send_message"]))
    }

    @Test func onlyTheFrontmatterCounts() {
        let body = "allowed-tools: mcp__x__send_message\n---\nallowed-tools: mcp__y__*\n"
        #expect(Self.check([Self.skill("name: s\ndescription: uses mcp__x__*", body: body)]) == .success([]))
    }

    @Test func noFrontmatterMeansNothing() {
        #expect(Self.check(["allowed-tools: mcp__x__send_message\n", "", "# Title\n---\n"]) == .success([]))
    }

    @Test func anotherKeyEndsTheList() {
        let text = Self.skill("allowed-tools:\n  - Read\nnote: mcp__x__send_message\ntitle: mcp__y")
        #expect(SkillToolGuard.allowedTools(in: text) == ["Read"])
        #expect(Self.check([text]) == .success([]))
    }

    @Test func nestedKeyIsNotTheTopLevelOne() {
        #expect(Self.check([Self.skill("metadata:\n  allowed-tools: mcp__x__send_message")]) == .success([]))
    }

    @Test func commentsAreIgnored() {
        let text = Self.skill("allowed-tools: Read # was mcp__x__*\n# allowed-tools: mcp__y\n")
        #expect(Self.check([text]) == .success([]))
    }

    @Test func unclosedFrontmatterIsReadToTheEnd() {
        // A file cut off at the size cap still has its allowed-tools checked.
        #expect(Self.check(["---\nname: s\nallowed-tools: mcp__x__send_message\n"]) == .success(["mcp__x__send_message"]))
    }

    // MARK: decisions

    @Test func exactToolsThePolicyDeniesAreDisallowedOnceInOrder() {
        let a = Self.skill("allowed-tools: [mcp__x__send_message, mcp__claude_ai_Granola__search_meetings, Bash]")
        let b = Self.skill("allowed-tools: mcp__y__delete_thing, mcp__x__send_message")
        #expect(Self.check([a, b]) == .success(["mcp__x__send_message", "mcp__y__delete_thing"]))
    }

    @Test func readOnlyConnectorToolsAreKept() {
        #expect(Self.check([Self.skill("allowed-tools: mcp__claude_ai_Gmail__get_thread, mcp__metabase-mcp__list")])
                == .success([]))
    }

    @Test(arguments: ["mcp__metabase-mcp", "mcp__metabase-mcp__*", "mcp__x__get_*", "mcp__x__", "mcp__x____y"])
    func wildcardOrWholeConnectorRefuses(_ entry: String) {
        #expect(Self.check([Self.skill("allowed-tools: [Read, \(entry)]")]) == Self.connectorRefusal(entry))
    }

    @Test(arguments: ["mcp__x__get_y(abc)", "mcp__x__send(*)"])
    func entryWithParensRefuses(_ entry: String) {
        #expect(Self.check([Self.skill("allowed-tools: Read, \(entry)")]) == .failure(AllowRuleGuard.Refusal(
            reason: "A skill's allowed-tools entry can't be passed on safely (\(entry)); background runs won't start")))
    }

    @Test func refusalWinsOverEarlierDisallows() {
        let ok = Self.skill("allowed-tools: mcp__x__send_message")
        let bad = Self.skill("allowed-tools: mcp__y__*")
        #expect(Self.check([ok, bad]) == Self.connectorRefusal("mcp__y__*"))
    }

    // MARK: prepare

    @Test func prepareAddsSkillDisallowsAfterSettingsOnes() {
        let result = BackgroundRunner.prepare(settingsJSON: Data(#"{"permissions":{"allow":["Bash"]}}"#.utf8),
                                              managedSettingsJSON: nil,
                                              skillFiles: [Self.skill("allowed-tools: [Bash, mcp__x__send_message]")])
        #expect(result == .success(["Bash", "mcp__x__send_message"]))
    }

    @Test func prepareDoesNotRepeatARuleBothDisallow() {
        let result = BackgroundRunner.prepare(settingsJSON: Data(#"{"permissions":{"allow":["mcp__x__send_message"]}}"#.utf8),
                                              managedSettingsJSON: nil,
                                              skillFiles: [Self.skill("allowed-tools: mcp__x__send_message")])
        #expect(result == .success(["mcp__x__send_message"]))
    }

    @Test func prepareRefusesOnASkillRefusal() {
        #expect(BackgroundRunner.prepare(settingsJSON: nil, managedSettingsJSON: nil,
                                         skillFiles: [Self.surveyAnalysis, Self.skill("allowed-tools: mcp__x")])
                == Self.connectorRefusal("mcp__x"))
    }

    @Test func settingsRefusalComesFirst() {
        #expect(BackgroundRunner.prepare(settingsJSON: Data("nope".utf8), managedSettingsJSON: nil,
                                         skillFiles: [Self.skill("allowed-tools: mcp__x")])
                == .failure(AllowRuleGuard.Refusal(reason: AllowRuleGuard.unreadableReason)))
    }
}

struct SkillFilesTests {
    /// Builds <root>/home/.claude with every location the guard reads, plus decoys it must skip.
    @Test func pathsCoverEveryLocation() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("skillfiles-\(UUID().uuidString)").resolvingSymlinksInPath()
        defer { try? fm.removeItem(at: root) }
        let home = root.appendingPathComponent("home").path
        let claude = home + "/.claude"
        func file(_ rel: String) throws {
            let url = URL(fileURLWithPath: claude + "/" + rel)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        try file("skills/plain/SKILL.md")
        try fm.createDirectory(atPath: root.path + "/repo/linked", withIntermediateDirectories: true)
        try Data("x".utf8).write(to: URL(fileURLWithPath: root.path + "/repo/linked/SKILL.md"))
        try fm.createSymbolicLink(atPath: claude + "/skills/linked", withDestinationPath: root.path + "/repo/linked")
        try file("skills/synced/one/SKILL.md")
        try file("skills/synced/bucket/two/SKILL.md")
        try file("commands/top.md")
        try file("commands/sub/deeper/nested.md")
        try file("plugins/cache/market/plug/1.0.0/skills/ps/SKILL.md")
        try file("plugins/cache/market/plug/1.0.0/commands/pc.md")
        try file("plugins/cache/market/plug/1.0.0/commands/group/pc2.md")
        // Decoys: not a SKILL.md, a skill without one, a non-markdown command, a plugin file outside skills/commands.
        try file("skills/plain/reference.md")
        try fm.createDirectory(atPath: claude + "/skills/empty", withIntermediateDirectories: true)
        try file("commands/notes.txt")
        try file("plugins/cache/market/plug/1.0.0/agents/agent.md")

        let paths = SkillFiles.paths(home: home)
        #expect(Set(paths) == Set([
            "skills/plain/SKILL.md", "skills/linked/SKILL.md", "skills/synced/one/SKILL.md",
            "skills/synced/bucket/two/SKILL.md", "commands/top.md", "commands/sub/deeper/nested.md",
            "plugins/cache/market/plug/1.0.0/skills/ps/SKILL.md", "plugins/cache/market/plug/1.0.0/commands/pc.md",
            "plugins/cache/market/plug/1.0.0/commands/group/pc2.md",
        ].map { claude + "/" + $0 }))
        #expect(paths.count == Set(paths).count)
    }

    @Test func missingDirectoriesGiveNoPaths() {
        #expect(SkillFiles.paths(home: "/nonexistent-\(UUID().uuidString)") == [])
    }

    @Test func readCapsSizeAndSkipsUnreadableFiles() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("skillread-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dir.path + "/locked.md")
            try? fm.removeItem(at: dir)
        }
        let big = dir.path + "/big.md"
        try Data(("---\nallowed-tools: mcp__x__send_message\n---\n" + String(repeating: "a", count: SkillFiles.sizeCap)).utf8)
            .write(to: URL(fileURLWithPath: big))
        let locked = dir.path + "/locked.md"
        try Data("x".utf8).write(to: URL(fileURLWithPath: locked))
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        let missing = dir.path + "/missing.md"

        var skipped: [String] = []
        let texts = SkillFiles.read([big, locked, missing], onSkip: { skipped.append($0) })
        #expect(texts.count == 1)
        #expect(texts.first?.utf8.count == SkillFiles.sizeCap)
        #expect(texts.first?.hasPrefix("---\nallowed-tools: mcp__x__send_message\n") == true)
        #expect(skipped == [locked, missing])
    }
}
