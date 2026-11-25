import AppKit
import PanelCore
import SwiftUI

struct ButtonEditorView: View {
    let existing: PanelButton?
    let onClose: () -> Void
    @EnvironmentObject private var model: PanelModel

    // @StateObject rather than @State: the @State macro's plugin ships only with Xcode.
    @StateObject private var draft: Draft

    @MainActor
    final class Draft: ObservableObject {
        @Published var name: String { didSet { saveError = nil } }
        @Published var prompt: String { didSet { saveError = nil } }
        @Published var icon: String { didSet { saveError = nil } }
        @Published var ringColor: String { didSet { saveError = nil } }
        @Published var folder: String { didSet { saveError = nil } }
        @Published var mode: PressMode { didSet { saveError = nil } }
        @Published var attempted = false
        @Published var saveError: String?

        init(_ start: PanelButton) {
            name = start.name
            prompt = start.prompt
            icon = start.icon
            ringColor = start.ringColor
            folder = start.folder
            mode = start.mode
        }
    }

    init(existing: PanelButton?, onClose: @escaping () -> Void) {
        self.existing = existing
        self.onClose = onClose
        _draft = StateObject(wrappedValue: Draft(existing ?? PanelButton(name: "", prompt: "")))
    }

    private var folderIsDefault: Bool { LinkBuilder.linkFolder(for: draft.folder) == nil }

    /// "Fill in and send" can't be chosen, or shown as chosen, for a non-default folder.
    private var modeBinding: Binding<PressMode> {
        Binding(
            get: { draft.mode == .fillAndSend && !folderIsDefault ? .fill : draft.mode },
            set: { new in
                if new == .fillAndSend && !folderIsDefault {
                    // The radio has already drawn the rejected choice; make it read .fill back.
                    draft.objectWillChange.send()
                } else {
                    draft.mode = new
                }
            }
        )
    }

    private var modeCaption: String {
        switch modeBinding.wrappedValue {
        case .fill: return "Opens Claude with the prompt filled in. You press Enter."
        case .fillAndSend: return "Presses Enter for you once Claude opens. Needs Accessibility permission."
        case .background: return "Runs out of sight with read-only tools (Opus 5.5), then notifies you. Click the notification to open it in Claude."
        }
    }

    private var validation: ValidationResult {
        ButtonValidator.validate(
            name: draft.name, prompt: draft.prompt, icon: draft.icon, ringColor: draft.ringColor, folder: draft.folder,
            iconExists: { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil },
            folderExists: isExistingDirectory
        )
    }

    var body: some View {
        let result = validation
        VStack(alignment: .leading, spacing: 12) {
            Text(existing == nil ? "New button" : "Edit button").font(.headline)

            field("Name", error: draft.attempted ? result.nameError : nil) {
                TextField("Inbox triage", text: $draft.name)
            }

            field("Prompt", error: draft.attempted ? result.promptError : nil) {
                TextEditor(text: $draft.prompt)
                    .font(.body)
                    .frame(height: 110)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.4)))
            }
            if result.slashNote && draft.mode != .background {
                note("Links can't run slash commands: the Claude app turns / into plain text. Write it as \"Run the daily-inbox-triage skill\" instead.")
            }
            if result.overCapNote && draft.mode != .background {
                note("This prompt is over \(LinkBuilder.promptCap) characters, so the Claude app will cut it short.")
            }

            field("Icon", error: draft.attempted ? result.iconError : nil) {
                IconPickerView(icon: $draft.icon)
            }

            field("Ring colour", error: draft.attempted ? result.colorError : nil) {
                ColorSwatchesView(hex: $draft.ringColor)
            }

            field("Folder", error: draft.attempted ? result.folderError : nil) {
                HStack {
                    Text(draft.folder)
                        .help(draft.folder)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Choose…") { chooseFolder() }
                }
                Text(draft.mode == .background
                     ? "The background run works in this folder"
                     : LinkBuilder.linkFolder(for: draft.folder) == nil
                        ? "Opens with no trust prompt"
                        : "Claude will ask to trust this folder each time")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("When pressed").font(.caption).foregroundStyle(.secondary)
                Picker("When pressed", selection: modeBinding) {
                    Text("Fill in").tag(PressMode.fill)
                    Text("Fill in and send").tag(PressMode.fillAndSend)
                    Text("Run in background").tag(PressMode.background)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                Text(modeCaption)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !folderIsDefault && draft.mode != .background {
                    Text("Fill in and send is only for the default folder: other folders show a trust prompt, and an automatic Enter could accept it.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let saveError = draft.saveError {
                Text(saveError).font(.caption).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { onClose() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save(result) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 340)
        .onReceive(model.$state) { state in
            guard let existing else { return }
            switch state {
            case .ready(let buttons):
                if !buttons.contains(where: { $0.id == existing.id }) { onClose() }
            case .error:
                onClose()
            }
        }
    }

    @ViewBuilder
    private func field<Content: View>(_ label: String, error: String?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            content()
            if let error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func save(_ result: ValidationResult) {
        draft.attempted = true
        guard result.isValid else { return }
        let trimmedName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedIcon = draft.icon.trimmingCharacters(in: .whitespaces)
        let ok: Bool
        if var button = existing {
            button.name = trimmedName
            button.prompt = draft.prompt
            button.icon = trimmedIcon
            button.ringColor = draft.ringColor
            button.folder = draft.folder
            button.mode = draft.mode
            ok = model.update(button.sanitised())
        } else {
            ok = model.add(PanelButton(name: trimmedName, prompt: draft.prompt, icon: trimmedIcon, ringColor: draft.ringColor, folder: draft.folder, mode: draft.mode).sanitised())
        }
        if ok {
            onClose()
        } else {
            draft.saveError = model.lastSaveError ?? "Couldn't save."
        }
    }

    private func chooseFolder() {
        let openPanel = NSOpenPanel()
        openPanel.canChooseDirectories = true
        openPanel.canChooseFiles = false
        openPanel.allowsMultipleSelection = false
        openPanel.sharingType = .none
        if isExistingDirectory(draft.folder) {
            openPanel.directoryURL = URL(fileURLWithPath: draft.folder)
        }
        if openPanel.runModal() == .OK, let url = openPanel.url {
            draft.folder = url.path
        }
    }
}
