import Foundation

public enum LoadResult: Equatable, Sendable {
    case loaded([PanelButton])
    case missing
    case corrupt(String)
}

public enum ButtonStoreError: Error, Equatable, Sendable {
    /// The file on disk differs from what the caller last loaded or saved.
    case changedOnDisk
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

    /// Raw bytes of the file, or nil when it doesn't exist.
    public func readFile() throws -> Data? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        return try Data(contentsOf: fileURL)
    }

    /// Reads and parses the file in one step.
    public func load() -> LoadResult {
        do {
            guard let data = try readFile() else { return .missing }
            return Self.parse(data)
        } catch {
            return .corrupt("Couldn't read the file: \(error.localizedDescription)")
        }
    }

    private struct VersionProbe: Decodable { let version: Int }

    public static func parse(_ data: Data) -> LoadResult {
        let decoder = JSONDecoder()
        do {
            let probe = try decoder.decode(VersionProbe.self, from: data)
            guard probe.version == currentVersion else {
                return .corrupt("Unsupported version \(probe.version); this app reads version \(currentVersion).")
            }
            let file = try decoder.decode(ButtonFile.self, from: data)
            var seen = Set<UUID>()
            for button in file.buttons where !seen.insert(button.id).inserted {
                return .corrupt("Duplicate button id \(button.id.uuidString)")
            }
            return .loaded(file.buttons)
        } catch let error as DecodingError {
            return .corrupt(describe(error))
        } catch {
            return .corrupt("Invalid JSON")
        }
    }

    private static func describe(_ error: DecodingError) -> String {
        func path(_ context: DecodingError.Context) -> String {
            context.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
        }
        switch error {
        case .dataCorrupted(let context):
            let at = path(context)
            return at.isEmpty ? "Invalid JSON" : "Invalid value at \(at)"
        case .keyNotFound(let key, let context):
            let at = path(context)
            let field = "Missing field '\(key.stringValue)'"
            return at.isEmpty ? field : "\(field) at \(at)"
        case .typeMismatch(_, let context), .valueNotFound(_, let context):
            let at = path(context)
            return "Wrong type at \(at.isEmpty ? "top level" : at)"
        @unknown default: return "Invalid JSON"
        }
    }

    /// Writes `buttons` and returns the bytes written. Throws `.changedOnDisk`, without
    /// writing, if the file's current bytes differ from `expectedSnapshot` (nil = no file).
    /// Copies the current file to buttons.previous.json first, replacing it safely.
    /// Callers must not call this while the file is corrupt (PanelModel enforces that).
    @discardableResult
    public func save(_ buttons: [PanelButton], expectedSnapshot: Data?) throws -> Data {
        let fm = FileManager.default
        guard try readFile() == expectedSnapshot else { throw ButtonStoreError.changedOnDisk }
        let folder = fileURL.deletingLastPathComponent()
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if expectedSnapshot != nil {
            let temp = folder.appendingPathComponent(".buttons.previous.tmp")
            if fm.fileExists(atPath: temp.path) { try fm.removeItem(at: temp) }
            try fm.copyItem(at: fileURL, to: temp)
            if fm.fileExists(atPath: previousURL.path) {
                _ = try fm.replaceItemAt(previousURL, withItemAt: temp)
            } else {
                try fm.moveItem(at: temp, to: previousURL)
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(ButtonFile(version: Self.currentVersion, buttons: buttons))
        try data.write(to: fileURL, options: .atomic)
        return data
    }
}
