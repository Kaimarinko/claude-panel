# Background Runs Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let a panel button run its prompt in a background Claude session with read-only tools, then notify Kai and open the result in the Claude app on click.

**Architecture:**
- The panel launches the Claude app's bundled command-line Claude in streaming JSON mode.
- It polls `mcp_status` until the connectors are ready, then sends the prompt.
- It answers every `can_use_tool` permission request itself, using a pure read-only rule.
- When the `result` message arrives, it posts a notification whose click opens `claude://resume?session=<id>`.
- Pure logic goes in `PanelCore` and is unit-tested: the mode, line splitting, the policy, protocol parsing and encoding, version picking, and summary text.
- Process, notification and UI work goes in the `ClaudePanel` app target.

**Tech Stack:** Swift 6.4 toolchain in Swift 5 language mode (`swift-tools-version:5.9`), SwiftPM, AppKit, SwiftUI, Foundation `Process`, UserNotifications, and Swift Testing. Command Line Tools only, no Xcode.

**Spec:** `docs/superpowers/specs/2026-11-25-background-runs-design.md`

**Repo root:** `/Users/kaimarinko/Desktop/Claude/Tools/claude-panel`, on branch `background-runs`. All paths are relative to it.

**Commit trailer:** every commit message ends with a blank line, then
`Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`

**Toolchain rules (from v1):**
- **Swift Testing only** (`import Testing`). XCTest is not available.
- **No SwiftUI `@State`, `@Entry` or other SwiftUI macros.** Their plugin ships only with Xcode. Use `@StateObject` holders, or `TimelineView` for animation.
- **`swift test` sometimes fails with "plugin for module 'TestingMacros' not found".** That is a toolchain flake: rerun the same command, up to 6 times.
- **Keep the code clean under Swift 6 checking:** `swift build -Xswiftc -swift-version -Xswiftc 6` must build with no new errors.

**Facts verified 25/11/2026 (details are in the spec):**
- **The bundled CLI:** it lives at `~/Library/Application Support/Claude/claude-code/<version>/<hash>/claude.app/Contents/MacOS/claude`, and today's version is 2.1.331, which runs `claude-opus-5-5`. The CLI at `~/.local/bin/claude` is 2.1.81, and the API refuses it with `claude_code_version_too_old`.
- **The launch arguments:** `-p --input-format stream-json --output-format stream-json --verbose --model claude-opus-5-5 --permission-mode default --permission-prompt-tool stdio --setting-sources user`. With these, every tool that needs approval arrives as a `control_request`/`can_use_tool` on stdout. The answer sent back on stdin decides it.
- **Connector readiness:** `{"type":"control_request","request_id":"x","request":{"subtype":"mcp_status"}}` returns `control_response.response.response.mcpServers[].status`, and all servers were ready about 4s after launch. The `system`/`init` message, which carries `session_id`, arrives only after the first user message.
- **Slash commands work in background runs.** `-p "/keybindings-help"` was handled by the CLI with 0 model turns.
- **Read-only shell commands skip the panel.** Claude Code approves commands like `echo` itself, without asking the panel. `touch` is sent to the panel.

---

## File structure

```
Sources/PanelCore/
  PressMode.swift            NEW  .fill / .fillAndSend / .background
  PanelButton.swift          MOD  `autoSend: Bool` → `mode: PressMode` (legacy key still decoded)
  LineBuffer.swift           NEW  Splits a byte stream into UTF-8 lines across chunk boundaries
  BackgroundPolicy.swift     NEW  The read-only allow/deny rule
  StreamProtocol.swift       NEW  Parse stream-json lines into StreamEvent; encode requests/answers
  CLILocator.swift           NEW  Version parsing and newest-version picking
  RunSummary.swift           NEW  Notification body, failure reasons, log line
  LinkBuilder.swift          MOD  + resumeURL(sessionId:)

Sources/ClaudePanel/
  CLIPaths.swift             NEW  Finds the bundled CLI and the nvm Node bin; builds the clean environment
  RunLog.swift               NEW  Appends to ~/Library/Logs/ClaudePanel.log
  BackgroundRunner.swift     NEW  One Process per run: launch, ready check, permissions, finish, stop, timeout
  Notifier.swift             NEW  UNUserNotificationCenter permission, posting, click → resume link
  RunRegistry.swift          NEW  ObservableObject: per-button run status; start/stop/open
  PanelCoordinator.swift     MOD  Background branch in run(); owns RunRegistry
  AppDelegate.swift          MOD  SIGPIPE ignore, Notifier + RunRegistry wiring, stop runs on quit
  PanelController.swift      MOD  Inject RunRegistry into the SwiftUI environment
  Views/ButtonEditorView.swift  MOD  "When pressed" picker replaces the checkbox
  Views/ButtonCircleView.swift  MOD  Moon badge, spinning arc, unread dot, run labels, menu items

Tests/PanelCoreTests/
  PanelButtonTests.swift     MOD  autoSend tests become mode tests
  ButtonStoreTests.swift     MOD  one expectation
  LineBufferTests.swift      NEW
  BackgroundPolicyTests.swift NEW
  StreamProtocolTests.swift  NEW
  CLILocatorTests.swift      NEW
  RunSummaryTests.swift      NEW
  LinkBuilderTests.swift     MOD  resume URL tests
```

---

### Task 1: PressMode replaces autoSend

**Files:**
- Create: `Sources/PanelCore/PressMode.swift`
- Modify: `Sources/PanelCore/PanelButton.swift`
- Modify: `Tests/PanelCoreTests/PanelButtonTests.swift`, `Tests/PanelCoreTests/ButtonStoreTests.swift:29`
- Modify: `Sources/ClaudePanel/Views/ButtonEditorView.swift` (keep it compiling. The picker comes in Task 10.)

- [ ] **Step 1: Write the failing tests.** Replace everything in `Tests/PanelCoreTests/PanelButtonTests.swift` from `@Test func jsonWithoutAutoSendDecodesToFalse` to the end of the struct with:

```swift
    private static let baseJSON = ##""id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"A","prompt":"p","icon":"play.fill","ringColor":"#8E8E93","folder":"/tmp""##

    private func decode(_ extra: String) throws -> PanelButton {
        let json = "{" + Self.baseJSON + extra + "}"
        return try JSONDecoder().decode(PanelButton.self, from: Data(json.utf8))
    }

    @Test func jsonWithoutModeOrAutoSendDecodesToFill() throws {
        #expect(try decode("").mode == .fill)
    }

    @Test func legacyAutoSendTrueDecodesToFillAndSend() throws {
        #expect(try decode(##","autoSend":true"##).mode == .fillAndSend)
    }

    @Test func legacyAutoSendFalseDecodesToFill() throws {
        #expect(try decode(##","autoSend":false"##).mode == .fill)
    }

    @Test func modeWinsOverLegacyAutoSend() throws {
        #expect(try decode(##","mode":"background","autoSend":true"##).mode == .background)
    }

    @Test func unknownModeDecodesToFillInsteadOfFailing() throws {
        #expect(try decode(##","mode":"teleport""##).mode == .fill)
    }

    @Test(arguments: PressMode.allCases)
    func modeRoundTripsAndDropsTheLegacyKey(mode: PressMode) throws {
        let button = PanelButton(name: "A", prompt: "a", mode: mode)
        let data = try JSONEncoder().encode(button)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"mode\":\"\(mode.rawValue)\""))
        #expect(!text.contains("autoSend"))
        #expect(try JSONDecoder().decode(PanelButton.self, from: data) == button)
    }

    @Test func modeDefaultsToFill() {
        #expect(PanelButton(name: "A", prompt: "a").mode == .fill)
    }

    @Test func defaultFolderFillAndSendWillAutoSend() {
        let b = PanelButton(name: "A", prompt: "a", mode: .fillAndSend)
        #expect(b.autoSendEligible)
        #expect(b.willAutoSend)
        #expect(!b.runsInBackground)
    }

    @Test func defaultFolderWithTrailingSlashWillAutoSend() {
        let b = PanelButton(name: "A", prompt: "a", folder: PanelButton.defaultFolder + "/", mode: .fillAndSend)
        #expect(b.willAutoSend)
    }

    @Test func otherFolderNeverAutoSends() {
        let b = PanelButton(name: "A", prompt: "a", folder: "/tmp/other", mode: .fillAndSend)
        #expect(!b.autoSendEligible)
        #expect(!b.willAutoSend)
    }

    @Test func fillAndBackgroundNeverAutoSend() {
        #expect(!PanelButton(name: "A", prompt: "a", mode: .fill).willAutoSend)
        #expect(!PanelButton(name: "A", prompt: "a", mode: .background).willAutoSend)
    }

    @Test func backgroundRunsInBackgroundInAnyFolder() {
        #expect(PanelButton(name: "A", prompt: "a", folder: "/tmp/other", mode: .background).runsInBackground)
    }

    @Test func sanitisedDropsFillAndSendForOtherFolderOnly() {
        #expect(PanelButton(name: "A", prompt: "a", folder: "/tmp/other", mode: .fillAndSend).sanitised().mode == .fill)
        #expect(PanelButton(name: "A", prompt: "a", mode: .fillAndSend).sanitised().mode == .fillAndSend)
        #expect(PanelButton(name: "A", prompt: "a", folder: "/tmp/other", mode: .background).sanitised().mode == .background)
    }

    @Test func willAutoSendImpliesLinkHasNoFolder() {
        let d = PanelButton.defaultFolder
        for folder in [d, d + "/", d + "/./"] {
            let b = PanelButton(name: "A", prompt: "a b", folder: folder, mode: .fillAndSend)
            #expect(b.willAutoSend)
            let url = LinkBuilder.url(prompt: b.prompt, folder: LinkBuilder.linkFolder(for: b.folder))
            #expect(url != nil)
            #expect(url?.absoluteString.contains("folder=") == false)
        }
    }
}
```

