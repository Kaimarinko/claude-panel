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
    private static let returnKey: CGKeyCode = 36

    private var pending: Task<Void, Never>?

    static func claudeWasRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: claudeBundleID).isEmpty
    }

    /// Call right after the link opened. `wasRunning` must be captured before opening it.
    /// A newer call cancels a send that is still waiting; the cancelled one never reports.
    func send(wasRunning: Bool, completion: @escaping @MainActor (Result) -> Void) {
        pending?.cancel()

        guard AXIsProcessTrusted() else {
            // kAXTrustedCheckOptionPrompt is a mutable global, which Swift 6 rejects; this is its value.
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            completion(.failed(
                label: "Allow access",
                detail: "Turn on Claude Panel in System Settings → Privacy & Security → Accessibility, then press again. This time the prompt was only filled in; press Enter in Claude."
            ))
            return
        }

        pending = Task { @MainActor [weak self] in
            let result = await Self.waitAndSend(wasRunning: wasRunning)
            guard !Task.isCancelled else { return }
            self?.pending = nil
            completion(result)
        }
    }

    private static func isClaudeFront() -> Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == claudeBundleID
    }

    private static func waitAndSend(wasRunning: Bool) async -> Result {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: frontTimeout)
        while !isClaudeFront() {
            if clock.now >= deadline {
                return .failed(label: "Not sent", detail: "Claude didn't come to the front in time. Press Enter in Claude.")
            }
            do { try await Task.sleep(for: pollInterval) } catch { return .failed(label: "Not sent", detail: "Cancelled.") }
        }
        do { try await Task.sleep(for: wasRunning ? settleWhenRunning : settleWhenLaunching) } catch {
            return .failed(label: "Not sent", detail: "Cancelled.")
        }

        let held = NSEvent.modifierFlags.intersection([.command, .option, .control, .shift])
        guard isClaudeFront(), held.isEmpty else {
            return .failed(label: "Not sent", detail: "Claude wasn't in front when it was time to send, so nothing was pressed. Press Enter in Claude.")
        }

        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: returnKey, keyDown: down) else {
                return .failed(label: "Not sent", detail: "Couldn't create the Return key event. Press Enter in Claude.")
            }
            event.flags = []
            event.post(tap: .cghidEventTap)
        }
        return .sent
    }
}
