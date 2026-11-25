import Foundation

/// Finds and reads the skill and command files whose frontmatter SkillToolGuard checks.
public enum SkillFiles {
    /// Frontmatter sits at the top, so only this much of each file is read.
    public static let sizeCap = 256 * 1024

    /// Under `<home>/.claude`: skills/*/SKILL.md (following symlinks), skills/synced/*/SKILL.md and
    /// skills/synced/*/*/SKILL.md, commands/**/*.md, and in each plugins/cache/*/*/*/ the
    /// skills/*/SKILL.md and commands/**/*.md. Sorted, without duplicates; missing folders give nothing.
    public static func paths(home: String) -> [String] {
        let claude = home + "/.claude"
        var found: [String] = []
        found += skillFiles(in: claude + "/skills")
        let synced = claude + "/skills/synced"
        found += skillFiles(in: synced)
        for bucket in subdirectories(of: synced) { found += skillFiles(in: bucket) }
        found += markdownFiles(under: claude + "/commands")
        for market in subdirectories(of: claude + "/plugins/cache") {
            for plugin in subdirectories(of: market) {
                for version in subdirectories(of: plugin) {
                    found += skillFiles(in: version + "/skills")
                    found += markdownFiles(under: version + "/commands")
                }
            }
        }
        return Array(Set(found)).sorted()
    }

    /// The first `sizeCap` bytes of each file, decoded as UTF-8. A file that can't be opened or read
    /// is passed to onSkip and left out.
    public static func read(_ paths: [String], onSkip: (String) -> Void) -> [String] {
        var texts: [String] = []
        for path in paths {
            guard let handle = FileHandle(forReadingAtPath: path) else { onSkip(path); continue }
            defer { try? handle.close() }
            do {
                let data = try handle.read(upToCount: sizeCap) ?? Data()
                texts.append(String(decoding: data, as: UTF8.self))
            } catch {
                onSkip(path)
            }
        }
        return texts
    }

    /// `<dir>/*/SKILL.md` that are files.
    static func skillFiles(in dir: String) -> [String] {
        subdirectories(of: dir).map { $0 + "/SKILL.md" }.filter(isFile)
    }

    /// Every `.md` file at any depth under dir.
    static func markdownFiles(under dir: String) -> [String] {
        guard isDirectory(dir), let enumerator = FileManager.default.enumerator(atPath: dir) else { return [] }
        var result: [String] = []
        while let rel = enumerator.nextObject() as? String {
            let path = dir + "/" + rel
            if rel.hasSuffix(".md") && isFile(path) { result.append(path) }
        }
        return result
    }

    /// Entries of dir that are directories, symlinks to directories included.
    static func subdirectories(of dir: String) -> [String] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return [] }
        return names.map { dir + "/" + $0 }.filter(isDirectory)
    }

    static func isDirectory(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    static func isFile(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && !isDir.boolValue
    }
}