In `Tests/PanelCoreTests/ButtonStoreTests.swift`, change line 29 from `#expect(buttons[0].autoSend == false)` to `#expect(buttons[0].mode == .fill)`.

- [ ] **Step 2: Run the tests and confirm they fail to compile**

Run: `swift test --filter PanelButtonTests`
Expected: compile errors such as `cannot find 'PressMode' in scope` and `extra argument 'mode'`.

- [ ] **Step 3: Implement.** Create `Sources/PanelCore/PressMode.swift`:

```swift
/// What a button does when pressed.
public enum PressMode: String, Codable, CaseIterable, Sendable {
    /// Open a new Claude Code session with the prompt filled in; the user presses Enter.
    case fill
    /// As .fill, then press Enter automatically (default folder only).
    case fillAndSend
    /// Run the prompt in a background command-line session with read-only tools.
    case background
}
```

In `Sources/PanelCore/PanelButton.swift`, replace the stored `autoSend` property, the init, the coding keys, `init(from:)` and the auto-send helpers. Keep the `ButtonFile` struct as it is. The `PanelButton` struct becomes:

```swift
public struct PanelButton: Codable, Identifiable, Equatable, Sendable {
    public static let defaultIcon = "play.fill"
    public static let defaultRingColor = "#8E8E93"
    public static var defaultFolder: String { NSHomeDirectory() + "/Desktop/Claude" }

    public var id: UUID
    public var name: String
    public var prompt: String
    public var icon: String
    public var ringColor: String
    public var folder: String
    public var mode: PressMode

    public init(
        id: UUID = UUID(),
        name: String,
        prompt: String,
        icon: String = PanelButton.defaultIcon,
        ringColor: String = PanelButton.defaultRingColor,
        folder: String = PanelButton.defaultFolder,
        mode: PressMode = .fill
    ) {
        self.id = id
        self.name = name
        self.prompt = prompt
        self.icon = icon
        self.ringColor = ringColor
        self.folder = folder
        self.mode = mode
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, prompt, icon, ringColor, folder, mode
        /// Written by v1.1; read so old files keep their auto-send setting, never written.
        case autoSend
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        prompt = try c.decode(String.self, forKey: .prompt)
        icon = try c.decode(String.self, forKey: .icon)
        ringColor = try c.decode(String.self, forKey: .ringColor)
        folder = try c.decode(String.self, forKey: .folder)
        if let raw = try c.decodeIfPresent(String.self, forKey: .mode) {
            // An unknown value (a newer build's mode) falls back to the safest behaviour.
            mode = PressMode(rawValue: raw) ?? .fill
        } else {
            mode = (try c.decodeIfPresent(Bool.self, forKey: .autoSend) ?? false) ? .fillAndSend : .fill
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(prompt, forKey: .prompt)
        try c.encode(icon, forKey: .icon)
        try c.encode(ringColor, forKey: .ringColor)
        try c.encode(folder, forKey: .folder)
        try c.encode(mode, forKey: .mode)
    }

    /// Auto-send only works for the default folder: other folders show a trust prompt that an
    /// automatic Enter could accept.
    public var autoSendEligible: Bool { LinkBuilder.linkFolder(for: folder) == nil }
    public var willAutoSend: Bool { mode == .fillAndSend && autoSendEligible }
    public var runsInBackground: Bool { mode == .background }

    /// A copy that can never carry .fillAndSend for an ineligible folder.
    public func sanitised() -> PanelButton {
        var copy = self
        if copy.mode == .fillAndSend && !autoSendEligible { copy.mode = .fill }
        return copy
    }
}
```

In `Sources/ClaudePanel/Views/ButtonEditorView.swift`, make this interim change so the app still builds:
- `@Published var autoSend: Bool { didSet { saveError = nil } }` → `@Published var mode: PressMode { didSet { saveError = nil } }`
- In `Draft.init`: `autoSend = start.autoSend` → `mode = start.mode`
- The `autoSendBinding` body becomes `Binding(get: { draft.mode == .fillAndSend && folderIsDefault }, set: { draft.mode = $0 ? .fillAndSend : .fill })`
- In `save`: `button.autoSend = draft.autoSend` → `button.mode = draft.mode`, and the `add` call's `autoSend: draft.autoSend` → `mode: draft.mode`

- [ ] **Step 4: Run the tests and the build, and confirm they pass**

Run: `swift test` (rerun if you hit the TestingMacros flake), then `swift build`
Expected: all tests pass, including the new ones, and the build succeeds.

- [ ] **Step 5: Commit**

```bash
git add Sources/PanelCore/PressMode.swift Sources/PanelCore/PanelButton.swift Tests/PanelCoreTests/PanelButtonTests.swift Tests/PanelCoreTests/ButtonStoreTests.swift Sources/ClaudePanel/Views/ButtonEditorView.swift
git commit -m "PanelCore: replace autoSend with a three-way PressMode, still reading old files

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 2: LineBuffer

**Files:**
- Create: `Sources/PanelCore/LineBuffer.swift`
- Test: `Tests/PanelCoreTests/LineBufferTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
import Foundation
import Testing
@testable import PanelCore

struct LineBufferTests {
    @Test func returnsCompleteLinesOnly() {
        var b = LineBuffer()
        #expect(b.append(Data("one\ntw".utf8)) == ["one"])
        #expect(b.append(Data("o\nthree\n".utf8)) == ["two", "three"])
        #expect(b.flush() == nil)
    }

    @Test func keepsEmptyLines() {
        var b = LineBuffer()
        #expect(b.append(Data("a\n\nb\n".utf8)) == ["a", "", "b"])
    }

    @Test func multibyteCharacterSplitAcrossChunksSurvives() {
        var b = LineBuffer()
        let bytes = Array("café\n".utf8) // é is C3 A9
        let splitAt = bytes.count - 2      // between C3 and A9
        #expect(b.append(Data(bytes[..<splitAt])) == [])
        #expect(b.append(Data(bytes[splitAt...])) == ["café"])
    }

    @Test func flushReturnsTheUnterminatedTail() {
        var b = LineBuffer()
        _ = b.append(Data("x\ntail".utf8))
        #expect(b.flush() == "tail")
        #expect(b.flush() == nil)
    }
}
```

- [ ] **Step 2: Run it and confirm it fails**

Run: `swift test --filter LineBufferTests`
Expected: compile error `cannot find 'LineBuffer' in scope`.

- [ ] **Step 3: Implement** `Sources/PanelCore/LineBuffer.swift`:

```swift
import Foundation

/// Splits a byte stream into newline-terminated UTF-8 lines. Bytes are held until their line
/// ends, so a multi-byte character split across chunks decodes correctly.
public struct LineBuffer: Sendable {
    private var pending = Data()

    public init() {}

    /// Appends a chunk and returns every line it completed, without the newline.
    public mutating func append(_ chunk: Data) -> [String] {
        pending.append(chunk)
        var lines: [String] = []
        while let newline = pending.firstIndex(of: 0x0A) {
            lines.append(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self))
            pending.removeSubrange(pending.startIndex...newline)
        }
        return lines
    }

    /// The last line when the stream ended without a newline, or nil.
    public mutating func flush() -> String? {
        guard !pending.isEmpty else { return nil }
        defer { pending = Data() }
        return String(decoding: pending, as: UTF8.self)
    }
}
```

- [ ] **Step 4: Run it and confirm it passes**

Run: `swift test --filter LineBufferTests`
Expected: PASS (4 tests).

- [ ] **Step 5: Commit**

```bash
git add Sources/PanelCore/LineBuffer.swift Tests/PanelCoreTests/LineBufferTests.swift
git commit -m "PanelCore: add LineBuffer for splitting process output into lines

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 3: BackgroundPolicy (the read-only rule)

**Files:**
- Create: `Sources/PanelCore/BackgroundPolicy.swift`
- Test: `Tests/PanelCoreTests/BackgroundPolicyTests.swift`

