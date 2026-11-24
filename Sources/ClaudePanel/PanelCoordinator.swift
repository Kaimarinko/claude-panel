import AppKit
import Combine
import PanelCore

@MainActor
final class PanelCoordinator: ObservableObject {
    enum RunOutcome: Equatable {
        case opened
        case failed(label: String, detail: String)
    }

    let model: PanelModel
    let loginItem: LoginItem
    weak var controller: PanelController?
    @Published var editorOpen = false

    init(model: PanelModel, loginItem: LoginItem) {
        self.model = model
        self.loginItem = loginItem
    }

    func run(_ button: PanelButton, completion: @escaping (RunOutcome) -> Void) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: button.folder, isDirectory: &isDirectory), isDirectory.boolValue else {
            completion(.failed(label: "Folder missing", detail: "Folder not found: \(button.folder)"))
            return
        }
        guard let url = LinkBuilder.url(prompt: button.prompt, folder: button.folder) else {
            completion(.failed(label: "Bad link", detail: "Couldn't build the claude:// link for this prompt."))
            return
        }
        NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            Task { @MainActor in
                completion(error == nil ? .opened : .failed(label: "Can't open", detail: "Couldn't open Claude"))
            }
        }
    }

    func duplicate(_ button: PanelButton) {
        report(model.duplicate(id: button.id))
    }

    func move(id: UUID, to index: Int) {
        report(model.move(id: id, toIndex: index))
    }

    func confirmDelete(_ button: PanelButton) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Delete \"\(button.name)\"?"
        alert.informativeText = "The version of your buttons before this change is kept in buttons.previous.json."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn {
            report(model.delete(id: button.id))
        }
    }

    func resetPosition() {
        controller?.moveToDefault()
    }

    func setLaunchAtLogin(_ on: Bool) {
        loginItem.setEnabled(on)
        if let error = loginItem.lastError, loginItem.isEnabled != on {
            showAlert("Couldn't change launch at login", error)
        }
    }

    func makeBackgroundMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(title: "Reset position") { [weak self] in self?.resetPosition() })
        let login = ClosureMenuItem(title: "Launch at login") { [weak self] in
            guard let self else { return }
            self.setLaunchAtLogin(!self.loginItem.isEnabled)
        }
        login.state = loginItem.isEnabled ? .on : .off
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
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.alertStyle = .warning
        alert.runModal()
    }
}
