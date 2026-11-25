import Foundation

public enum LinkBuilder {
    /// Claude.app slices the prompt to this many UTF-16 units (`pN = 14336`, read from
    /// app.asar on 24/11/2026).
    public static let promptCap = 14_336

    /// RFC 3986 unreserved characters only. Everything else, including `+`, `&`, `/` and
    /// space, is percent-encoded so the app's URLSearchParams can't misread it.
    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    public static func encode(_ value: String) -> String? {
        value.addingPercentEncoding(withAllowedCharacters: unreserved)
    }

    /// `folder == nil` leaves the folder parameter out: the Claude app tags any link that names a
    /// folder as external and asks to trust it every time, but a folder-less link opens silently
    /// in the app's current folder.
    public static func url(prompt: String, folder: String?) -> URL? {
        guard let q = encode(prompt) else { return nil }
        guard let folder else { return URL(string: "claude://code/new?q=\(q)") }
        guard let f = encode(folder) else { return nil }
        return URL(string: "claude://code/new?q=\(q)&folder=\(f)")
    }

    /// The folder to put in the link: nil when `folder` is the default folder (same path after
    /// normalisation), so the link can omit it. Any other folder is returned unchanged.
    public static func linkFolder(for folder: String, defaultFolder: String = PanelButton.defaultFolder) -> String? {
        normalised(folder) == normalised(defaultFolder) ? nil : folder
    }

    private static func normalised(_ path: String) -> String {
        (path as NSString).standardizingPath
    }

    public static func startsWithSlash(_ prompt: String) -> Bool {
        prompt.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("/")
    }

    public static func isOverCap(_ prompt: String) -> Bool {
        prompt.utf16.count > promptCap
    }

    /// `claude://resume?session=<uuid>`: imports a command-line session into the Claude app and
    /// opens it (verified 25/11/2026). Only a UUID is accepted, so nothing else can be injected.
    public static func resumeURL(sessionId: String) -> URL? {
        guard UUID(uuidString: sessionId) != nil else { return nil }
        return URL(string: "claude://resume?session=\(sessionId.lowercased())")
    }
}