How the verb rule reads real connector tool names (this refines the spec's regex, and Task 12 updates the spec to match):
- An action name is split into lowercase words on `_`, `-`, spaces, dots and camelCase boundaries.
- Leading words that repeat the server's own name are skipped. So `slack_read_channel` on `claude_ai_Slack` reads as `read channel`, and `notion-search` on `claude_ai_Notion` reads as `search`.
- The first remaining word must be one of the read verbs: get, list, search, read, query or fetch. That makes `getJiraIssue` and `search_meetings` allowed, and `executeRead` and `send_message` refused.

- [ ] **Step 1: Write the failing tests**

```swift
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
```

- [ ] **Step 2: Run them and confirm they fail**

Run: `swift test --filter BackgroundPolicyTests`
Expected: compile error `cannot find 'BackgroundPolicy' in scope`.

- [ ] **Step 3: Implement** `Sources/PanelCore/BackgroundPolicy.swift`:

```swift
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
```

- [ ] **Step 4: Run them and confirm they pass**

Run: `swift test --filter BackgroundPolicyTests`
Expected: PASS. If `symlinkOutOfTheFolderIsDenied` fails, print `BackgroundPolicy.resolve(...)` for both sides: the temporary directory sits under `/var` → `/private/var`, and both sides must go through `resolve`.

- [ ] **Step 5: Commit**

```bash
git add Sources/PanelCore/BackgroundPolicy.swift Tests/PanelCoreTests/BackgroundPolicyTests.swift
git commit -m "PanelCore: add BackgroundPolicy, the read-only rule for background runs

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 4: StreamProtocol

**Files:**
- Create: `Sources/PanelCore/StreamProtocol.swift`
- Test: `Tests/PanelCoreTests/StreamProtocolTests.swift`

The fixtures below are real lines from the 25/11 runs, trimmed to the fields the parser reads, with meeting content removed.

- [ ] **Step 1: Write the failing tests**

```swift
import Foundation
import Testing
@testable import PanelCore

struct StreamProtocolTests {
    static let initLine = ##"{"type":"system","subtype":"init","session_id":"9a5131e1-f32c-4cf1-91c3-f630921c3c29","cwd":"/Users/kaimarinko/Desktop/Claude","model":"claude-opus-5-5","permissionMode":"default"}"##
    static let hookLine = ##"{"type":"system","subtype":"hook_started","hook_name":"SessionStart:startup","session_id":"9a5131e1-f32c-4cf1-91c3-f630921c3c29"}"##
    static let granolaRequest = ##"{"type":"control_request","request_id":"ce659aaa-be5c-4247-b832-692a56e8adf9","request":{"subtype":"can_use_tool","tool_name":"mcp__claude_ai_Granola__search_meetings","display_name":"Search Meetings","input":{"from_date":"2026-11-22","to_date":"2026-11-25","attended_only":true,"limit":100},"decision_reason":"Your organization requires approval for this tool","tool_use_id":"toolu_011wiCkynrSdrnT2o6mqbTd5"}}"##
    static let readRequest = ##"{"type":"control_request","request_id":"r2","request":{"subtype":"can_use_tool","tool_name":"Read","input":{"file_path":"/etc/hosts"}}}"##
    static let globRequest = ##"{"type":"control_request","request_id":"r3","request":{"subtype":"can_use_tool","tool_name":"Glob","input":{"pattern":"**/*.md","path":"/tmp/x"}}}"##
    static let badPathRequest = ##"{"type":"control_request","request_id":"r4","request":{"subtype":"can_use_tool","tool_name":"Read","input":{"file_path":42}}}"##
    static let otherRequest = ##"{"type":"control_request","request_id":"r5","request":{"subtype":"hook_callback"}}"##
    static let statusResponse = ##"{"type":"control_response","response":{"subtype":"success","request_id":"panel-status-1","response":{"mcpServers":[{"name":"metabase-mcp","status":"connected"},{"name":"claude.ai Granola","status":"pending"},{"name":"claude.ai Asana","status":"needs-auth"}]}}}"##
    static let resultLine = ##"{"type":"result","subtype":"success","is_error":false,"result":"5 meetings\nDONE","session_id":"79e0d2b4-a819-4823-afda-04cf44c187a3","permission_denials":[{"tool_name":"Bash","tool_use_id":"toolu_1","tool_input":{"command":"touch x"}}]}"##
    static let errorResult = ##"{"type":"result","subtype":"success","is_error":true,"result":"API Error: 400 claude_code_version_too_old","session_id":"d9eacd88-5fb4-4d12-b45b-9fd4f38ae851","permission_denials":[]}"##

    @Test func parsesInit() {
        #expect(StreamProtocol.parse(Self.initLine) == .initialized(sessionId: "9a5131e1-f32c-4cf1-91c3-f630921c3c29"))
    }

    @Test func parsesAConnectorToolRequest() {
        guard case .toolRequest(let id, let name, let inputJSON, let paths) = StreamProtocol.parse(Self.granolaRequest) else {
            Issue.record("not a tool request"); return
        }
        #expect(id == "ce659aaa-be5c-4247-b832-692a56e8adf9")
        #expect(name == "mcp__claude_ai_Granola__search_meetings")
        #expect(paths == [])
        let input = try? JSONSerialization.jsonObject(with: Data(inputJSON.utf8)) as? [String: Any]
        #expect(input?["from_date"] as? String == "2026-11-22")
        #expect(input?["attended_only"] as? Bool == true)
    }

    @Test func extractsPathInputs() {
        guard case .toolRequest(_, _, _, let readPaths) = StreamProtocol.parse(Self.readRequest),
              case .toolRequest(_, _, _, let globPaths) = StreamProtocol.parse(Self.globRequest),
              case .toolRequest(_, _, _, let badPaths) = StreamProtocol.parse(Self.badPathRequest) else {
            Issue.record("not tool requests"); return
        }
        #expect(readPaths == ["/etc/hosts"])
        #expect(globPaths == ["/tmp/x", "/tmp/x/**/*.md"])
        #expect(badPaths == nil)
    }

    @Test func globPatternWithoutPathOrAbsoluteIsKeptAsIs() {
        let noPath = ##"{"type":"control_request","request_id":"g1","request":{"subtype":"can_use_tool","tool_name":"Glob","input":{"pattern":"**/*.md"}}}"##
        let absolute = ##"{"type":"control_request","request_id":"g2","request":{"subtype":"can_use_tool","tool_name":"Glob","input":{"pattern":"/etc/*","path":"/tmp/x"}}}"##
        guard case .toolRequest(_, _, _, let a) = StreamProtocol.parse(noPath),
              case .toolRequest(_, _, _, let b) = StreamProtocol.parse(absolute) else { Issue.record("not tool requests"); return }
        #expect(a == ["**/*.md"])
        #expect(b == ["/tmp/x", "/etc/*"])
    }

    @Test func unknownKeyOnAFileToolIsRefused() {
        let line = ##"{"type":"control_request","request_id":"u1","request":{"subtype":"can_use_tool","tool_name":"Read","input":{"file_path":"/tmp/a","follow":"/etc"}}}"##
        guard case .toolRequest(_, _, _, let paths) = StreamProtocol.parse(line) else { Issue.record("not a tool request"); return }
        #expect(paths == nil)
    }

    @Test func connectorToolsKeepAnyKeys() {
        guard case .toolRequest(_, _, _, let paths) = StreamProtocol.parse(Self.granolaRequest) else { Issue.record("not a tool request"); return }
        #expect(paths == [])
    }

    @Test func otherControlRequestsAreFlagged() {
        #expect(StreamProtocol.parse(Self.otherRequest) == .otherControlRequest(requestId: "r5"))
    }

    @Test func parsesConnectorStatus() {
        #expect(StreamProtocol.parse(Self.statusResponse) == .mcpStatus(requestId: "panel-status-1", pending: 1, total: 3))
    }

    @Test func parsesResults() {
        #expect(StreamProtocol.parse(Self.resultLine) == .result(text: "5 meetings\nDONE", isError: false,
                                                                 sessionId: "79e0d2b4-a819-4823-afda-04cf44c187a3", deniedTools: ["Bash"]))
        #expect(StreamProtocol.parse(Self.errorResult) == .result(text: "API Error: 400 claude_code_version_too_old", isError: true,
                                                                  sessionId: "d9eacd88-5fb4-4d12-b45b-9fd4f38ae851", deniedTools: []))
    }

    @Test func ignoresEverythingElse() {
        #expect(StreamProtocol.parse(Self.hookLine) == .other)
        #expect(StreamProtocol.parse("not json") == .other)
        #expect(StreamProtocol.parse("") == .other)
        #expect(StreamProtocol.parse(##"{"type":"assistant","message":{}}"##) == .other)
    }

    private func object(_ line: String) -> [String: Any]? {
        #expect(line.hasSuffix("\n"))
        #expect(line.dropLast().contains("\n") == false)
        return try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
    }

    @Test func encodesAStatusRequest() {
        let o = object(StreamProtocol.statusRequest(id: "panel-status-7"))
        #expect(o?["type"] as? String == "control_request")
        #expect(o?["request_id"] as? String == "panel-status-7")
        #expect((o?["request"] as? [String: Any])?["subtype"] as? String == "mcp_status")
    }

    @Test func encodesAUserMessageOnOneLine() {
        let prompt = "Line one\n\"quoted\" / slash"
        let o = object(StreamProtocol.userMessage(prompt))
        let message = o?["message"] as? [String: Any]
        #expect(o?["type"] as? String == "user")
        #expect(message?["role"] as? String == "user")
        #expect(message?["content"] as? String == prompt)
    }

    @Test func encodesAllowWithTheOriginalInput() {
        let o = object(StreamProtocol.allow(requestId: "r1", inputJSON: ##"{"limit":100,"attended_only":true}"##))
        let response = o?["response"] as? [String: Any]
        let body = response?["response"] as? [String: Any]
        #expect(o?["type"] as? String == "control_response")
        #expect(response?["subtype"] as? String == "success")
        #expect(response?["request_id"] as? String == "r1")
        #expect(body?["behavior"] as? String == "allow")
        let input = body?["updatedInput"] as? [String: Any]
        #expect(input?["limit"] as? Int == 100)
        #expect(input?["attended_only"] as? Bool == true)
    }

    @Test func encodesDenyAndUnsupported() {
        let deny = object(StreamProtocol.deny(requestId: "r2", message: "nope"))
        let denyBody = (deny?["response"] as? [String: Any])?["response"] as? [String: Any]
        #expect(denyBody?["behavior"] as? String == "deny")
        #expect(denyBody?["message"] as? String == "nope")
        let unsupported = object(StreamProtocol.unsupported(requestId: "r5"))
        let r = unsupported?["response"] as? [String: Any]
        #expect(r?["subtype"] as? String == "error")
        #expect(r?["request_id"] as? String == "r5")
    }
}
```

- [ ] **Step 2: Run them and confirm they fail**

Run: `swift test --filter StreamProtocolTests`
Expected: compile error `cannot find 'StreamProtocol' in scope`.

- [ ] **Step 3: Implement** `Sources/PanelCore/StreamProtocol.swift`:

```swift
import Foundation

/// One line of the command-line Claude's stream-json output, reduced to what the panel uses.
public enum StreamEvent: Equatable, Sendable {
    case initialized(sessionId: String)
    /// `paths` is nil when a path-like input wasn't a string.
    case toolRequest(requestId: String, toolName: String, inputJSON: String, paths: [String]?)
    case otherControlRequest(requestId: String)
    case mcpStatus(requestId: String, pending: Int, total: Int)
    case result(text: String, isError: Bool, sessionId: String?, deniedTools: [String])
    case other
}

/// Reads and writes the stream-json protocol used with
/// `--input-format stream-json --output-format stream-json --permission-prompt-tool stdio`.
public enum StreamProtocol {
    public static let pathKeys = ["file_path", "path", "notebook_path"]

    public static func parse(_ line: String) -> StreamEvent {
        guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let type = object["type"] as? String else { return .other }
        switch type {
        case "system":
            if object["subtype"] as? String == "init", let id = object["session_id"] as? String {
                return .initialized(sessionId: id)
            }
            return .other
        case "control_request":
            guard let id = object["request_id"] as? String, let request = object["request"] as? [String: Any] else { return .other }
            guard request["subtype"] as? String == "can_use_tool", let name = request["tool_name"] as? String else {
                return .otherControlRequest(requestId: id)
            }
            let input = request["input"] as? [String: Any] ?? [:]
            return .toolRequest(requestId: id, toolName: name, inputJSON: encode(input) ?? "{}",
                                paths: pathInputs(toolName: name, input: input))
        case "control_response":
            guard let response = object["response"] as? [String: Any],
                  let id = response["request_id"] as? String,
                  let body = response["response"] as? [String: Any],
                  let servers = body["mcpServers"] as? [[String: Any]] else { return .other }
            let pending = servers.filter { $0["status"] as? String == "pending" }.count
            return .mcpStatus(requestId: id, pending: pending, total: servers.count)
        case "result":
            let denied = (object["permission_denials"] as? [[String: Any]] ?? []).compactMap { $0["tool_name"] as? String }
            return .result(text: object["result"] as? String ?? "", isError: object["is_error"] as? Bool ?? false,
                           sessionId: object["session_id"] as? String, deniedTools: denied)
        default:
            return .other
        }
    }

    /// Input keys the file-reading tools may carry. Any other key on Read/Glob/Grep makes
    /// pathInputs return nil (refused), so a future schema change fails closed.
    static let knownFileToolKeys: [String: Set<String>] = [
        "Read": ["file_path", "offset", "limit", "pages"],
        "Glob": ["pattern", "path"],
        "Grep": ["pattern", "path", "glob", "type", "output_mode", "-A", "-B", "-C", "-n", "-i",
                 "context", "multiline", "head_limit", "offset"],
    ]

    /// String values of the path-like inputs. Glob's pattern can point anywhere, so it is included,
    /// joined onto Glob's `path` when relative (Claude Code resolves it against `path`, not the cwd).
    /// nil when a path key holds a non-string, or a file tool carries an unknown key, so the policy refuses it.
    static func pathInputs(toolName: String, input: [String: Any]) -> [String]? {
        if let known = knownFileToolKeys[toolName], !Set(input.keys).isSubset(of: known) { return nil }
        var paths: [String] = []
        for key in pathKeys {
            guard let value = input[key] else { continue }
            guard let string = value as? String else { return nil }
            paths.append(string)
        }
        if toolName == "Glob", let value = input["pattern"] {
            guard let pattern = value as? String else { return nil }
            if let base = input["path"] as? String, !pattern.hasPrefix("/"), !pattern.hasPrefix("~") {
                paths.append(base + "/" + pattern)
            } else {
                paths.append(pattern)
            }
        }
        return paths
    }

    public static func statusRequest(id: String) -> String {
        line(["type": "control_request", "request_id": id, "request": ["subtype": "mcp_status"]])
    }

    public static func userMessage(_ prompt: String) -> String {
        line(["type": "user", "message": ["role": "user", "content": prompt]])
    }

    public static func allow(requestId: String, inputJSON: String) -> String {
        let input = (try? JSONSerialization.jsonObject(with: Data(inputJSON.utf8))) ?? [String: Any]()
        return line(["type": "control_response",
                     "response": ["subtype": "success", "request_id": requestId,
                                  "response": ["behavior": "allow", "updatedInput": input]]])
    }

    public static func deny(requestId: String, message: String) -> String {
        line(["type": "control_response",
              "response": ["subtype": "success", "request_id": requestId,
                           "response": ["behavior": "deny", "message": message]]])
    }

    /// Answer for control requests the panel doesn't handle, so the CLI isn't left waiting.
    public static func unsupported(requestId: String) -> String {
        line(["type": "control_response",
              "response": ["subtype": "error", "request_id": requestId, "error": "Not supported by Claude Panel"]])
    }

    static func line(_ object: [String: Any]) -> String {
        (encode(object) ?? "{}") + "\n"
    }

    static func encode(_ object: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
```

- [ ] **Step 4: Run them and confirm they pass**

Run: `swift test --filter StreamProtocolTests`
Expected: PASS (14 tests).

- [ ] **Step 5: Commit**

```bash
git add Sources/PanelCore/StreamProtocol.swift Tests/PanelCoreTests/StreamProtocolTests.swift
git commit -m "PanelCore: add StreamProtocol for the CLI's stream-json messages

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 5: CLILocator (version picking)

**Files:**
- Create: `Sources/PanelCore/CLILocator.swift`
- Test: `Tests/PanelCoreTests/CLILocatorTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
import Testing
@testable import PanelCore

struct CLILocatorTests {
    @Test func parsesVersions() {
        #expect(CLILocator.versionParts("2.1.331") == [2, 1, 331])
        #expect(CLILocator.versionParts("v24.14.1") == [24, 14, 1])
        #expect(CLILocator.versionParts("auto-update-state.json") == nil)
        #expect(CLILocator.versionParts("1..2") == nil)
        #expect(CLILocator.versionParts("") == nil)
    }

    @Test func comparesNumericallyNotAlphabetically() {
        #expect(CLILocator.newest(["2.1.81", "2.1.331", "2.1.99"]) == "2.1.331")
        #expect(CLILocator.newest(["v22.3.0", "v24.14.1", "v9.9.9"]) == "v24.14.1")
    }

    @Test func ignoresNonVersionEntries() {
        #expect(CLILocator.newest(["2.1.331", "auto-update-candidate.json", "auto-update-state.json"]) == "2.1.331")
        #expect(CLILocator.newest(["latest", ".DS_Store"]) == nil)
        #expect(CLILocator.newest([]) == nil)
    }

    @Test func missingTrailingPartsCountAsZero() {
        #expect(CLILocator.newest(["2.1", "2.1.0"]) == "2.1")
        #expect(CLILocator.newest(["2.1", "2.1.1"]) == "2.1.1")
    }
}
```

- [ ] **Step 2: Run them and confirm they fail**

Run: `swift test --filter CLILocatorTests`
Expected: compile error `cannot find 'CLILocator' in scope`.

- [ ] **Step 3: Implement** `Sources/PanelCore/CLILocator.swift`:

```swift
/// Version-name handling for picking the newest bundled CLI and the newest nvm Node.
public enum CLILocator {
    /// "2.1.331" → [2, 1, 331]; a leading "v" is ignored; nil unless every part is a number.
    public static func versionParts(_ name: String) -> [Int]? {
        let trimmed = name.hasPrefix("v") ? String(name.dropFirst()) : name
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy(\.isNumber), let n = Int(part) else { return nil }
            numbers.append(n)
        }
        return numbers
    }

    static func isNewer(_ a: [Int], than b: [Int]) -> Bool {
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// The name with the highest version; names that aren't versions are ignored; ties keep the first.
    public static func newest(_ names: [String]) -> String? {
        var best: (name: String, version: [Int])?
        for name in names {
            guard let version = versionParts(name) else { continue }
            if best == nil || isNewer(version, than: best!.version) { best = (name, version) }
        }
        return best?.name
    }
}
```

- [ ] **Step 4: Run them and confirm they pass**

Run: `swift test --filter CLILocatorTests`
Expected: PASS (4 tests).

- [ ] **Step 5: Commit**

```bash
git add Sources/PanelCore/CLILocator.swift Tests/PanelCoreTests/CLILocatorTests.swift
git commit -m "PanelCore: add CLILocator for picking the newest bundled CLI and Node

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 6: RunSummary and the resume link

**Files:**
- Create: `Sources/PanelCore/RunSummary.swift`
- Modify: `Sources/PanelCore/LinkBuilder.swift` (add one function)
- Test: `Tests/PanelCoreTests/RunSummaryTests.swift`, `Tests/PanelCoreTests/LinkBuilderTests.swift` (append tests)

- [ ] **Step 1: Write the failing tests.** Create `Tests/PanelCoreTests/RunSummaryTests.swift`:

```swift
import Testing
@testable import PanelCore

struct RunSummaryTests {
    @Test func bodyIsTheFirstTwoNonEmptyLines() {
        let text = "\n## **Granola meetings:** 5\n\n- 23 Nov: Catch up\n- 24 Nov: Weekly\n"
        #expect(RunSummary.body(resultText: text, blockedCount: 0, connectorsNotReady: false)
                == "Granola meetings: 5\n- 23 Nov: Catch up")
    }

    @Test func bodyAddsBlockedCountAndNotReadyNote() {
        #expect(RunSummary.body(resultText: "Done", blockedCount: 1, connectorsNotReady: false)
                == "Done\n1 tool blocked (read-only)")
        #expect(RunSummary.body(resultText: "Done", blockedCount: 2, connectorsNotReady: true)
                == "Done\n2 tools blocked (read-only)\nSome connectors weren't ready")
    }

    @Test func emptyAnswerSaysSo() {
        #expect(RunSummary.body(resultText: "  \n", blockedCount: 0, connectorsNotReady: false) == "Finished with no answer.")
    }

    @Test func longLinesAreCut() {
        let line = String(repeating: "a", count: 300)
        let body = RunSummary.body(resultText: line, blockedCount: 0, connectorsNotReady: false)
        #expect(body.count == RunSummary.maxLineLength)
        #expect(body.hasSuffix("…"))
    }

    @Test func knownFailuresGetPlainReasons() {
        #expect(RunSummary.failureReason(resultText: "API Error: 400 {\"error_code\":\"claude_code_version_too_old\"}", isError: true)
                == "Claude command line too old: update the Claude app")
        #expect(RunSummary.failureReason(resultText: "Not logged in · Please run /login", isError: true)
                == "Not signed in: run claude auth login")
        #expect(RunSummary.failureReason(resultText: "Something broke\nmore", isError: true) == "Run failed: Something broke")
        #expect(RunSummary.failureReason(resultText: "", isError: true) == "Run failed")
    }

    @Test func successfulAnswersMentioningTheseWordsAreNotFailures() {
        #expect(RunSummary.failureReason(resultText: "Slack says: Not logged in users can't see it", isError: false) == nil)
        #expect(RunSummary.failureReason(resultText: "5 meetings", isError: false) == nil)
    }

    @Test func logLineIsTabSeparatedAndOneLine() {
        let line = RunSummary.logLine(timestamp: "2026-11-25T10:00:00Z", buttonName: "Inbox\tcount\nnow",
                                      sessionId: nil, outcome: "finished", seconds: 27, deniedTools: ["Bash", "Write"])
        #expect(line == "2026-11-25T10:00:00Z\tInbox count now\t-\tfinished\t27s\tblocked=Bash,Write")
    }
}
```

Append to the `LinkBuilderTests` struct in `Tests/PanelCoreTests/LinkBuilderTests.swift`:

```swift
    @Test func resumeURLForASessionId() {
        #expect(LinkBuilder.resumeURL(sessionId: "79e0d2b4-a819-4823-afda-04cf44c187a3")?.absoluteString
                == "claude://resume?session=79e0d2b4-a819-4823-afda-04cf44c187a3")
    }

    @Test func resumeURLRefusesAnythingButAUUID() {
        #expect(LinkBuilder.resumeURL(sessionId: "abc&x=1") == nil)
        #expect(LinkBuilder.resumeURL(sessionId: "") == nil)
    }
