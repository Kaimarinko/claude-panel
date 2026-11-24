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
        installMainMenu()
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

    /// LSUIElement apps have no menu bar, so Cmd-X/C/V/A/Z only reach text fields through a (hidden) main menu.
    private func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        appItem.submenu = NSMenu()
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        func add(_ title: String, _ action: String, _ key: String, shift: Bool = false) {
            let item = NSMenuItem(title: title, action: Selector((action)), keyEquivalent: key)
            if shift { item.keyEquivalentModifierMask = [.command, .shift] }
            edit.addItem(item)
        }
        add("Undo", "undo:", "z")
        add("Redo", "redo:", "z", shift: true)
        edit.addItem(.separator())
        add("Cut", "cut:", "x")
        add("Copy", "copy:", "c")
        add("Paste", "paste:", "v")
        add("Select All", "selectAll:", "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.panel.orderFrontRegardless()
        return true
    }
}
