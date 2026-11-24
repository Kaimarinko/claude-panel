import Foundation

public struct ValidationResult: Equatable, Sendable {
    public var nameError: String?
    public var promptError: String?
    public var iconError: String?
    public var colorError: String?
    public var folderError: String?
    /// Non-blocking: the prompt starts with "/" and the app will defang it.
    public var slashNote = false
    /// Non-blocking: the app will cut the prompt at LinkBuilder.promptCap.
    public var overCapNote = false

    public init() {}

    public var isValid: Bool {
        [nameError, promptError, iconError, colorError, folderError].allSatisfy { $0 == nil }
    }
}

public enum ButtonValidator {
    public static func validate(
        name: String,
        prompt: String,
        icon: String,
        ringColor: String,
        folder: String,
        iconExists: (String) -> Bool,
        folderExists: (String) -> Bool
    ) -> ValidationResult {
        var result = ValidationResult()
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result.nameError = "Enter a name"
        }
        if prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result.promptError = "Enter a prompt"
        }
        let trimmedIcon = icon.trimmingCharacters(in: .whitespaces)
        if trimmedIcon.isEmpty {
            result.iconError = "Pick an icon"
        } else if !iconExists(trimmedIcon) {
            result.iconError = "No symbol called \"\(trimmedIcon)\""
        }
        if ColorHex.parse(ringColor) == nil {
            result.colorError = "Pick a colour"
        }
        if !folderExists(folder) {
            result.folderError = "Folder not found"
        }
        result.slashNote = LinkBuilder.startsWithSlash(prompt)
        result.overCapNote = LinkBuilder.isOverCap(prompt)
        return result
    }
}
