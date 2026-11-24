import Foundation
import ServiceManagement

/// Launch at login. Prefers SMAppService; falls back to a LaunchAgent if SMAppService
/// refuses the ad-hoc-signed app or needs approval.
final class LoginItem {
    static let agentLabel = "com.kaimarinko.claudepanel"
    private static let defaultAppliedKey = "loginDefaultApplied"

    private let agentURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/\(LoginItem.agentLabel).plist")

    private(set) var lastError: String?

    /// Which login route is active: "SMAppService", "LaunchAgent", or "off".
    var activeRoute: String {
        if SMAppService.mainApp.status == .enabled { return "SMAppService" }
        if FileManager.default.fileExists(atPath: agentURL.path) { return "LaunchAgent" }
        return "off"
    }

    var isEnabled: Bool { activeRoute != "off" }

    func setEnabled(_ on: Bool) {
        lastError = nil
        if on {
            do {
                try SMAppService.mainApp.register()
                if SMAppService.mainApp.status == .enabled {
                    removeStaleAgent()
                    return
                }
            } catch {
                lastError = "SMAppService: \(error.localizedDescription)"
            }
            // Don't leave a pending SMAppService registration next to the agent (double launch).
            try? SMAppService.mainApp.unregister()
            writeLaunchAgent()
        } else {
            do { try SMAppService.mainApp.unregister() }
            catch { lastError = "SMAppService: \(error.localizedDescription)" }
            if FileManager.default.fileExists(atPath: agentURL.path) {
                do { try FileManager.default.removeItem(at: agentURL) }
                catch { lastError = "Couldn't remove \(agentURL.path): \(error.localizedDescription)" }
            }
        }
    }

    /// Launch at login is on by default: enable it once, on first launch.
    func applyFirstLaunchDefault() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.defaultAppliedKey) else { return }
        setEnabled(true)
        if isEnabled {
            defaults.set(true, forKey: Self.defaultAppliedKey)
        } else {
            NSLog("ClaudePanel: couldn't enable launch at login, will retry next launch: %@", lastError ?? "unknown error")
        }
    }

    private func removeStaleAgent() {
        guard FileManager.default.fileExists(atPath: agentURL.path) else { return }
        do { try FileManager.default.removeItem(at: agentURL) }
        catch { lastError = "Couldn't remove stale \(agentURL.path): \(error.localizedDescription)" }
    }

    private func writeLaunchAgent() {
        guard let executable = Bundle.main.executableURL?.path else {
            lastError = "Couldn't find the app's executable path."
            return
        }
        let plist: [String: Any] = [
            "Label": Self.agentLabel,
            "ProgramArguments": [executable],
            "RunAtLoad": true,
        ]
        do {
            try FileManager.default.createDirectory(at: agentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: agentURL, options: .atomic)
            lastError = nil
        } catch {
            lastError = "Couldn't write \(agentURL.path): \(error.localizedDescription)"
        }
    }
}