```

- [ ] **Step 2: Run them and confirm they fail**

Run: `swift test --filter "RunSummaryTests|LinkBuilderTests"`
Expected: compile errors for `RunSummary` and `resumeURL`.

- [ ] **Step 3: Implement.** Create `Sources/PanelCore/RunSummary.swift`:

```swift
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
```

In `Sources/PanelCore/LinkBuilder.swift`, add this inside the `LinkBuilder` type:

```swift
    /// `claude://resume?session=<uuid>`: imports a command-line session into the Claude app and
    /// opens it (verified 25/11/2026). Only a UUID is accepted, so nothing else can be injected.
    public static func resumeURL(sessionId: String) -> URL? {
        guard UUID(uuidString: sessionId) != nil else { return nil }
        return URL(string: "claude://resume?session=\(sessionId.lowercased())")
    }
```

- [ ] **Step 4: Run them and confirm they pass**

Run: `swift test --filter "RunSummaryTests|LinkBuilderTests"`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/PanelCore/RunSummary.swift Sources/PanelCore/LinkBuilder.swift Tests/PanelCoreTests/RunSummaryTests.swift Tests/PanelCoreTests/LinkBuilderTests.swift
git commit -m "PanelCore: add RunSummary text and the claude://resume link

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 7: CLIPaths and RunLog (app target)

**Files:**
- Create: `Sources/ClaudePanel/CLIPaths.swift`
- Create: `Sources/ClaudePanel/RunLog.swift`

These are thin filesystem wrappers around the tested `CLILocator`. They're checked by building and by the smoke check in Step 2.

- [ ] **Step 1: Implement.** Create `Sources/ClaudePanel/CLIPaths.swift`:

```swift
import Foundation
import PanelCore

