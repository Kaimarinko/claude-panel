import AppKit
import ApplicationServices
import CoreGraphics

/// Presses Return in Claude once the claude:// link has opened a new session, so the prefilled
/// prompt is sent without the user pressing Enter. Needs Accessibility permission to post keys.
@MainActor
final class AutoSender {
    enum Result: Equatable {
        case sent
        case failed(label: String, detail: String)
    }

    static let claudeBundleID = "com.anthropic.claudefordesktop"
    static let pollInterval: Duration = .milliseconds(100)
    static let frontTimeout: Duration = .seconds(10)
    /// Extra wait after Claude is frontmost, so the new session's input is ready.
    static let settleWhenRunning: Duration = .milliseconds(1500)
    static let settleWhenLaunching: Duration = .milliseconds(3000)
    fileprivate static let returnKey: CGKeyCode = 36

    private var pending: Task<Void, Never>?
    private var didPrompt = false
    /// True while the panel's own UI is in use, so Return could hit one of its dialogs.
    private let isBlocked: @MainActor () -> Bool

    init(isBlocked: @escaping @MainActor () -> Bool) {
        self.isBlocked = isBlocked
    }

    /// Drops any send that is still waiting. Called on every press, auto-send or not.
    func cancel() {
        pending?.cancel()
        pending = nil
    }

    static func claudeWasRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: claudeBundleID).isEmpty
    }

    /// Call right after the link opened. `wasRunning` must be captured before opening it.
    /// A newer call cancels a send that is still waiting; the cancelled one never reports.
    func send(wasRunning: Bool, isStillCurrent: @escaping @MainActor () -> Bool, completion: @escaping @MainActor (Result) -> Void) {
        cancel()

        guard AXIsProcessTrusted() else {
            // kAXTrustedCheckOptionPrompt is a mutable global, which Swift 6 rejects; this is its value.
            if !didPrompt {
                didPrompt = true
                let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(options)
            }
            completion(.failed(
                label: "Allow access",
                detail: "Turn on Claude Panel in System Settings → Privacy & Security → Accessibility, then press again. This time the prompt was only filled in; press Enter in Claude."
            ))
            return
        }

        pending = Task { @MainActor [weak self] in
            let result = await self?.waitAndSend(wasRunning: wasRunning, isStillCurrent: isStillCurrent) ?? .failed(label: "Not sent", detail: "Cancelled.")
            guard !Task.isCancelled else { return }
            self?.pending = nil
            completion(result)
        }
    }

    private static func isClaudeFront() -> Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == claudeBundleID
    }

    private func waitAndSend(wasRunning: Bool, isStillCurrent: @MainActor () -> Bool) async -> Result {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: Self.frontTimeout)
        while !Self.isClaudeFront() {
            if clock.now >= deadline {
                return .failed(label: "Not sent", detail: "Claude didn't come to the front in time. Press Enter in Claude.")
            }
            do { try await Task.sleep(for: Self.pollInterval) } catch { return .failed(label: "Not sent", detail: "Cancelled.") }
        }
        do { try await Task.sleep(for: wasRunning ? Self.settleWhenRunning : Self.settleWhenLaunching) } catch {
            return .failed(label: "Not sent", detail: "Cancelled.")
        }

        guard Self.isClaudeFront() else {
            return .failed(label: "Not sent", detail: "Claude wasn't in front when it was time to send, so nothing was pressed. Press Enter in Claude.")
        }
        guard NSEvent.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else {
            return .failed(label: "Not sent", detail: "A modifier key was held, so nothing was pressed. Press Enter in Claude.")
        }
        guard !isBlocked() else {
            return .failed(label: "Not sent", detail: "Claude Panel's own window was in use, so nothing was pressed. Press Enter in Claude.")
        }
        // Task.sleep can return normally after cancel(), so check again right before posting.
        guard !Task.isCancelled, isStillCurrent() else {
            return .failed(label: "Not sent", detail: "Cancelled.")
        }

        // Build both events first so a key-down is never posted without its key-up.
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: Self.returnKey, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: Self.returnKey, keyDown: false) else {
            return .failed(label: "Not sent", detail: "Couldn't create the Return key event. Press Enter in Claude.")
        }
        down.flags = []
        up.flags = []
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return .sent
    }
}
