import Foundation

/// One background run: launches the command-line Claude, waits for connectors, sends the
/// prompt, answers every tool request with BackgroundPolicy, and reports exactly once.
@MainActor
public final class BackgroundRunner {
    public enum Outcome: Equatable, Sendable {
        case finished(sessionId: String?, text: String, deniedTools: [String], connectorsNotReady: Bool)
        case failed(reason: String, sessionId: String?)
        case stopped
    }

    public nonisolated static let model = "claude-opus-5-5"
    /// For the app to report, without constructing a runner, when CLIPaths finds no CLI.
    public nonisolated static let notFoundReason = "Claude command line not found"
    nonisolated static let safetyReason = "Safety check failed: unexpected permission mode or tools"
    public nonisolated static let managedSettingsPath = "/Library/Application Support/ClaudeCode/managed-settings.json"
    nonisolated static let managedUnreadableReason = "Couldn't read managed-settings.json"
    nonisolated static let managedAllowReason = "Managed settings allow tools without asking; background runs won't start"
    nonisolated static let extraDirectoriesReason = "Settings add directories (additionalDirectories); background runs won't start"
    nonisolated static let baseArguments = [
        "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
        // The explicit mode overrides a `defaultMode: bypassPermissions` in the user's settings.
        "--model", model, "--permission-mode", "default",
        "--permission-prompt-tool", "stdio", "--setting-sources", "user",
        // Only these built-in tools exist in the run. A skill's `allowed-tools` can't grant Bash,
        // Write, Agent etc. behind the panel's back (verified 25/11: without this, a skill ran Bash
        // unprompted). BackgroundPolicy allows Skill only because of this list.
        "--tools", BackgroundPolicy.cliTools.joined(separator: ","),
    ]

    /// The CLI arguments for a run. `disallowed` comes from AllowRuleGuard and neutralises the user's
    /// allow rules, which the CLI would otherwise apply without asking the panel.
    public nonisolated static func arguments(disallowed: [String]) -> [String] {
        disallowed.isEmpty ? baseArguments : baseArguments + ["--disallowedTools", disallowed.joined(separator: ",")]
    }

    /// Checks the settings a run would load. Success carries the rules to disallow; failure means the run
    /// must not start. User allow rules go through AllowRuleGuard; any managed allow rule refuses, as does
    /// `permissions.additionalDirectories` in either file. Pass nil for a file that doesn't exist.
    /// `skillFiles` (SkillFiles.read) go through SkillToolGuard; its rules follow the settings ones.
    public nonisolated static func prepare(settingsJSON: Data?, managedSettingsJSON: Data?,
                                           skillFiles: [String] = []) -> Result<[String], AllowRuleGuard.Refusal> {
        var disallowed: [String]
        switch AllowRuleGuard.check(settingsJSON: settingsJSON) {
        case .failure(let refusal): return .failure(refusal)
        case .success(let rules): disallowed = rules
        }
        if let settingsJSON {
            // AllowRuleGuard has already refused a file whose permissions can't be read.
            if isNonEmptyOrMalformedList(permissions(in: settingsJSON)?["additionalDirectories"]) {
                return .failure(AllowRuleGuard.Refusal(reason: extraDirectoriesReason))
            }
        }
        if let managedSettingsJSON {
            guard let permissions = permissions(in: managedSettingsJSON) else {
                return .failure(AllowRuleGuard.Refusal(reason: managedUnreadableReason))
            }
            if let allow = permissions["allow"] {
                guard let rules = allow as? [Any] else { return .failure(AllowRuleGuard.Refusal(reason: managedUnreadableReason)) }
                if !rules.isEmpty { return .failure(AllowRuleGuard.Refusal(reason: managedAllowReason)) }
            }
            if isNonEmptyOrMalformedList(permissions["additionalDirectories"]) {
                return .failure(AllowRuleGuard.Refusal(reason: extraDirectoriesReason))
            }
        }
        switch SkillToolGuard.check(files: skillFiles) {
        case .failure(let refusal): return .failure(refusal)
        case .success(let rules): disallowed += rules.filter { !disallowed.contains($0) }
        }
        return .success(disallowed)
    }

    /// As `prepare(settingsJSON:managedSettingsJSON:skillFiles:)`, reading the settings files. A missing
    /// file counts as absent; one that exists but can't be read refuses.
    public nonisolated static func prepare(settingsPath: String, managedSettingsPath: String = managedSettingsPath,
                                           skillFiles: [String] = []) -> Result<[String], AllowRuleGuard.Refusal> {
        let user = readIfPresent(settingsPath)
        if user.exists && user.data == nil { return .failure(AllowRuleGuard.Refusal(reason: AllowRuleGuard.unreadableReason)) }
        let managed = readIfPresent(managedSettingsPath)
        if managed.exists && managed.data == nil { return .failure(AllowRuleGuard.Refusal(reason: managedUnreadableReason)) }
        return prepare(settingsJSON: user.data, managedSettingsJSON: managed.data, skillFiles: skillFiles)
    }

