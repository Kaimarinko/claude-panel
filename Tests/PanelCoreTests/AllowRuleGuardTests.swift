import Foundation
import Testing
@testable import PanelCore

struct AllowRuleGuardTests {
    static func settings(allow: [String]) -> Data {
        try! JSONSerialization.data(withJSONObject: ["permissions": ["allow": allow, "defaultMode": "bypassPermissions"]])
    }

    static func check(_ allow: [String]) -> Result<[String], AllowRuleGuard.Refusal> {
        AllowRuleGuard.check(settingsJSON: settings(allow: allow))
    }

    static func connectorRefusal(_ rule: String) -> AllowRuleGuard.Refusal {
        AllowRuleGuard.Refusal(reason: "A user allow rule grants a whole connector (\(rule)); background runs won't start")
    }

    @Test func missingFileOrNoAllowArrayDisallowsNothing() {
        #expect(AllowRuleGuard.check(settingsJSON: nil) == .success([]))
        #expect(AllowRuleGuard.check(settingsJSON: Data("{}".utf8)) == .success([]))
        #expect(AllowRuleGuard.check(settingsJSON: Data(#"{"permissions":{"defaultMode":"default"}}"#.utf8)) == .success([]))
    }

    @Test(arguments: ["", "not json", "[]", #"{"permissions":[]}"#, #"{"permissions":{"allow":"Bash"}}"#,
                      #"{"permissions":{"allow":["Read",3]}}"#])
    func unreadableSettingsRefuse(_ text: String) {
        #expect(AllowRuleGuard.check(settingsJSON: Data(text.utf8))
                == .failure(AllowRuleGuard.Refusal(reason: "Couldn't read ~/.claude/settings.json")))
    }

    @Test func kaisCurrentRulesPass() {
        // The live ~/.claude/settings.json on 25/11/2026: execute and retrieve are approved exceptions,
        // search and list pass the read-only policy.
        #expect(Self.check(["mcp__metabase-mcp__execute", "mcp__metabase-mcp__search",
                            "mcp__metabase-mcp__list", "mcp__metabase-mcp__retrieve"]) == .success([]))
    }

    @Test func exactToolsThePolicyAllowsAreKept() {
        #expect(Self.check(["mcp__claude_ai_Granola__search_meetings", "Skill", "ToolSearch", "TodoWrite"]) == .success([]))
    }

    @Test func exactToolsThePolicyDeniesAreDisallowed() {
        #expect(Self.check(["mcp__x__send_message", "Bash", "Write", "mcp__metabase-mcp__export"])
                == .success(["mcp__x__send_message", "Bash", "Write", "mcp__metabase-mcp__export"]))
    }

    @Test func ruleWithParensIsDisallowedAsWritten() {
        #expect(Self.check(["Read(//etc/**)", "Bash(git *)", "mcp__x__get_y"]) == .success(["Read(//etc/**)", "Bash(git *)"]))
    }

    @Test func duplicatesAreDisallowedOnce() {
        #expect(Self.check(["Bash", "Bash"]) == .success(["Bash"]))
    }

    @Test(arguments: ["mcp__metabase-mcp", "mcp__metabase-mcp__*", "mcp__x__get_*", "mcp__x__"])
    func wholeConnectorRulesRefuse(_ rule: String) {
        #expect(Self.check(["mcp__x__get_y", rule]) == .failure(Self.connectorRefusal(rule)))
    }

    @Test(arguments: ["Read", "Glob", "Grep"])
    func bareFileReaderRuleRefuses(_ rule: String) {
        // A bare rule would let the CLI read any path without asking the panel's path check.
        #expect(Self.check([rule]) == .failure(AllowRuleGuard.Refusal(
            reason: "A user allow rule grants \(rule) on every path; background runs won't start")))
    }

    @Test func nonConnectorWildcardRefuses() {
        #expect(Self.check(["Web*"]) == .failure(AllowRuleGuard.Refusal(
            reason: "A user allow rule uses a wildcard (Web*); background runs won't start")))
    }

    @Test func ruleWithCommaRefuses() {
        // --disallowedTools is comma-joined, so this rule can't be passed through intact.
        #expect(Self.check(["Bash(git add, git commit)"]) == .failure(AllowRuleGuard.Refusal(
            reason: "A user allow rule can't be passed on safely (Bash(git add, git commit)); background runs won't start")))
    }

    @Test func emptyRulesAreIgnored() {
        #expect(Self.check(["", "Bash"]) == .success(["Bash"]))
    }

    @Test func readsTheFileAtAPath() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("arg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(AllowRuleGuard.check(settingsAtPath: dir.path + "/missing.json") == .success([]))
        #expect(AllowRuleGuard.check(settingsAtPath: dir.path)
                == .failure(AllowRuleGuard.Refusal(reason: "Couldn't read ~/.claude/settings.json")))
        let file = dir.appendingPathComponent("settings.json")
        try Self.settings(allow: ["Bash"]).write(to: file)
        #expect(AllowRuleGuard.check(settingsAtPath: file.path) == .success(["Bash"]))
    }
}
