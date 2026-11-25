import Foundation
import Testing
@testable import PanelCore

struct BackgroundRunnerPrepareTests {
    /// Mirrors the shape of Kai's ~/.claude/settings.json on 25/11/2026 (values trimmed).
    static let kaiUserSettings = #"""
    {"agentPushNotifEnabled":true,"cleanupPeriodDays":3650,"enabledPlugins":{"superpowers@x":true},
     "extraKnownMarketplaces":{},"hooks":{"SessionStart":[]},"inputNeededNotifEnabled":true,
     "permissions":{"allow":["mcp__metabase-mcp__execute","mcp__metabase-mcp__search",
                             "mcp__metabase-mcp__list","mcp__metabase-mcp__retrieve"],
                    "defaultMode":"bypassPermissions"},
     "skipWorkflowUsageWarning":true}
    """#
    /// Mirrors /Library/Application Support/ClaudeCode/managed-settings.json on 25/11/2026: only an env block.
    static let kaiManagedSettings = #"{"env":{"ANTHROPIC_BASE_URL":"https://gateway.example.invalid"}}"#

    static func prepare(_ user: String?, _ managed: String?) -> Result<[String], AllowRuleGuard.Refusal> {
        BackgroundRunner.prepare(settingsJSON: user.map { Data($0.utf8) }, managedSettingsJSON: managed.map { Data($0.utf8) })
    }

    static func refused(_ reason: String) -> Result<[String], AllowRuleGuard.Refusal> {
        .failure(AllowRuleGuard.Refusal(reason: reason))
    }

    @Test func kaisCurrentSettingsStart() {
        #expect(Self.prepare(Self.kaiUserSettings, Self.kaiManagedSettings) == .success([]))
    }

    @Test func noSettingsFilesStart() {
        #expect(Self.prepare(nil, nil) == .success([]))
    }

    @Test func userRulesAreCheckedByAllowRuleGuard() {
        #expect(Self.prepare(#"{"permissions":{"allow":["Bash"]}}"#, nil) == .success(["Bash"]))
        #expect(Self.prepare(#"{"permissions":{"allow":["mcp__x"]}}"#, nil)
                == Self.refused("A user allow rule grants a whole connector (mcp__x); background runs won't start"))
        #expect(Self.prepare("nope", nil) == Self.refused("Couldn't read ~/.claude/settings.json"))
    }

    @Test func managedAllowRulesRefuse() {
        #expect(Self.prepare(nil, #"{"permissions":{"allow":["mcp__x__get_y"]}}"#)
                == Self.refused(BackgroundRunner.managedAllowReason))
        #expect(Self.prepare(nil, #"{"permissions":{"allow":"Bash"}}"#)
                == Self.refused(BackgroundRunner.managedUnreadableReason))
        #expect(Self.prepare(nil, #"{"permissions":{"allow":[]}}"#) == .success([]))
    }

    @Test func unreadableManagedSettingsRefuse() {
        #expect(Self.prepare(nil, "{") == Self.refused(BackgroundRunner.managedUnreadableReason))
        #expect(Self.prepare(nil, #"{"permissions":3}"#) == Self.refused(BackgroundRunner.managedUnreadableReason))
    }

    @Test(arguments: [true, false])
    func additionalDirectoriesRefuse(inManaged: Bool) {
        let json = #"{"permissions":{"additionalDirectories":["/Users/x/elsewhere"]}}"#
        let result = inManaged ? Self.prepare(nil, json) : Self.prepare(json, nil)
        #expect(result == Self.refused(BackgroundRunner.extraDirectoriesReason))
        let malformed = #"{"permissions":{"additionalDirectories":"/Users/x"}}"#
        #expect((inManaged ? Self.prepare(nil, malformed) : Self.prepare(malformed, nil))
                == Self.refused(BackgroundRunner.extraDirectoriesReason))
        let empty = #"{"permissions":{"additionalDirectories":[]}}"#
        #expect((inManaged ? Self.prepare(nil, empty) : Self.prepare(empty, nil)) == .success([]))
    }

    @Test func readsTheFilesAtPaths() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("prep-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let missing = dir.path + "/missing.json"
        let user = dir.appendingPathComponent("settings.json")
        let managed = dir.appendingPathComponent("managed-settings.json")
        try Data(Self.kaiUserSettings.utf8).write(to: user)
        try Data(Self.kaiManagedSettings.utf8).write(to: managed)
        #expect(BackgroundRunner.prepare(settingsPath: missing, managedSettingsPath: missing) == .success([]))
        #expect(BackgroundRunner.prepare(settingsPath: user.path, managedSettingsPath: managed.path) == .success([]))
        // A path that exists but can't be read as a file refuses rather than counting as missing.
        #expect(BackgroundRunner.prepare(settingsPath: dir.path, managedSettingsPath: missing)
                == Self.refused("Couldn't read ~/.claude/settings.json"))
        #expect(BackgroundRunner.prepare(settingsPath: missing, managedSettingsPath: dir.path)
                == Self.refused(BackgroundRunner.managedUnreadableReason))
    }

    @Test func managedSettingsPathIsTheSystemOne() {
        #expect(BackgroundRunner.managedSettingsPath == "/Library/Application Support/ClaudeCode/managed-settings.json")
    }
}
