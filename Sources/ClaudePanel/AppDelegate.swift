import AppKit
import PanelCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: PanelCoordinator?
    private var controller: PanelController?
    /// Turns a plain SIGTERM (pkill, logout) into NSApp.terminate, so applicationWillTerminate still
    /// stops the background runs. Held for the app's lifetime.
    private var sigtermSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Writing to a background run whose CLI already exited must fail softly, not kill the panel.
        signal(SIGPIPE, SIG_IGN)
        // SIGTERM's default action would skip applicationWillTerminate and orphan running `claude`
        // process groups. Process resets signal dispositions for the CLIs it launches.
        signal(SIGTERM, SIG_IGN)
        let sigterm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        sigterm.setEventHandler { NSApp.terminate(nil) }
        sigterm.resume()
        sigtermSource = sigterm
        // Demo mode (`--demo`): made-up buttons in a throwaway file, capturable window, may run beside
        // the real panel, never touches login items.
        let demo = DemoMode.isRequested(CommandLine.arguments)
        // Guard against two copies (e.g. login item plus a manual launch).
        if !demo, let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 {
            NSApp.terminate(nil)
            return
        }
        installMainMenu()
        let store: ButtonStore
        if demo {
            // Never fall back to the real buttons in a capturable window.
            guard let demoStore = try? DemoMode.makeStore() else {
                NSApp.terminate(nil)
                return
            }
            store = demoStore
        } else {
            store = ButtonStore.defaultStore()
        }
        let model = PanelModel(store: store)
        // Only a bundled app may touch login items; `swift run` must never register a debug binary.
        var loginItem: LoginItem?
        if !demo, Bundle.main.bundleURL.pathExtension == "app" {
            let item = LoginItem()
            item.applyFirstLaunchDefault()
            loginItem = item
        }
        let runs = RunRegistry(notifier: Notifier())
        let coordinator = PanelCoordinator(model: model, loginItem: loginItem, runs: runs)
        let controller = PanelController(coordinator: coordinator, capturable: demo)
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
        func add(_ title: String, _ action: String, _ key: String) {
            edit.addItem(NSMenuItem(title: title, action: Selector((action)), keyEquivalent: key))
        }
        add("Undo", "undo:", "z")
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command]
        edit.addItem(redo)
        edit.addItem(.separator())
        add("Cut", "cut:", "x")
        add("Copy", "copy:", "c")
        add("Paste", "paste:", "v")
        add("Select All", "selectAll:", "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    /// Quitting stops every background run, so no `claude` process outlives the panel.
    func applicationWillTerminate(_ notification: Notification) {
        coordinator?.runs.stopAll()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.panel.orderFrontRegardless()
        return true
    }
}