/// Where the command-line Claude and Node live, and the clean environment a run gets.
enum CLIPaths {
    static var bundledRoot: String { NSHomeDirectory() + "/Library/Application Support/Claude/claude-code" }
    static var fallbackCLI: String { NSHomeDirectory() + "/.local/bin/claude" }
    static var nvmNodeRoot: String { NSHomeDirectory() + "/.nvm/versions/node" }

    /// The newest bundled CLI that is executable, else ~/.local/bin/claude, else nil.
    static func claudeExecutable() -> String? {
        let fm = FileManager.default
        var versions = (try? fm.contentsOfDirectory(atPath: bundledRoot)) ?? []
        while let version = CLILocator.newest(versions) {
            versions.removeAll { $0 == version }
            let versionDir = bundledRoot + "/" + version
            for build in ((try? fm.contentsOfDirectory(atPath: versionDir)) ?? []).sorted() {
                let exe = versionDir + "/" + build + "/claude.app/Contents/MacOS/claude"
                if fm.isExecutableFile(atPath: exe) { return exe }
            }
        }
        return fm.isExecutableFile(atPath: fallbackCLI) ? fallbackCLI : nil
    }

    /// The newest ~/.nvm Node's bin directory; metabase-mcp is started with npx and needs it.
    static func nodeBin() -> String? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: nvmNodeRoot)) ?? []
        guard let newest = CLILocator.newest(names) else { return nil }
        let bin = nvmNodeRoot + "/" + newest + "/bin"
        return FileManager.default.fileExists(atPath: bin) ? bin : nil
    }

    /// Only what a run needs: nothing from this app's own environment leaks in except TMPDIR.
    static func environment() -> [String: String] {
        let home = NSHomeDirectory()
        var path = [home + "/.local/bin"]
        if let node = nodeBin() { path.append(node) }
        path += ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        var env = ["HOME": home, "USER": NSUserName(), "LOGNAME": NSUserName(), "PATH": path.joined(separator: ":")]
        if let tmp = ProcessInfo.processInfo.environment["TMPDIR"] { env["TMPDIR"] = tmp }
        return env
    }
}
```

Create `Sources/ClaudePanel/RunLog.swift`:

```swift
import Foundation

/// One line per background run in ~/Library/Logs/ClaudePanel.log. Never logs the answer text.
enum RunLog {
    static var url: URL { URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/ClaudePanel.log") }

    static func append(_ line: String) {
        let data = Data((line + "\n").utf8)
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: url.path, contents: data)
            return
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }

    static func timestamp(_ date: Date = Date()) -> String {
        ISO8601DateFormatter().string(from: date)
    }
}
```

- [ ] **Step 2: Build, and check the directories the locator will read**

Run: `swift build`
Expected: build succeeds.

Then confirm which CLI and Node the real directories contain:
`ls "$HOME/Library/Application Support/Claude/claude-code"` and `ls "$HOME/.nvm/versions/node"`
Expected: at least one version directory such as `2.1.331`, and a Node such as `v24.14.1`. Write the names you saw in the commit message body.

- [ ] **Step 3: Commit**

```bash
git add Sources/ClaudePanel/CLIPaths.swift Sources/ClaudePanel/RunLog.swift
git commit -m "Add CLIPaths (bundled CLI, nvm Node, clean env) and RunLog

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 8: BackgroundRunner

