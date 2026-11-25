import Foundation
import PanelCore

/// Where the command-line Claude and Node live, and the clean environment a run gets.
enum CLIPaths {
    static var bundledRoot: String { NSHomeDirectory() + "/Library/Application Support/Claude/claude-code" }
    static var fallbackCLI: String { NSHomeDirectory() + "/.local/bin/claude" }
    static var nvmNodeRoot: String { NSHomeDirectory() + "/.nvm/versions/node" }

    /// The newest bundled CLI build that is verified and is an executable regular file, else
    /// ~/.local/bin/claude if it is one, else nil.
    static func claudeExecutable() -> String? {
        let fm = FileManager.default
        var versions = (try? fm.contentsOfDirectory(atPath: bundledRoot)) ?? []
        while let version = CLILocator.newest(versions) {
            versions.removeAll { $0 == version }
            let versionDir = bundledRoot + "/" + version
            for build in ((try? fm.contentsOfDirectory(atPath: versionDir)) ?? []).sorted() {
                let buildDir = versionDir + "/" + build
                guard isVerified(buildDir: buildDir, build: build) else { continue }
                let exe = buildDir + "/claude.app/Contents/MacOS/claude"
                if isExecutableRegularFile(exe) { return exe }
            }
        }
        return isExecutableRegularFile(fallbackCLI) ? fallbackCLI : nil
    }

    /// A finished download has a `.verified` file whose contents start with the build folder's name
    /// (seen 25/11/2026: 2.1.331/5cdc5c10ac5c/.verified holds a hash starting "5cdc5c10ac5c").
    static func isVerified(buildDir: String, build: String) -> Bool {
        guard !build.isEmpty, let data = FileManager.default.contents(atPath: buildDir + "/.verified") else { return false }
        return String(decoding: data, as: UTF8.self).hasPrefix(build)
    }

    /// Executable and, with symlinks followed, a regular file (not a directory).
    static func isExecutableRegularFile(_ path: String) -> Bool {
        var info = stat()
        guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return false }
        return FileManager.default.isExecutableFile(atPath: path)
    }

    /// The newest ~/.nvm Node whose bin has npx; metabase-mcp is started with npx and needs it.
    static func nodeBin() -> String? {
        var names = (try? FileManager.default.contentsOfDirectory(atPath: nvmNodeRoot)) ?? []
        while let newest = CLILocator.newest(names) {
            names.removeAll { $0 == newest }
            let bin = nvmNodeRoot + "/" + newest + "/bin"
            if isExecutableRegularFile(bin + "/npx") { return bin }
        }
        return nil
    }

    /// Only what a run needs: nothing from this app's own environment leaks in except TMPDIR.
    static func environment() -> [String: String] {
        let home = NSHomeDirectory()
        var path = [home + "/.local/bin"]
        if let node = nodeBin() { path.append(node) }
        path += ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        var env = ["HOME": home, "USER": NSUserName(), "LOGNAME": NSUserName(), "LANG": "en_AU.UTF-8",
                   "PATH": path.joined(separator: ":")]
        if let tmp = ProcessInfo.processInfo.environment["TMPDIR"] { env["TMPDIR"] = tmp }
        return env
    }
}
