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
        // Called on a background queue: @Sendable keeps it from inheriting main-actor isolation.
        center.requestAuthorization(options: [.alert]) { @Sendable granted, error in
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
        // Called on a background queue, like the authorisation handler above.
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) { @Sendable error in
            guard let error else { return }
            let stamp = ISO8601DateFormatter().string(from: Date())
            RunLog.append("\(stamp)\tnotification not shown: \(error.localizedDescription)")
        }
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