**Files:**
- Create: `Sources/ClaudePanel/BackgroundRunner.swift`
- Modify: `Sources/ClaudePanel/AppDelegate.swift` (ignore SIGPIPE)

This file drives a real `Process`. Its logic lives in the tested PanelCore pieces, and the on-screen checklist in Task 11 checks it end to end.

- [ ] **Step 1: Ignore SIGPIPE.** Without this, writing to the stdin of a CLI that has already exited kills the panel. In `AppDelegate.applicationDidFinishLaunching`, add this as the first line:

```swift
        // Writing to a background run whose CLI already exited must fail softly, not kill the panel.
        signal(SIGPIPE, SIG_IGN)
```

- [ ] **Step 2: Implement** `Sources/ClaudePanel/BackgroundRunner.swift`:

```swift
import Foundation
import PanelCore

/// One background run: launches the command-line Claude, waits for connectors, sends the
/// prompt, answers every tool request with BackgroundPolicy, and reports exactly once.
@MainActor
final class BackgroundRunner {
    enum Outcome: Equatable {
        case finished(sessionId: String?, text: String, deniedTools: [String], connectorsNotReady: Bool)
        case failed(reason: String, sessionId: String?)
        case stopped
    }

    static let model = "claude-opus-5-5"
    static let readyTimeout: TimeInterval = 20
    static let runTimeout: TimeInterval = 600
    static let arguments = [
        "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
        "--model", model, "--permission-mode", "default",
        "--permission-prompt-tool", "stdio", "--setting-sources", "user",
        // Only these built-in tools exist in the run. A skill's `allowed-tools` can't grant Bash,
        // Write, Agent etc. behind the panel's back (verified 25/11: without this, a skill ran Bash
        // unprompted). BackgroundPolicy allows Skill only because of this list.
        "--tools", BackgroundPolicy.cliTools.joined(separator: ","),
    ]

    private let button: PanelButton
    private let onFinish: (Outcome) -> Void
    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private var buffer = LineBuffer()
    private var stderrTail = ""
    private var sessionId: String?
    private var promptSent = false
    private var inputClosed = false
    private var connectorsNotReady = false
    private var statusCounter = 0
    private var statusTimer: Timer?
    private var timeoutWork: DispatchWorkItem?
    private var finished = false
    private var stopRequested = false
    private var deniedSoFar: [String] = []
    private let startedAt = Date()

    init(button: PanelButton, onFinish: @escaping (Outcome) -> Void) {
        self.button = button
        self.onFinish = onFinish
    }

    /// Launches the run. A launch failure is reported through onFinish before this returns.
    func start() {
        guard let exe = CLIPaths.claudeExecutable() else {
            finish(.failed(reason: "Claude command line not found", sessionId: nil))
            return
        }
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = Self.arguments
        process.currentDirectoryURL = URL(fileURLWithPath: button.folder)
        process.environment = CLIPaths.environment()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        // Handlers run on a background queue; DispatchQueue.main keeps chunks in order.
        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(data) } }
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.receiveStderr(data) } }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.processEnded() } }
        }
        do {
            try process.run()
        } catch {
            finish(.failed(reason: "Couldn't start Claude: \(error.localizedDescription)", sessionId: nil))
            return
        }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollStatus() }
        }
        RunLoop.main.add(timer, forMode: .common)
        statusTimer = timer
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.timeOut() } }
        timeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.runTimeout, execute: work)
    }

    /// Stop run: reports .stopped now, then ends the process.
    func stop() {
        guard !finished else { return }
        stopRequested = true
        finish(.stopped)
        terminateProcess()
    }

    // MARK: - Protocol

    private func pollStatus() {
        guard !promptSent else { statusTimer?.invalidate(); return }
        if Date().timeIntervalSince(startedAt) >= Self.readyTimeout {
            connectorsNotReady = true
            sendPrompt()
            return
        }
        statusCounter += 1
        write(StreamProtocol.statusRequest(id: "panel-status-\(statusCounter)"))
    }

    private func sendPrompt() {
        guard !promptSent else { return }
        promptSent = true
        statusTimer?.invalidate()
        statusTimer = nil
        write(StreamProtocol.userMessage(button.prompt))
    }

    private func receive(_ data: Data) {
        if data.isEmpty {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            if let last = buffer.flush() { handle(last) }
            return
        }
        for line in buffer.append(data) { handle(line) }
    }

    private func receiveStderr(_ data: Data) {
        if data.isEmpty { stderrPipe.fileHandleForReading.readabilityHandler = nil; return }
        stderrTail = String((stderrTail + String(decoding: data, as: UTF8.self)).suffix(300))
    }

    private func handle(_ line: String) {
        switch StreamProtocol.parse(line) {
        case .initialized(let id):
            sessionId = id
        case .mcpStatus(_, let pending, _):
            if pending == 0 { sendPrompt() }
        case .toolRequest(let id, let name, let inputJSON, let paths):
            switch BackgroundPolicy.decide(toolName: name, paths: paths, folder: button.folder, home: NSHomeDirectory()) {
            case .allow:
                write(StreamProtocol.allow(requestId: id, inputJSON: inputJSON))
            case .deny(let message):
                deniedSoFar.append(name)
                write(StreamProtocol.deny(requestId: id, message: message))
            }
        case .otherControlRequest(let id):
            write(StreamProtocol.unsupported(requestId: id))
        case .result(let text, let isError, let resultSession, let denied):
            if sessionId == nil { sessionId = resultSession }
            if let reason = RunSummary.failureReason(resultText: text, isError: isError) {
                finish(.failed(reason: reason, sessionId: sessionId))
            } else {
                finish(.finished(sessionId: sessionId, text: text, deniedTools: denied.isEmpty ? deniedSoFar : denied,
                                 connectorsNotReady: connectorsNotReady))
            }
            closeInput()
        case .other:
            break
        }
    }

    private func write(_ line: String) {
        guard !inputClosed else { return }
        // SIGPIPE is ignored app-wide, so a closed pipe throws here instead of killing the panel.
        try? stdinPipe.fileHandleForWriting.write(contentsOf: Data(line.utf8))
    }

    /// Closing stdin ends the CLI after its turn; if it lingers, it is terminated after 5s.
    private func closeInput() {
        guard !inputClosed else { return }
        inputClosed = true
        try? stdinPipe.fileHandleForWriting.close()
        let process = self.process
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            if process.isRunning { process.terminate() }
        }
    }

    // MARK: - Ending

    private func timeOut() {
        guard !finished else { return }
        finish(.failed(reason: "Timed out", sessionId: sessionId))
        terminateProcess()
    }

    private func terminateProcess() {
        inputClosed = true
        try? stdinPipe.fileHandleForWriting.close()
        let process = self.process
        guard process.isRunning else { return }
        process.terminate()
        // Captured strongly: the runner may be released before this fires.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    /// The process exited. Output already read may still be queued, so wait briefly before
    /// deciding that no result came.
    private func processEnded() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.finished else { return }
                if self.stopRequested {
                    self.finish(.stopped)
                } else {
                    self.finish(.failed(reason: "Run ended unexpectedly", sessionId: self.sessionId))
                }
            }
        }
    }

    private func finish(_ outcome: Outcome) {
        guard !finished else { return }
        finished = true
        statusTimer?.invalidate()
        statusTimer = nil
        timeoutWork?.cancel()
        let label: String
        var denied = deniedSoFar
        switch outcome {
        case .finished(_, _, let d, _):
            label = "finished"
            denied = d
        case .failed(let reason, _):
            label = "failed: " + reason + (stderrTail.isEmpty ? "" : " | stderr: " + stderrTail.replacingOccurrences(of: "\n", with: " "))
        case .stopped:
            label = "stopped"
        }
        RunLog.append(RunSummary.logLine(timestamp: RunLog.timestamp(), buttonName: button.name, sessionId: sessionId,
                                         outcome: label, seconds: Int(Date().timeIntervalSince(startedAt)), deniedTools: denied))
        onFinish(outcome)
    }
}
```

- [ ] **Step 3: Build, including the Swift 6 check**

Run: `swift build` and then `swift build -Xswiftc -swift-version -Xswiftc 6`
Expected: both succeed. If the Swift 6 build reports a Sendable error on a closure that captures `process`, mark that local `nonisolated(unsafe) let process = self.process`. Foundation's `Process` isn't annotated Sendable, but these uses are thread-safe.

- [ ] **Step 4: Commit**

