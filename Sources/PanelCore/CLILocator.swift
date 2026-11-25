/// Version-name handling for picking the newest bundled CLI and the newest nvm Node.
public enum CLILocator {
    /// "2.1.331" → [2, 1, 331]; a leading "v" is ignored; nil unless every part is a number.
    public static func versionParts(_ name: String) -> [Int]? {
        let trimmed = name.hasPrefix("v") ? String(name.dropFirst()) : name
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }), let n = Int(part) else { return nil }
            numbers.append(n)
        }
        return numbers
    }

    static func isNewer(_ a: [Int], than b: [Int]) -> Bool {
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// The name with the highest version; names that aren't versions are ignored; ties keep the first
    /// ("v2.1.331" and "2.1.331" tie, and the first wins).
    public static func newest(_ names: [String]) -> String? {
        var best: (name: String, version: [Int])?
        for name in names {
            guard let version = versionParts(name) else { continue }
            if best == nil || isNewer(version, than: best!.version) { best = (name, version) }
        }
        return best?.name
    }
}
