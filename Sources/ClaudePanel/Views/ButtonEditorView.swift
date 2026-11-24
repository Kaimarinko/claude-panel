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
        @Published var name: String
        @Published var prompt: String
        @Published var icon: String
        @Published var ringColor: String
        @Published var folder: String
        @Published var attempted = false
        @Published var saveError: String?

        init(_ start: PanelButton) {
            name = start.name
            prompt = start.prompt
            icon = start.icon
            ringColor = start.ringColor
            folder = start.folder
        }
    }

    private var name: String { draft.name }
    private var prompt: String { draft.prompt }
    private var icon: String { draft.icon }
    private var ringColor: String { draft.ringColor }
    private var folder: String { draft.folder }
    private var attempted: Bool { draft.attempted }
    private var saveError: String? { draft.saveError }

    init(existing: PanelButton?, onClose: @escaping () -> Void) {
        self.existing = existing
        self.onClose = onClose
        _draft = StateObject(wrappedValue: Draft(existing ?? PanelButton(name: "", prompt: "")))
    }

    private var validation: ValidationResult {
        ButtonValidator.validate(
            name: name, prompt: prompt, icon: icon, ringColor: ringColor, folder: folder,
            iconExists: { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil },
            folderExists: { path in
                var isDirectory: ObjCBool = false
                return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
            }
        )
    }

    var body: some View {
        let result = validation
        VStack(alignment: .leading, spacing: 12) {
            Text(existing == nil ? "New button" : "Edit button").font(.headline)

            field("Name", error: attempted ? result.nameError : nil) {
                TextField("Inbox triage", text: $draft.name)
            }

            field("Prompt", error: attempted ? result.promptError : nil) {
                TextEditor(text: $draft.prompt)
                    .font(.body)
                    .frame(height: 110)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.4)))
            }
            if result.slashNote {
                note("Links can't run slash commands: the Claude app turns / into plain text. Write it as \"Run the daily-inbox-triage skill\" instead.")
            }
            if result.overCapNote {
                note("This prompt is over \(LinkBuilder.promptCap) characters, so the Claude app will cut it short.")
            }

            field("Icon", error: attempted ? result.iconError : nil) {
                IconPickerView(icon: $draft.icon)
            }

            field("Ring colour", error: attempted ? result.colorError : nil) {
                ColorSwatchesView(hex: $draft.ringColor)
            }

            field("Folder", error: attempted ? result.folderError : nil) {
                HStack {
                    Text(folder)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Choose…") { chooseFolder() }
                }
            }

            if let saveError {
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
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedIcon = icon.trimmingCharacters(in: .whitespaces)
        let ok: Bool
        if var button = existing {
            button.name = trimmedName
            button.prompt = prompt
            button.icon = trimmedIcon
            button.ringColor = ringColor
            button.folder = folder
            ok = model.update(button)
        } else {
            ok = model.add(PanelButton(name: trimmedName, prompt: prompt, icon: trimmedIcon, ringColor: ringColor, folder: folder))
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
        openPanel.directoryURL = URL(fileURLWithPath: folder)
        if openPanel.runModal() == .OK, let url = openPanel.url {
            draft.folder = url.path
        }
    }
}