```bash
git add Sources/ClaudePanel/BackgroundRunner.swift Sources/ClaudePanel/AppDelegate.swift
git commit -m "Add BackgroundRunner: CLI launch, connector wait, read-only permission answers

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 9: Notifier, RunRegistry and coordinator wiring

**Files:**
- Create: `Sources/ClaudePanel/Notifier.swift`
- Create: `Sources/ClaudePanel/RunRegistry.swift`
- Modify: `Sources/ClaudePanel/PanelCoordinator.swift` (init, `run`)
- Modify: `Sources/ClaudePanel/AppDelegate.swift` (wiring, stop runs on quit)
- Modify: `Sources/ClaudePanel/PanelController.swift:38-40` (environment object)

- [ ] **Step 1: Implement** `Sources/ClaudePanel/Notifier.swift`:

```swift
import AppKit
import PanelCore
import UserNotifications

/// Posts run notifications; clicking one opens its session in the Claude app.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    /// Called with the session id when a notification is clicked.
    var onOpen: ((String) -> Void)?
    private var requested = false
    /// nil when not running from an .app bundle (`swift run`), where UNUserNotificationCenter crashes.
    private let center: UNUserNotificationCenter?

    override init() {
        center = Bundle.main.bundleURL.pathExtension == "app" ? UNUserNotificationCenter.current() : nil
        super.init()
        center?.delegate = self
    }

    /// macOS asks once; asked on the first background press rather than at launch.
    func requestPermissionIfNeeded() {
        guard !requested, let center else { return }
        requested = true
        center.requestAuthorization(options: [.alert]) { granted, error in
            if !granted {
                let stamp = ISO8601DateFormatter().string(from: Date())
                RunLog.append("\(stamp)\tnotifications not allowed: \(error?.localizedDescription ?? "denied")")
            }
        }
    }

    func post(title: String, body: String, sessionId: String?) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let sessionId { content.userInfo = ["sessionId": sessionId] }
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    func open(sessionId: String) {
        guard let url = LinkBuilder.resumeURL(sessionId: sessionId) else { return }
        NSWorkspace.shared.open(url)
        onOpen?(sessionId)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let sessionId = response.notification.request.content.userInfo["sessionId"] as? String
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if let sessionId { self.open(sessionId: sessionId) }
            }
        }
        completionHandler()
    }

    /// Show the banner even while the panel is the active app.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }
}
```

- [ ] **Step 2: Implement** `Sources/ClaudePanel/RunRegistry.swift`:

```swift
import AppKit
import PanelCore

/// Background-run state for every button: one run per button, any number of buttons at once.
@MainActor
final class RunRegistry: ObservableObject {
    struct Status: Equatable {
        var running = false
        /// Shown in red under the button for 3 seconds after a failed run.
        var failure: String?
        var lastSessionId: String?
        /// A finished run whose result hasn't been opened yet.
        var unread = false
    }

    @Published private(set) var statuses: [UUID: Status] = [:]
    private var runners: [UUID: BackgroundRunner] = [:]
    private var failureGeneration: [UUID: Int] = [:]
    let notifier: Notifier

    init(notifier: Notifier) {
        self.notifier = notifier
        notifier.onOpen = { [weak self] sessionId in self?.markOpened(sessionId: sessionId) }
    }

    func status(for id: UUID) -> Status { statuses[id] ?? Status() }

    /// Starts a run unless this button already has one; returns false if it was already running.
    /// Every press re-reads the settings files, so a rule added since the last run is caught.
    @discardableResult
    func start(_ button: PanelButton) -> Bool {
        guard runners[button.id] == nil else { return false }
        notifier.requestPermissionIfNeeded()
        update(button.id) { $0.running = true; $0.failure = nil }
        guard let executable = CLIPaths.claudeExecutable() else {
            finished(button, .failed(reason: BackgroundRunner.notFoundReason, sessionId: nil))
            return true
        }
        let disallowed: [String]
        switch BackgroundRunner.prepare(settingsPath: NSHomeDirectory() + "/.claude/settings.json") {
        case .failure(let refusal):
            finished(button, .failed(reason: refusal.reason, sessionId: nil))
            return true
        case .success(let list):
            disallowed = list
        }
        let runner = BackgroundRunner(button: button, disallowed: disallowed, executable: executable,
                                      environment: CLIPaths.environment(), log: RunLog.append) { [weak self] outcome in
            self?.finished(button, outcome)
        }
        runners[button.id] = runner
        runner.start()
        return true
    }

    func stop(_ id: UUID) {
        runners[id]?.stop()
    }

    /// Quit path: synchronous, so no `claude` process (or its connector children) outlives the panel.
    /// Each run reports .stopped, which posts no notification.
    func stopAll() {
        BackgroundRunner.terminateAllForQuit(Array(runners.values))
    }

    func openLastResult(_ id: UUID) {
        guard let sessionId = status(for: id).lastSessionId else { return }
        notifier.open(sessionId: sessionId)
    }

    private func markOpened(sessionId: String) {
        for (id, status) in statuses where status.lastSessionId == sessionId {
            update(id) { $0.unread = false }
        }
    }

    private func finished(_ button: PanelButton, _ outcome: BackgroundRunner.Outcome) {
        // Runs can't be (re)started while one is registered, so clearing by id is safe.
        runners[button.id] = nil
        switch outcome {
        case .finished(let sessionId, let text, let denied, let notReady):
            update(button.id) {
                $0.running = false
                if let sessionId { $0.lastSessionId = sessionId; $0.unread = true }
            }
            notifier.post(title: button.name,
                          body: RunSummary.body(resultText: text, blockedCount: denied.count, connectorsNotReady: notReady),
                          sessionId: sessionId)
        case .failed(let reason, let sessionId):
            update(button.id) {
                $0.running = false
                $0.failure = reason
                if let sessionId { $0.lastSessionId = sessionId }
            }
            notifier.post(title: "\(button.name): run failed", body: reason, sessionId: sessionId)
            clearFailure(button.id)
        case .stopped:
            update(button.id) { $0.running = false }
        }
    }

    private func clearFailure(_ id: UUID) {
        let generation = (failureGeneration[id] ?? 0) + 1
        failureGeneration[id] = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.failureGeneration[id] == generation else { return }
                self.update(id) { $0.failure = nil }
            }
        }
    }

    private func update(_ id: UUID, _ change: (inout Status) -> Void) {
        var status = statuses[id] ?? Status()
        change(&status)
        statuses[id] = status
    }
}
```

- [ ] **Step 3: Wire the coordinator.** In `Sources/ClaudePanel/PanelCoordinator.swift`:
- Add a stored property after `let loginItem: LoginItem?`: `let runs: RunRegistry`
- Change the init signature to `init(model: PanelModel, loginItem: LoginItem?, runs: RunRegistry)` and set `self.runs = runs` before `super.init()`
- In `run(_:completion:)`, directly after the `guard isExistingDirectory(button.folder) else { … }` block, insert:

```swift
        if button.runsInBackground {
            // A second press on a running button starts nothing; the press flash is the feedback.
            runs.start(button)
            completion(.opened)
            return
        }
```

- [ ] **Step 4: Wire the app delegate.** In `Sources/ClaudePanel/AppDelegate.swift`:
- Replace `let coordinator = PanelCoordinator(model: model, loginItem: loginItem)` with:

```swift
        let runs = RunRegistry(notifier: Notifier())
        let coordinator = PanelCoordinator(model: model, loginItem: loginItem, runs: runs)
```

- Add this method to the class:

```swift
    /// Quitting stops every background run, so no `claude` process outlives the panel.
    func applicationWillTerminate(_ notification: Notification) {
        coordinator?.runs.stopAll()
    }
```

- [ ] **Step 5: Inject the registry into the views.** In `Sources/ClaudePanel/PanelController.swift`, change the `PanelRootView()` modifier chain to:

```swift
            rootView: PanelRootView()
                .environmentObject(coordinator)
                .environmentObject(coordinator.model)
                .environmentObject(coordinator.runs)
```

- [ ] **Step 6: Build, including the Swift 6 check, and run the tests**

Run: `swift build`, `swift build -Xswiftc -swift-version -Xswiftc 6`, then `swift test`
Expected: both builds succeed and all tests pass.

- [ ] **Step 7: Commit**

```bash
git add Sources/ClaudePanel/Notifier.swift Sources/ClaudePanel/RunRegistry.swift Sources/ClaudePanel/PanelCoordinator.swift Sources/ClaudePanel/AppDelegate.swift Sources/ClaudePanel/PanelController.swift
git commit -m "Wire background runs: RunRegistry, notifications, stop on quit

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 10: Editor picker and button states

**Files:**
- Modify: `Sources/ClaudePanel/Views/ButtonEditorView.swift`
- Modify: `Sources/ClaudePanel/Views/ButtonCircleView.swift`

- [ ] **Step 1: Editor.** In `ButtonEditorView.swift`:

Replace the `autoSendBinding` property with:

```swift
    /// "Fill in and send" can't be chosen, or shown as chosen, for a non-default folder.
    private var modeBinding: Binding<PressMode> {
        Binding(
            get: { draft.mode == .fillAndSend && !folderIsDefault ? .fill : draft.mode },
            set: { new in if !(new == .fillAndSend && !folderIsDefault) { draft.mode = new } }
        )
    }

    private var modeCaption: String {
        switch modeBinding.wrappedValue {
        case .fill: return "Opens Claude with the prompt filled in. You press Enter."
        case .fillAndSend: return "Presses Enter for you once Claude opens. Needs Accessibility permission."
        case .background: return "Runs out of sight with read-only tools (Opus 5.5), then notifies you. Click the notification to open it in Claude."
        }
    }
```

