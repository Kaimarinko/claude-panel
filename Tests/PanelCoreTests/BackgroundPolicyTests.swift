import Foundation
import Testing
@testable import PanelCore

struct BackgroundPolicyTests {
    // MARK: tool names

    @Test(arguments: ["ToolSearch", "Skill", "TodoWrite"])
    func housekeepingToolsAreAllowed(name: String) {
        #expect(BackgroundPolicy.decide(toolName: name, paths: [], folder: "/f", home: "/h") == .allow)
    }

    @Test(arguments: [
        "mcp__claude_ai_Granola__search_meetings",
        "mcp__claude_ai_Granola__get_meeting_transcript",
        "mcp__claude_ai_Gmail__list_labels",
        "mcp__claude_ai_Gmail__get_thread",
        "mcp__claude_ai_Slack__slack_read_channel",
        "mcp__claude_ai_Notion__notion-search",
        "mcp__claude_ai_Notion__notion-fetch",
        "mcp__claude_ai_Atlassian_MCP__getJiraIssue",
        "mcp__claude_ai_Atlassian_MCP__searchJiraIssuesUsingJql",
        "mcp__claude_ai_HubSpot__query_crm_data",
        "mcp__metabase-mcp__list",
    ])
    func readConnectorToolsAreAllowed(name: String) {
        #expect(BackgroundPolicy.decide(toolName: name, paths: [], folder: "/f", home: "/h") == .allow)
    }

    @Test(arguments: [
        "mcp__claude_ai_Gmail__send_message",
        "mcp__claude_ai_Gmail__create_draft",
        "mcp__claude_ai_Gmail__trash_thread",
        "mcp__claude_ai_Slack__slack_send_message",
        "mcp__claude_ai_Notion__notion-update-page",
        "mcp__claude_ai_Google_Docs__update_doc",
        "mcp__claude_ai_Atlassian_MCP__executeRead",
        "mcp__claude_ai_Google_Drive__download_file_content",
        "mcp__claude_ai_Gmail__",
        "mcp__oops",
        "Bash", "Write", "Edit", "NotebookEdit", "WebFetch", "WebSearch", "Agent", "Frobnicate",
    ])
    func everythingElseIsDenied(name: String) {
        #expect(BackgroundPolicy.decide(toolName: name, paths: [], folder: "/f", home: "/h")
                == .deny(BackgroundPolicy.denyMessage))
    }

    @Test func wordsSplitsSeparatorsAndCamelCase() {
        #expect(BackgroundPolicy.words("searchJiraIssuesUsingJql") == ["search", "jira", "issues", "using", "jql"])
        #expect(BackgroundPolicy.words("notion-query-data_sources") == ["notion", "query", "data", "sources"])
        #expect(BackgroundPolicy.words("claude_ai_Google_Calendar") == ["claude", "ai", "google", "calendar"])
    }

    // MARK: file paths

    /// A scratch tree: <root>/folder (the button folder), <root>/outside, <root>/home/.claude,
    /// and <root>/folder/link → <root>/outside.
    private struct Tree {
        let root: URL
        var folder: String { root.appendingPathComponent("folder").path }
        var outside: String { root.appendingPathComponent("outside").path }
        var home: String { root.appendingPathComponent("home").path }

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("policy-\(UUID().uuidString)")
            let fm = FileManager.default
            for dir in ["folder/sub", "outside", "home/.claude/skills/demo"] {
                try fm.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: true)
            }
            try Data("x".utf8).write(to: root.appendingPathComponent("outside/secret.txt"))
            try Data("x".utf8).write(to: root.appendingPathComponent("folder/sub/notes.md"))
            try fm.createSymbolicLink(atPath: root.appendingPathComponent("folder/link").path,
                                      withDestinationPath: root.appendingPathComponent("outside").path)
        }

        func decide(_ tool: String, _ paths: [String]?) -> PolicyDecision {
            BackgroundPolicy.decide(toolName: tool, paths: paths, folder: folder, home: home)
        }
    }

    @Test func readInsideTheFolderIsAllowed() throws {
        let t = try Tree()
        #expect(t.decide("Read", [t.folder + "/sub/notes.md"]) == .allow)
        #expect(t.decide("Read", ["sub/notes.md"]) == .allow)          // relative to the folder
        #expect(t.decide("Glob", [t.folder + "/**/*.md"]) == .allow)    // pattern under the folder
        #expect(t.decide("Grep", []) == .allow)                         // no path = the folder
    }

    @Test func readOutsideTheFolderIsDenied() throws {
        let t = try Tree()
        let deny = PolicyDecision.deny(BackgroundPolicy.denyMessage)
        #expect(t.decide("Read", [t.outside + "/secret.txt"]) == deny)
        #expect(t.decide("Read", [t.folder + "/../outside/secret.txt"]) == deny)
        #expect(t.decide("Read", ["../outside/secret.txt"]) == deny)
        #expect(t.decide("Glob", ["../**/*"]) == deny)
        #expect(t.decide("Read", [t.folder + "/sub/notes.md", t.outside + "/secret.txt"]) == deny)
    }

    @Test func symlinkOutOfTheFolderIsDenied() throws {
        let t = try Tree()
        let deny = PolicyDecision.deny(BackgroundPolicy.denyMessage)
        #expect(t.decide("Read", [t.folder + "/link/secret.txt"]) == deny)
        #expect(t.decide("Glob", [t.folder + "/link/**/*"]) == deny)  // doesn't exist literally; its existing prefix is resolved
    }

    @Test func dotClaudeUnderHomeIsAllowedButNotEscapes() throws {
        let t = try Tree()
        #expect(t.decide("Read", [t.home + "/.claude/skills/demo/SKILL.md"]) == .allow)
        #expect(t.decide("Read", ["~/.claude/skills/demo/SKILL.md"]) == .allow)
        #expect(t.decide("Read", [t.home + "/.claude/../outside.txt"]) == .deny(BackgroundPolicy.denyMessage))
    }

    @Test func nonStringPathIsDenied() throws {
        let t = try Tree()
        #expect(t.decide("Read", nil) == .deny(BackgroundPolicy.denyMessage))
    }
}
