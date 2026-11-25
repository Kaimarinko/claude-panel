import AppKit
import Combine
import PanelCore
import SwiftUI

@MainActor
final class PanelCoordinator: NSObject, ObservableObject, NSPopoverDelegate {
    enum RunOutcome: Equatable {
        case opened
        case failed(label: String, detail: String)
    }

    let model: PanelModel
    let loginItem: LoginItem?
    let runs: RunRegistry
    weak var controller: PanelController?
    @Published var editorOpen = false
    private var popover: NSPopover?
    private var editorPreviousApp: NSRunningApplication?
    private var escMonitor: Any?
    private var autoSender: AutoSender!
    private var pressGate = PressGate()

    init(model: PanelModel, loginItem: LoginItem?, runs: RunRegistry) {
        self.model = model
        self.loginItem = loginItem
        self.runs = runs
        super.init()
        autoSender = AutoSender(isBlocked: { [weak self] in
            (self?.editorOpen ?? false) || NSApp.modalWindow != nil || NSApp.isActive || NSApp.keyWindow != nil
        })
    }

    func run(_ button: PanelButton, completion: @escaping @MainActor (RunOutcome) -> Void) {
        // Any press drops a pending send first, so it can't land on this press's trust prompt.
        autoSender.cancel()
        // A press whose link is still opening can't be cancelled yet; the token lets it notice later.
        let token = pressGate.begin()
        guard isExistingDirectory(button.folder) else {
            completion(.failed(label: "Folder missing", detail: "Folder not found: \(button.folder)"))
            return
        }
        if button.runsInBackground {
            // A second press on a running button starts nothing; the press flash is the feedback.
            runs.start(button)
            completion(.opened)
            return
        }
        guard let url = LinkBuilder.url(prompt: button.prompt, folder: LinkBuilder.linkFolder(for: button.folder)) else {
            completion(.failed(label: "Bad link", detail: "Couldn't build the claude:// link for this prompt."))
            return
        }
        let autoSend = button.willAutoSend
        // Must be read before the link launches Claude, to pick the settle delay.
        let wasRunning = autoSend ? AutoSender.claudeWasRunning() : true
        NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration()) { [weak self] _, error in
            Task { @MainActor in
                guard error == nil else {
                    completion(.failed(label: "Can't open", detail: "Couldn't open Claude: \(error?.localizedDescription ?? "unknown error")"))
                    return
                }
                // The press flash ends here; a later send problem arrives as a second, failed outcome.
                completion(.opened)
                guard autoSend, let self, self.pressGate.isCurrent(token) else { return }
                self.autoSender.send(wasRunning: wasRunning, isStillCurrent: { [weak self] in self?.pressGate.isCurrent(token) ?? false }) { result in
                    if case .failed(let label, let detail) = result {
                        completion(.failed(label: label, detail: detail))
                    }
                }
            }
        }
    }

    /// Opens the add/edit popover anchored to the circle in slot `slotIndex`.
    func showEditor(existing: PanelButton?, slotIndex: Int) {
        guard let controller else { return }
        // Replacing an open editor: keep the original previous app and skip its cleanup.
        var previous = editorPreviousApp
        if let old = popover {
            old.delegate = nil
            removeEscMonitor()
            old.close()
            popover = nil
        } else {
            previous = beginAlert()
        }
        editorPreviousApp = previous
        let editor = ButtonEditorView(existing: existing, onClose: { [weak self] in self?.closeEditor() })
            .environmentObject(model)
        let hosting = NSHostingController(rootView: editor)
        hosting.sizingOptions = .preferredContentSize
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.animates = true
        popover.delegate = self
        popover.contentViewController = hosting
        NSApp.activate()
        NSColorPanel.shared.sharingType = .none
        editorOpen = true
        self.popover = popover
        // anchorView is flipped (top-left origin), so .maxY puts the popover below the slot.
        popover.show(relativeTo: controller.anchorRect(forSlot: slotIndex), of: controller.anchorView, preferredEdge: .maxY)
        // The popover is its own window and doesn't inherit the panel's sharing setting.
        popover.contentViewController?.view.window?.sharingType = .none
        popover.contentViewController?.view.window?.makeKey()
        // Esc closes the editor even while a text field has focus.
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Only Esc aimed at the popover window, or the panel (a new-button editor has no focused field yet); alerts and the folder picker keep their Esc.
            guard event.keyCode == 53, let self, self.popover?.isShown == true,
                  NSApp.modalWindow == nil,
                  event.window === self.popover?.contentViewController?.view.window
                    || event.window === self.controller?.panel else { return event }
            self.closeEditor()
            return nil
        }
    }

    private func removeEscMonitor() {
        if let escMonitor { NSEvent.removeMonitor(escMonitor) }
        escMonitor = nil
    }

    /// Cleanup runs in `popoverDidClose`, exactly once, whoever closed the popover.
    func closeEditor() {
        // An animated close overlapping the panel resize (save adds a row) makes the panel flicker.
        popover?.animates = false
        popover?.close()
    }

    func popoverDidClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPopover, closed === popover else { return }
        popover = nil
        removeEscMonitor()
        editorOpen = false
        if NSColorPanel.shared.isVisible { NSColorPanel.shared.close() }
        let previous = editorPreviousApp
        editorPreviousApp = nil
        endAlert(restoring: previous)
    }

    func duplicate(_ button: PanelButton) {
        report(model.duplicate(id: button.id))
    }

    @discardableResult
    func move(id: UUID, to index: Int) -> Bool {
        let ok = model.move(id: id, toIndex: index)
        report(ok)
        return ok
    }

    func confirmDelete(_ button: PanelButton) {
        let previous = beginAlert()
        let alert = NSAlert()
        alert.messageText = "Delete \"\(button.name)\"?"
        alert.informativeText = "The version of your buttons before this change is kept in buttons.previous.json."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        let response = alert.runModal()
        endAlert(restoring: previous)
        if response == .alertFirstButtonReturn {
            let deleted = model.delete(id: button.id)
            // A deleted button's run would otherwise carry on with nothing to show it.
            if deleted { runs.stop(button.id) }
            report(deleted)
        }
    }

    func resetPosition() {
        controller?.moveToDefault()
    }

    func setLaunchAtLogin(_ on: Bool) {
        guard let loginItem else { return }
        loginItem.setEnabled(on)
        if let error = loginItem.lastError, loginItem.isEnabled != on {
            showAlert("Couldn't change launch at login", error)
        }
    }

    func makeBackgroundMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(ClosureMenuItem(title: "Reset position") { [weak self] in self?.resetPosition() })
        let login = ClosureMenuItem(title: "Launch at login") { [weak self] in
            guard let self, let item = self.loginItem else { return }
            self.setLaunchAtLogin(!item.isEnabled)
        }
        if let loginItem {
            login.state = loginItem.isEnabled ? .on : .off
        } else {
            login.state = .off
            login.isEnabled = false
        }
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: "Quit Claude Panel") { NSApp.terminate(nil) })
        return menu
    }

    private func report(_ ok: Bool) {
        guard !ok else { return }
        showAlert("Couldn't save your buttons", model.lastSaveError ?? "Unknown error")
    }

    private func showAlert(_ title: String, _ detail: String) {
        let previous = beginAlert()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.alertStyle = .warning
        alert.runModal()
        endAlert(restoring: previous)
    }

    private func beginAlert() -> NSRunningApplication? {
        let previous = NSWorkspace.shared.frontmostApplication
        NSApp.activate()
        return previous
    }

    private func endAlert(restoring previous: NSRunningApplication?) {
        controller?.refreshHover()
        if let previous, previous.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previous.activate()
        }
    }
}