Change the slash note condition from `if result.slashNote {` to `if result.slashNote && draft.mode != .background {`. Slash commands do run in background runs, which was verified 25/11.

Replace the folder caption expression:

```swift
                Text(draft.mode == .background
                     ? "The background run works in this folder"
                     : LinkBuilder.linkFolder(for: draft.folder) == nil
                        ? "Opens with no trust prompt"
                        : "Claude will ask to trust this folder each time")
```

Replace the whole `VStack` that holds `Toggle("Send automatically", …)` with:

```swift
            VStack(alignment: .leading, spacing: 4) {
                Text("When pressed").font(.caption).foregroundStyle(.secondary)
                Picker("When pressed", selection: modeBinding) {
                    Text("Fill in").tag(PressMode.fill)
                    Text("Fill in and send").tag(PressMode.fillAndSend)
                    Text("Run in background").tag(PressMode.background)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                Text(modeCaption)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !folderIsDefault {
                    Text("Fill in and send is only for the default folder: other folders show a trust prompt, and an automatic Enter could accept it.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
```

- [ ] **Step 2: Circle.** In `ButtonCircleView.swift`:

Add below `@EnvironmentObject private var coordinator: PanelCoordinator`:

```swift
    @EnvironmentObject private var runs: RunRegistry
    private var run: RunRegistry.Status { runs.status(for: button.id) }
```

In the `ZStack`, after the `Image(systemName: iconName)` block, add the spinner:

```swift
                if run.running {
                    SpinningArc().allowsHitTesting(false)
                }
```

Replace the `.overlay(alignment: .bottomTrailing) { … }` block with a badge for either mode, and add an unread dot:

```swift
            .overlay(alignment: .bottomTrailing) {
                if let badge = badgeSymbol {
                    Image(systemName: badge)
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 14, height: 14)
                        .background(Circle().fill(Color.black.opacity(0.85)))
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .topTrailing) {
                if run.unread && !run.running {
                    Circle()
                        .fill(Color(nsColor: .systemBlue))
                        .frame(width: 10, height: 10)
                        .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 1))
                        .accessibilityHidden(true)
                }
            }
```

Change `.accessibilityHint(button.willAutoSend ? "Sends automatically" : "")` to `.accessibilityHint(modeHint)`.

In the context menu, insert these before `Divider()`:

```swift
            if run.running {
                Button("Stop run") { runs.stop(button.id) }
            }
            if run.lastSessionId != nil {
                Button("Open last result") { runs.openLastResult(button.id) }
            }
```

Replace `ringColor`, `labelText`, `labelColor` and `helpText`, and add `badgeSymbol` and `modeHint`:

```swift
    private var ringColor: Color {
        switch flash {
        case .pressed: return .white
        case .failed: return .red
        case .none: return run.failure != nil ? .red : Color(hex: button.ringColor)
        }
    }

    private var labelText: String {
        if case .failed(let label, _) = flash { return label }
        if run.failure != nil { return "Run failed" }
        if run.running { return "Running…" }
        return button.name
    }

    private var labelColor: Color {
        if case .failed = flash { return .red }
        return run.failure != nil ? .red : .white
    }

    private var badgeSymbol: String? {
        if button.willAutoSend { return "paperplane.fill" }
        if button.runsInBackground { return "moon.fill" }
        return nil
    }

    private var modeHint: String {
        if button.willAutoSend { return "Sends automatically" }
        if button.runsInBackground { return run.running ? "Running in the background" : "Runs in the background" }
        return ""
    }

    private var helpText: String {
        if case .failed(_, let detail) = flash { return detail }
        if let failure = run.failure { return failure }
        let firstLine = button.prompt.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        let suffix = modeHint.isEmpty ? "" : "\n" + modeHint
        return "\(button.name)\n\(firstLine)\(suffix)"
    }
```

Add at the bottom of the file:

```swift
/// A white arc spinning over the ring while a background run is going. TimelineView drives it,
/// because SwiftUI's @State macro (needed for a repeatForever animation) isn't available without Xcode.
private struct SpinningArc: View {
    var body: some View {
        TimelineView(.animation) { context in
            let period = 1.2
            let angle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period * 360
            Circle()
                .trim(from: 0, to: 0.28)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(angle))
                .padding(2) // centres the stroke on the 4pt ring drawn with strokeBorder
        }
    }
}
```

- [ ] **Step 3: Build, including the Swift 6 check, and run the tests**

Run: `swift build`, `swift build -Xswiftc -swift-version -Xswiftc 6`, then `swift test`
Expected: both builds succeed and all tests pass.

- [ ] **Step 4: Commit**

```bash
git add Sources/ClaudePanel/Views/ButtonEditorView.swift Sources/ClaudePanel/Views/ButtonCircleView.swift
git commit -m "Editor 'When pressed' picker; spinner, moon badge, unread dot and run menu items

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 11: Install and on-screen checklist (Kai)

**Files:** none changed unless a check fails.

- [ ] **Step 1: Build and install**

Run: `./build.sh`
Expected: tests pass, the build is signed with "Claude Panel Local", the app is installed to `~/Applications/Claude Panel.app`, and the app relaunches.

- [ ] **Step 2: Confirm existing buttons migrated.** Read `~/Library/Application Support/Claude Panel/buttons.json` *before* pressing anything. A v1.1 file has `autoSend` keys. After the first change saved from the panel, each button has a `mode` key and no `autoSend`, and a former `autoSend: true` button is `"mode":"fillAndSend"`.

- [ ] **Step 3: Kai runs the checklist.** Record pass or fail for each:
1. Create a button "Granola count" with the prompt "Count my Granola meetings in the last 3 days. Reply with the number only." and *Run in background*. The moon badge shows.
2. Press it. You stay in your current app, and the ring spins with "Running…". The first press shows the macOS notification permission prompt; allow it. Within about 30s a notification appears with the button name and the count.
3. Click the notification. The session opens in the Claude app, and the dot on the button clears.
4. Create a background button with the prompt "Create a file called panel-test.txt in this folder containing hi." The notification shows "1 tool blocked (read-only)" (or more), and no `panel-test.txt` exists in `~/Desktop/Claude`.
5. Press the Granola button and, while it spins, right-click → **Stop run**. The spinner stops, there is no notification, and `pgrep -fl "claude.*stream-json"` shows nothing within 5s.
6. Press both background buttons quickly. Both spin, and both notify.
7. Press a background button, then quit from the panel menu while it spins. `pgrep -fl "claude.*stream-json"` shows nothing within 5s.
8. An existing auto-send button still sends on its own, with the paper-plane badge.
9. Right-click a finished button → **Open last result**. The same session opens.
10. A background button whose prompt starts with a slash command, such as "/daily-inbox-triage", runs the skill. This is informational: record what happened.

- [ ] **Step 4: Check the log**

Run: `tail -5 ~/Library/Logs/ClaudePanel.log`
Expected: one tab-separated line per run, with outcome `finished`, `stopped` or `failed: …`, and no answer text.

- [ ] **Step 5: Fix anything that failed**, using superpowers:systematic-debugging. Rerun the failed item, then commit any fix with a message naming the checklist item.

---

### Task 12: Docs and memory

**Files:**
- Modify: `README.md`
- Modify: `docs/superpowers/specs/2026-11-25-background-runs-design.md`
- Modify: `/Users/kaimarinko/.claude/projects/-Users-kaimarinko-Desktop-Claude/memory/reference_claude_desktop_deeplink.md`

- [ ] **Step 1: README.**
- Add a `## Background runs` section after `## Auto-send`. Cover:
  - the *When pressed* picker
  - what read-only allows and refuses (section 3 of the spec, in short)
  - the notification and Open last result
  - Stop run
  - the 10-minute limit
  - the log path
  - that the bundled CLI is used
  - the untrusted-content note
- In `## Using it`, change "Run a button" to mention the three modes.
- Under "Verified behaviour", add a dated entry with the Task 11 checklist results.

- [ ] **Step 2: Spec.**
- Change `Status:` to `implemented (25/11/2026)`.
- In section 3, replace the regex line with the word-splitting rule used in Task 3: split on `_ - .` and camelCase, skip words that repeat the server name, then check the first word.
- Under "Not yet verified", record the outcomes of checklist items 2 and 10.

- [ ] **Step 3: Memory.** In `reference_claude_desktop_deeplink.md`, add a line under the background-run bullets:

```
  - Built into Claude Panel as "Run in background" (25/11/2026): panel answers can_use_tool itself via `--permission-prompt-tool stdio` (hook "allow" is ignored in dontAsk and overruled by the org "requires approval" ceiling in default mode); `--setting-sources user` keeps out the 313 accumulated allow rules in ~/Desktop/Claude/.claude/settings.local.json; slash commands DO run in -p.
```

- [ ] **Step 4: Commit and push**

```bash
git add README.md docs/superpowers/specs/2026-11-25-background-runs-design.md
git commit -m "Document background runs and record on-screen verification

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
git push -u origin background-runs
```

Merging to `main` waits for Kai's go-ahead.
