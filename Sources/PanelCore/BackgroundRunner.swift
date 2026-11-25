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

    public static let model = "claude-opus-5-5"
    /// For the app to report, without constructing a runner, when CLIPaths finds no CLI.
    public static let notFoundReason = "Claude command line not found"
    static let safetyReason = "Safety check failed: unexpected permission mode or tools"
    static let baseArguments = [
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
    public static func arguments(disallowed: [String]) -> [String] {
        disallowed.isEmpty ? baseArguments : baseArguments + ["--disallowedTools", disallowed.joined(separator: ",")]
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
    ///   - executable: CLIPaths.claudeExecutable() in the app.
    ///   - arguments: normally `BackgroundRunner.arguments(disallowed:)`.
    ///   - environment: the complete environment; nothing is inherited.
    ///   - log: receives one RunSummary.logLine when the run ends.
    public init(button: PanelButton, executable: String, arguments: [String], environment: [String: String],
                readyTimeout: TimeInterval = 20, runTimeout: TimeInterval = 600,
                log: @escaping (String) -> Void = { _ in }, onFinish: @escaping @MainActor (Outcome) -> Void) {
        self.button = button
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.readyTimeout = readyTimeout
        self.runTimeout = runTimeout
        self.log = log
        self.onFinish = onFinish
    }

    /// The CLI's pid once launched. Its process group has the same id.
    public var processIdentifier: Int32? { pid }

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
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(data) } }
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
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

    /// For app quit: reports .stopped if the run hasn't reported yet, sends SIGTERM to the process
    /// group, waits up to 1.5s for it to go, then sends SIGKILL. Returns when that is done.
    public func terminateForQuit() {
        finish(.stopped)
        closeStdin()
        guard let pid else { return }
        Self.signal(group: pid, SIGTERM)
        let deadline = ProcessInfo.processInfo.systemUptime + 1.5
        while kill(-pid, 0) == 0 && ProcessInfo.processInfo.systemUptime < deadline { usleep(50_000) }
        Self.signal(group: pid, SIGKILL)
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { Self.terminate(group: pid) }
    }

    private func terminateGroup() {
        closeStdin()
        guard let pid else { return }
        Self.terminate(group: pid)
    }

    /// SIGTERM now, SIGKILL 3s later whatever happens: grandchildren may ignore SIGTERM.
    /// Only the pid is captured, so this runs even if the runner has been released.
    nonisolated static func terminate(group pid: pid_t) {
        signal(group: pid, SIGTERM)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { signal(group: pid, SIGKILL) }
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