    nonisolated static func readIfPresent(_ path: String) -> (exists: Bool, data: Data?) {
        guard FileManager.default.fileExists(atPath: path) else { return (false, nil) }
        return (true, FileManager.default.contents(atPath: path))
    }

    /// The `permissions` object; empty when absent; nil when the JSON or that key isn't an object.
    nonisolated static func permissions(in data: Data) -> [String: Any]? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        guard let value = object["permissions"] else { return [:] }
        return value as? [String: Any]
    }

    nonisolated static func isNonEmptyOrMalformedList(_ value: Any?) -> Bool {
        guard let value else { return false }
        guard let list = value as? [Any] else { return true }
        return !list.isEmpty
    }

    private let button: PanelButton
    private let executable: String
    private let arguments: [String]
    private let environment: [String: String]
    private let readyTimeout: TimeInterval
    private let runTimeout: TimeInterval
    private let log: (String) -> Void
    private let onFinish: @MainActor (Outcome) -> Void
    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private var buffer = LineBuffer()
    private var stderrTail = ""
    private var sessionId: String?
    private var pid: pid_t?
    private var promptSent = false
    private var inputClosed = false
    private var connectorsNotReady = false
    /// Set only when the init message passed the tripwire. Until then, anything that means the model
    /// is working (a tool request, a model turn, a result) fails the run.
    private var initVerified = false
    private var statusCounter = 0
    private var timeoutWork: DispatchWorkItem?
    private var finished = false
    private var exited = false
    private var stdoutEOF = false
    private var deniedSoFar: [String] = []
    /// Monotonic, so a clock change can't stretch or skip the ready timeout.
    private var startedAt = ProcessInfo.processInfo.systemUptime

    /// - Parameters:
    ///   - disallowed: the success value of `prepare`; the runner builds its own locked-down arguments.
    ///   - executable: CLIPaths.claudeExecutable() in the app.
    ///   - environment: the complete environment; nothing is inherited.
    ///   - log: receives one RunSummary.logLine when the run ends.
    ///   - onFinish: called exactly once, on the main actor.
    public convenience init(button: PanelButton, disallowed: [String], executable: String, environment: [String: String],
                            readyTimeout: TimeInterval = 20, runTimeout: TimeInterval = 600,
                            log: @escaping (String) -> Void = { _ in }, onFinish: @escaping @MainActor (Outcome) -> Void) {
        self.init(button: button, executable: executable, rawArguments: Self.arguments(disallowed: disallowed),
                  environment: environment, readyTimeout: readyTimeout, runTimeout: runTimeout, log: log, onFinish: onFinish)
    }

    /// Takes the CLI arguments as given. For tests with a fake CLI only.
    init(button: PanelButton, executable: String, rawArguments: [String], environment: [String: String],
         readyTimeout: TimeInterval = 20, runTimeout: TimeInterval = 600,
         log: @escaping (String) -> Void = { _ in }, onFinish: @escaping @MainActor (Outcome) -> Void) {
        self.button = button
        self.executable = executable
        self.arguments = rawArguments
        self.environment = environment
        self.readyTimeout = readyTimeout
        self.runTimeout = runTimeout
        self.log = log
        self.onFinish = onFinish
    }

    /// Test hook: counts read-handler invocations across all runners, so a test can show they stop at EOF.
    final class ReadHandlerCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func increment() { lock.lock(); value += 1; lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    }
    nonisolated static let readHandlerCalls = ReadHandlerCounter()

    /// Groups with a delayed signal still pending (the post-result group-kill or a SIGKILL backstop).
    /// Each pid leaves when its delayed signal runs. Quitting skips that delayed work, so
    /// terminateAllForQuit ends these groups too, even after their runner has been released.
    static var drainingGroups: Set<pid_t> = []

    /// The CLI's pid once launched. Its process group has the same id.
    public var processIdentifier: Int32? { pid }

    /// Test hook: lets a test hold the stdout read handle past the runner's release, as Process does
    /// while the CLI is still running.
    var stdoutReadHandle: FileHandle { stdoutPipe.fileHandleForReading }

    var readHandlersCleared: Bool {
        stdoutPipe.fileHandleForReading.readabilityHandler == nil && stderrPipe.fileHandleForReading.readabilityHandler == nil
    }

    /// Launches the run. A launch failure is reported through onFinish before this returns.
    public func start() {
        guard pid == nil, !finished else { return }
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        // BackgroundPolicy resolves relative paths against the button folder, so the CLI must run there.
        process.currentDirectoryURL = URL(fileURLWithPath: button.folder)
        process.environment = environment
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.processEnded() } }
        }
        do {
            try process.run()
        } catch {
            closeAllPipes()
            finish(.failed(reason: "Couldn't start Claude: \(error.localizedDescription)", sessionId: nil))
            return
        }
        pid = process.processIdentifier
        startedAt = ProcessInfo.processInfo.systemUptime
        // A write to a CLI that has exited fails with EPIPE instead of raising SIGPIPE.
        _ = fcntl(stdinPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        // Handlers run on a background queue and clear themselves at EOF there, so they never spin
        // even if this runner is released first. DispatchQueue.main keeps chunks in order.
        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            Self.readHandlerCalls.increment()
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(data) } }
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            Self.readHandlerCalls.increment()
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.receiveStderr(data) } }
        }
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.timeOut() } }
        timeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + runTimeout, execute: work)
        pollStatus()
    }

    /// Stop run: reports .stopped now, then ends the process group.
    public func stop() {
        guard !finished else { return }
        finish(.stopped)
        terminateGroup()
    }

    /// For app quit. Every run that hasn't reported yet reports .stopped. SIGTERM goes to every process
    /// group first (the runners' and any still draining), then one shared wait of up to 1.5s, then
    /// SIGKILL to the groups still there. Returns when that is done.
    public static func terminateAllForQuit(_ runners: [BackgroundRunner]) {
        var groups: [pid_t] = []
        for runner in runners {
            runner.finish(.stopped)
            runner.closeStdin()
            if let pid = runner.pid { groups.append(pid) }
        }
        for pid in drainingGroups.sorted() where !groups.contains(pid) && groupExists(pid) { groups.append(pid) }
        drainingGroups.removeAll()
        for pid in groups { signal(group: pid, SIGTERM) }
        let deadline = ProcessInfo.processInfo.systemUptime + 1.5
        while groups.contains(where: groupExists) && ProcessInfo.processInfo.systemUptime < deadline { usleep(50_000) }
        for pid in groups where groupExists(pid) { signal(group: pid, SIGKILL) }
    }

    // MARK: - Protocol

    /// Asks for connector status now and every second until all are ready or readyTimeout passes.
    /// No Timer: each tick holds the runner weakly, so there is nothing to invalidate.
    private func pollStatus() {
        guard !finished, !promptSent else { return }
        if ProcessInfo.processInfo.systemUptime - startedAt >= readyTimeout {
            connectorsNotReady = true
            sendPrompt()
            return
        }
        statusCounter += 1
        write(StreamProtocol.statusRequest(id: "panel-status-\(statusCounter)"))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            MainActor.assumeIsolated { self?.pollStatus() }
        }
    }

    private func sendPrompt() {
        guard !promptSent else { return }
        promptSent = true
        write(StreamProtocol.userMessage(button.prompt))
    }

    private func receive(_ data: Data) {
        if data.isEmpty {
            stdoutEOF = true
            if let last = buffer.flush() { handle(last) }
            if exited { endedWithoutResult() }
            return
        }
        for line in buffer.append(data) { handle(line) }
    }

    private func receiveStderr(_ data: Data) {
        guard !data.isEmpty else { return }
        stderrTail = String((stderrTail + String(decoding: data, as: UTF8.self)).suffix(300))
    }

    private func handle(_ line: String) {
        guard !finished else { return }
        switch StreamProtocol.parse(line) {
        case .initialized(let id, let permissionMode, let tools):
            sessionId = id
            // Tripwire: the flags above must have taken effect. Connector tools are checked per call.
            let builtIns = tools.filter { !$0.hasPrefix("mcp__") }
            if permissionMode != "default" || tools.isEmpty || !builtIns.allSatisfy(BackgroundPolicy.cliTools.contains) {
                fail(Self.safetyReason)
            } else {
                initVerified = true
            }
        case .mcpStatus(_, let pending, _):
            if pending == 0 { sendPrompt() }
        case .toolRequest(let id, _, _, _) where !initVerified:
            write(StreamProtocol.deny(requestId: id, message: BackgroundPolicy.denyMessage))
            fail(Self.safetyReason)
        case .result where !initVerified, .assistant where !initVerified:
            fail(Self.safetyReason)
        case .toolRequest(let id, let name, let inputJSON, let paths):
            switch BackgroundPolicy.decide(toolName: name, paths: paths, folder: button.folder, home: NSHomeDirectory()) {
            case .allow:
                write(StreamProtocol.allow(requestId: id, inputJSON: inputJSON))
            case .deny(let message):
                deniedSoFar.append(name)
                write(StreamProtocol.deny(requestId: id, message: message))
            }
        case .otherControlRequest(let id):
            write(StreamProtocol.unsupported(requestId: id))
        case .result(let text, let isError, let resultSession, let denied):
            if sessionId == nil { sessionId = resultSession }
            if let reason = RunSummary.failureReason(resultText: text, isError: isError) {
                finish(.failed(reason: reason, sessionId: sessionId))
            } else {
                finish(.finished(sessionId: sessionId, text: text, deniedTools: denied.isEmpty ? deniedSoFar : denied,
                                 connectorsNotReady: connectorsNotReady))
            }
            closeInputAfterResult()
        case .assistant, .other:
            break
        }
    }

    private func write(_ line: String) {
        guard !inputClosed, !finished else { return }
        do {
            try stdinPipe.fileHandleForWriting.write(contentsOf: Data(line.utf8))
        } catch {
            fail("Lost contact with Claude")
        }
    }

    // MARK: - Ending

    private func fail(_ reason: String) {
        guard !finished else { return }
        finish(.failed(reason: reason, sessionId: sessionId))
        terminateGroup()
    }

    private func timeOut() {
        fail("Timed out")
    }

    /// Closing stdin ends the CLI after its turn. The group is ended 5s later regardless, because
    /// connector servers it started can outlive it.
    private func closeInputAfterResult() {
        closeStdin()
        guard let pid else { return }
        Self.drainingGroups.insert(pid)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            MainActor.assumeIsolated {
                Self.drainingGroups.remove(pid)
                if Self.groupExists(pid) { Self.terminate(group: pid) }
            }
        }
    }

    private func terminateGroup() {
        closeStdin()
        guard let pid else { return }
        Self.terminate(group: pid)
    }

    /// SIGTERM now, SIGKILL 3s later if anything in the group is left: grandchildren may ignore SIGTERM.
    /// Only the pid is captured, so this runs even if the runner has been released.
    static func terminate(group pid: pid_t) {
        signal(group: pid, SIGTERM)
        guard groupExists(pid) else { return }
        drainingGroups.insert(pid)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            MainActor.assumeIsolated {
                drainingGroups.remove(pid)
                if groupExists(pid) { signal(group: pid, SIGKILL) }
            }
        }
    }

    /// False once every process in the group has gone (ESRCH), and for a group that isn't ours (EPERM),
    /// so delayed signals are skipped when there is nothing left to end.
    nonisolated static func groupExists(_ pid: pid_t) -> Bool {
        pid > 1 && kill(-pid, 0) == 0
    }

    /// Foundation starts the CLI in its own process group (pgid == pid). ESRCH (already gone) is fine.
    nonisolated static func signal(group pid: pid_t, _ sig: Int32) {
        guard pid > 1 else { return }   // kill(0)/kill(-1) would signal this app's group or every process.
        _ = kill(-pid, sig)
    }

    private func closeStdin() {
        guard !inputClosed else { return }
        inputClosed = true
        try? stdinPipe.fileHandleForWriting.close()
    }

    private func closeAllPipes() {
        inputClosed = true
        for handle in [stdinPipe.fileHandleForWriting, stdinPipe.fileHandleForReading,
                       stdoutPipe.fileHandleForReading, stdoutPipe.fileHandleForWriting,
                       stderrPipe.fileHandleForReading, stderrPipe.fileHandleForWriting] {
            try? handle.close()
        }
    }

    /// Called on main after the process exits. The result may still be in flight (or held open by a
    /// grandchild), so the run counts as ended without a result only once stdout has reached EOF too,
    /// or 2s after exit if EOF never comes.
    private func processEnded() {
        exited = true
        if stdoutEOF {
            endedWithoutResult()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated { self?.endedWithoutResult() }
        }
    }

    private func endedWithoutResult() {
        fail("Run ended unexpectedly")
    }

    private func finish(_ outcome: Outcome) {
        guard !finished else { return }
        finished = true
        timeoutWork?.cancel()
        let label: String
        var denied = deniedSoFar
        switch outcome {
        case .finished(_, _, let d, _):
            label = "finished"
            denied = d
        case .failed(let reason, _):
            label = "failed: " + reason + (stderrTail.isEmpty ? "" : " | stderr: " + stderrTail)
        case .stopped:
            label = "stopped"
        }
        log(RunSummary.logLine(timestamp: ISO8601DateFormatter().string(from: Date()), buttonName: button.name,
                               sessionId: sessionId, outcome: label,
                               seconds: Int(ProcessInfo.processInfo.systemUptime - startedAt), deniedTools: denied))
        onFinish(outcome)
    }
}
