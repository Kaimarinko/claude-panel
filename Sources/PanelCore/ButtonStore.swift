import Foundation

public enum LoadResult: Equatable, Sendable {
    case loaded([PanelButton])
    case missing
    case corrupt(String)
}

public struct ButtonStore: Sendable {
    public static let currentVersion = 1

    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public var previousURL: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("buttons.previous.json")
    }

    public static func defaultStore() -> ButtonStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return ButtonStore(fileURL: base.appendingPathComponent("Claude Panel/buttons.json"))
    }

    public func load() -> LoadResult {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return .missing }
        do {
            let data = try Data(contentsOf: fileURL)
            let file = try JSONDecoder().decode(ButtonFile.self, from: data)
            guard file.version == Self.currentVersion else {
                return .corrupt("Unsupported version \(file.version); this app reads version \(Self.currentVersion).")
            }
            return .loaded(file.buttons)
        } catch {
            return .corrupt(String(describing: error))
        }
    }

    /// Copies the current file to buttons.previous.json, then writes atomically.
    /// Callers must not call this while the file is corrupt (PanelModel enforces that).
    public func save(_ buttons: [PanelButton]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: fileURL.path) {
            if fm.fileExists(atPath: previousURL.path) {
                try fm.removeItem(at: previousURL)
            }
            try fm.copyItem(at: fileURL, to: previousURL)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(ButtonFile(version: Self.currentVersion, buttons: buttons))
        try data.write(to: fileURL, options: .atomic)
    }
}
