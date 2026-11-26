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
        "mcp__claude_ai_Granola__get_meeting_transcript",
        "mcp__claude_ai_Gmail__search_threads",
        "mcp__claude_ai_Slack__slack_search_public_and_private",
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
        "mcp__x__get_or_create_folder",
        "mcp__x__readAndDelete",
        "mcp__claude_ai_Gmail__getDraftAndSend",
        "mcp__send_mail__send_list_purge",
        "mcp__x__fetch_url",
        "mcp__x__delete__get",
        "mcp__get__send_mail",
        "mcp__x__get_and_purge_cache",
        "mcp__x__get_and_revoke_token",
        "mcp__x__list_and_close",
        "mcp__x__get_and_reset",
        "mcp__x__get_and_replace",
        "mcp__x__read_and_overwrite",
        "mcp__x__get_and_trigger",
        "mcp__x__get_and_invoke",
        "mcp__x__list_and_start",
        "mcp__x__list_and_stop",
        "mcp__x__get_and_deploy",
        "mcp__x__get_and_accept",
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
        let deny = PolicyDecision.deny(BackgroundPolicy.outsideFolderMessage)
        #expect(t.decide("Read", [t.outside + "/secret.txt"]) == deny)
        #expect(t.decide("Read", [t.folder + "/../outside/secret.txt"]) == deny)
        #expect(t.decide("Read", ["../outside/secret.txt"]) == deny)
        #expect(t.decide("Glob", ["../**/*"]) == deny)
        #expect(t.decide("Read", [t.folder + "/sub/notes.md", t.outside + "/secret.txt"]) == deny)
    }

    @Test func symlinkOutOfTheFolderIsDenied() throws {
        let t = try Tree()
        let deny = PolicyDecision.deny(BackgroundPolicy.outsideFolderMessage)
        #expect(t.decide("Read", [t.folder + "/link/secret.txt"]) == deny)
        #expect(t.decide("Glob", [t.folder + "/link/**/*"]) == deny)  // doesn't exist literally; its existing prefix is resolved
    }

    @Test func dotClaudeUnderHomeIsAllowedButNotEscapes() throws {
        let t = try Tree()
        #expect(t.decide("Read", [t.home + "/.claude/skills/demo/SKILL.md"]) == .allow)
        #expect(t.decide("Read", ["~/.claude/skills/demo/SKILL.md"]) == .allow)
        #expect(t.decide("Read", [t.home + "/.claude/../outside.txt"]) == .deny(BackgroundPolicy.outsideFolderMessage))
    }

    @Test func nonStringPathIsDenied() throws {
        let t = try Tree()
        #expect(t.decide("Read", nil) == .deny(BackgroundPolicy.outsideFolderMessage))
    }

    // MARK: hardening

    @Test func emptyAndHomePathsAreDenied() throws {
        let t = try Tree()
        let deny = PolicyDecision.deny(BackgroundPolicy.outsideFolderMessage)
        #expect(t.decide("Read", [""]) == deny)
        #expect(t.decide("Read", ["~"]) == deny)
    }

    @Test func dotDotAnywhereIsDenied() throws {
        let t = try Tree()
        let deny = PolicyDecision.deny(BackgroundPolicy.outsideFolderMessage)
        #expect(t.decide("Read", [t.folder + "/link/../x"]) == deny)
        #expect(t.decide("Read", [t.folder + "/sub/../sub/notes.md"]) == deny)
        #expect(t.decide("Glob", [t.folder + "/**/../x"]) == deny)
        #expect(t.decide("Read", ["sub/../sub/notes.md"]) == deny)
    }

    @Test func unsafeRootsAreDenied() throws {
        let t = try Tree()
        let deny = PolicyDecision.deny(BackgroundPolicy.outsideFolderMessage)
        #expect(BackgroundPolicy.decide(toolName: "Grep", paths: [], folder: "/", home: t.home) == deny)
        #expect(BackgroundPolicy.decide(toolName: "Read", paths: ["/etc/hosts"], folder: "/", home: t.home) == deny)
        #expect(BackgroundPolicy.decide(toolName: "Read", paths: [t.folder + "/sub/notes.md"], folder: t.folder, home: "") == deny)
        #expect(BackgroundPolicy.decide(toolName: "Grep", paths: [], folder: "", home: t.home) == deny)
        #expect(BackgroundPolicy.decide(toolName: "Grep", paths: [], folder: "relative", home: t.home) == deny)
        #expect(BackgroundPolicy.decide(toolName: "Grep", paths: [], folder: t.folder, home: "/") == deny)
    }

    @Test func dotClaudeAllowanceIsNarrow() throws {
        let t = try Tree()
        let deny = PolicyDecision.deny(BackgroundPolicy.outsideFolderMessage)
        #expect(t.decide("Read", [t.home + "/.claude/history.jsonl"]) == deny)
        #expect(t.decide("Read", [t.home + "/.claude/projects/p/abc.jsonl"]) == deny)
        #expect(t.decide("Read", [t.home + "/.claude/file-history/a"]) == deny)
        #expect(t.decide("Read", [t.home + "/.claude/projects/memory/x"]) == deny)
        #expect(t.decide("Read", [t.home + "/.claude/projects/p/memory/MEMORY.md"]) == .allow)
        #expect(t.decide("Read", [t.home + "/.claude/skills/demo/SKILL.md"]) == .allow)
        #expect(t.decide("Read", [t.home + "/.claude/plugins/x/y.md"]) == .allow)
        #expect(t.decide("Read", [t.home + "/.claude/CLAUDE.md"]) == .allow)
        #expect(t.decide("Read", ["~/.claude/CLAUDE.md"]) == .allow)
        #expect(t.decide("Read", [t.home + "/.claude/voice-profile.md"]) == .allow)
    }

    /// Read-only access so a run can report whether a scheduled task already processed something
    /// (e.g. granola-watcher's processed_ids). Writing it is a follow-up step in the Claude app.
    @Test func scheduledTaskFilesAreReadableButNotTheirNeighbours() throws {
        let t = try Tree()
        let deny = PolicyDecision.deny(BackgroundPolicy.outsideFolderMessage)
        let watcher = t.home + "/.claude/scheduled-tasks/granola-watcher"
        #expect(t.decide("Read", [watcher + "/state.json"]) == .allow)
        #expect(t.decide("Glob", [watcher, watcher + "/state.json"]) == .allow)   // the exact call the Transcript run made
        #expect(t.decide("Read", [t.home + "/.claude/scheduled-tasks"]) == deny)  // the folder itself, not a task
        #expect(t.decide("Read", [t.home + "/.claude/scheduled-tasksX/a"]) == deny)
        #expect(t.decide("Read", [t.home + "/.claude/scheduled-tasks/../history.jsonl"]) == deny)
    }

    @Test func outsideFolderMessageNamesTheRealAllowance() {
        let m = BackgroundPolicy.outsideFolderMessage
        for place in ["skills", "plugins", "memory", "scheduled-tasks"] { #expect(m.contains(place)) }
        #expect(!m.contains("and ~/.claude,"))  // the old wording implied all of ~/.claude
    }

    @Test func grepAndGlobOutsideTheFolderAreDenied() throws {
        let t = try Tree()
        let deny = PolicyDecision.deny(BackgroundPolicy.outsideFolderMessage)
        #expect(t.decide("Grep", [t.outside]) == deny)
        #expect(t.decide("Glob", [t.outside + "/**/*"]) == deny)
    }

    /// Skill is allowed ONLY because the runner launches the CLI with
    /// `--tools Read,Glob,Grep,ToolSearch,Skill,TodoWrite` (Task 8).
    @Test func skillIsAllowed() {
        #expect(BackgroundPolicy.decide(toolName: "Skill", paths: nil, folder: "/f", home: "/h") == .allow)
    }

    @Test func cliToolsMatchesPolicySets() {
        #expect(Set(BackgroundPolicy.cliTools) == BackgroundPolicy.housekeeping.union(BackgroundPolicy.fileReaders))
    }
}
