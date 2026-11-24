import AppKit
import PanelCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: PanelCoordinator?
    private var controller: PanelController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Guard against two copies (e.g. login item plus a manual launch).
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 {
            NSApp.terminate(nil)
            return
        }
        let model = PanelModel(store: ButtonStore.defaultStore())
        // Only a bundled app may touch login items; `swift run` must never register a debug binary.
        var loginItem: LoginItem?
        if Bundle.main.bundleURL.pathExtension == "app" {
            let item = LoginItem()
            item.applyFirstLaunchDefault()
            loginItem = item
        }
        let coordinator = PanelCoordinator(model: model, loginItem: loginItem)
        let controller = PanelController(coordinator: coordinator)
        coordinator.controller = controller
        self.coordinator = coordinator
        self.controller = controller
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.panel.orderFrontRegardless()
        return true
    }
}
