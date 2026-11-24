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

    public static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    public static func url(prompt: String, folder: String) -> URL? {
        guard let q = prompt.addingPercentEncoding(withAllowedCharacters: unreserved),
              let f = folder.addingPercentEncoding(withAllowedCharacters: unreserved) else { return nil }
        return URL(string: "claude://code/new?q=\(q)&folder=\(f)")
    }

    public static func startsWithSlash(_ prompt: String) -> Bool {
        prompt.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("/")
    }

    public static func isOverCap(_ prompt: String) -> Bool {
        prompt.utf16.count > promptCap
    }
}
