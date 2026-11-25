import Foundation
import PanelCore

/// Where the command-line Claude and Node live, and the clean environment a run gets.
enum CLIPaths {
    static var bundledRoot: String { NSHomeDirectory() + "/Library/Application Support/Claude/claude-code" }
    static var fallbackCLI: String { NSHomeDirectory() + "/.local/bin/claude" }
    static var nvmNodeRoot: String { NSHomeDirectory() + "/.nvm/versions/node" }

    /// The newest bundled CLI that is executable, else ~/.local/bin/claude, else nil.
    static func claudeExecutable() -> String? {
        let fm = FileManager.default
        var versions = (try? fm.contentsOfDirectory(atPath: bundledRoot)) ?? []
        while let version = CLILocator.newest(versions) {
            versions.removeAll { $0 == version }
            let versionDir = bundledRoot + "/" + version
            for build in ((try? fm.contentsOfDirectory(atPath: versionDir)) ?? []).sorted() {
                let exe = versionDir + "/" + build + "/claude.app/Contents/MacOS/claude"
                if fm.isExecutableFile(atPath: exe) { return exe }
            }
        }
        return fm.isExecutableFile(atPath: fallbackCLI) ? fallbackCLI : nil
    }

    /// The newest ~/.nvm Node's bin directory; metabase-mcp is started with npx and needs it.
    static func nodeBin() -> String? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: nvmNodeRoot)) ?? []
        guard let newest = CLILocator.newest(names) else { return nil }
        let bin = nvmNodeRoot + "/" + newest + "/bin"
        return FileManager.default.fileExists(atPath: bin) ? bin : nil
    }

    /// Only what a run needs: nothing from this app's own environment leaks in except TMPDIR.
    static func environment() -> [String: String] {
        let home = NSHomeDirectory()
        var path = [home + "/.local/bin"]
        if let node = nodeBin() { path.append(node) }
        path += ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        var env = ["HOME": home, "USER": NSUserName(), "LOGNAME": NSUserName(), "PATH": path.joined(separator: ":")]
        if let tmp = ProcessInfo.processInfo.environment["TMPDIR"] { env["TMPDIR"] = tmp }
        return env
    }
}
